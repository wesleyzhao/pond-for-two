import { createHash, randomUUID } from 'node:crypto'
import { z } from 'zod'
import { type Invite, createInvite, inviteFor } from './auth.js'
import { WAITED_BUDGET_MS } from './budget.js'
import type { Statement } from './db/db.js'
import type { Deps } from './deps.js'
import { fetchSharePage } from './google/client.js'
import type { AlbumInfo } from './google/parser.js'
import { ApiError, notFound, photoKey, storedText, uuid } from './http.js'

const name = storedText(1, 60)
const handle = z.string().regex(/^[A-Za-z0-9._]{1,30}$/, 'must be 1-30 letters, digits, dots or underscores')
const avatarKey = photoKey.nullable()
const MAX_ALBUMS = 5

export const newSpaceInput = z.object({
  name,
  members: z.array(z.object({ name })).min(1).max(6),
  albumUrls: z.array(z.string().max(500)).max(MAX_ALBUMS),
})

/** An invite as the app carries it: `<space uuid>.<secret>`. */
export const inviteText = z
  .string()
  .regex(/^[^.]+\.[A-Za-z0-9_-]{32,}$/, 'must be <space uuid>.<secret of 32 or more characters>')

/** What the operator sends: a new space, optionally with the invite it must answer to. */
export const adminSpaceInput = newSpaceInput.extend({ invite: inviteText.optional() })

const nonEmpty = (patch: object) => Object.keys(patch).length > 0

export const spacePatch = z
  .object({
    name,
    handle,
    bio: storedText(0, 150),
    avatarKey,
    /** The day the couple counts from, as `YYYY-MM-DD`. */
    anniversary: z.iso.date().nullable(),
  })
  .partial()
  .refine(nonEmpty, 'must change at least one field')

export const memberPatch = z
  .object({ name, handle, avatarKey })
  .partial()
  .refine(nonEmpty, 'must change at least one field')

const memberRow = z.object({ id: z.string(), name: z.string(), handle: z.string(), avatar_key: z.string().nullable() })
const spaceRow = z.object({
  id: z.string(),
  name: z.string(),
  handle: z.string(),
  bio: z.string(),
  avatar_key: z.string().nullable(),
  anniversary: z.string().nullable(),
})

export interface MemberView {
  id: string
  name: string
  handle: string
  avatarKey: string | null
}

export interface SpaceView {
  id: string
  name: string
  handle: string
  bio: string
  avatarKey: string | null
  anniversary: string | null
  members: MemberView[]
}

function memberView(row: unknown): MemberView {
  const member = memberRow.parse(row)
  return { id: member.id, name: member.name, handle: member.handle, avatarKey: member.avatar_key }
}

function handleFrom(displayName: string, fallback: string): string {
  const slug = displayName
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 30)
  return slug || fallback
}

function albumInsert(spaceId: string, shareUrl: string, album: AlbumInfo, now: number): Statement {
  return {
    sql: `insert into albums (space_id, id, share_url, auth_key, title, item_count, created_at)
          values ($1, $2, $3, $4, $5, $6, $7)
          on conflict (space_id, id) do update set share_url = excluded.share_url, auth_key = excluded.auth_key`,
    params: [spaceId, album.id, shareUrl, album.authKey, album.title, album.itemCount, now],
  }
}

/** The ids and the invite of a space about to be created. */
export interface SpaceIdentity extends Invite {
  spaceId: string
  memberId: (position: number) => string
}

function randomIdentity(): SpaceIdentity {
  const spaceId = randomUUID()
  return { spaceId, ...createInvite(spaceId), memberId: () => randomUUID() }
}

/** A UUID that is the same every time for the same name. */
function stableUuid(name: string): string {
  const hex = createHash('sha256').update(name).digest('hex')
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20, 32)}`
}

/**
 * The identity an invite stands for: its space, and members whose ids depend only on the invite's
 * space and their position. A preview and the database that later replaces it use this, so a
 * phone that joined the preview is still the same person in the same space afterwards.
 */
export function identityOfInvite(invite: string): SpaceIdentity {
  const [rawSpaceId = '', secret = ''] = invite.split('.')
  const parsed = uuid.safeParse(rawSpaceId)
  if (!parsed.success) throw new ApiError(400, 'invalid_request', 'invite: must start with the space\'s uuid')
  const spaceId = parsed.data
  return { spaceId, ...inviteFor(spaceId, secret), memberId: (position) => stableUuid(`${spaceId}/member/${position}`) }
}

/**
 * Creates a space after checking that every album link really opens a shared album.
 * Its identity is random, except for a preview, which has to come back as the same space.
 * `beforeWrite` runs once nothing but the write itself is left to fail, and stops it by throwing.
 */
export async function createSpace(
  deps: Deps,
  input: z.infer<typeof newSpaceInput>,
  { spaceId, invite, secretHash, memberId }: SpaceIdentity = randomIdentity(),
  beforeWrite: () => Promise<void> = async () => {},
  /** The address key of whoever made it through the public route, which makes it public; null when the operator did. */
  createdFrom: string | null = null,
): Promise<{ space: SpaceView; invite: string }> {
  const taken = await deps.db.query('select 1 from spaces where id = $1', [spaceId])
  if (taken.length > 0) throw new ApiError(409, 'conflict', 'a space with this invite already exists')
  // Whoever creates the space waits for the answer, so Google gets no longer than that to open the links.
  const deadline = deps.now() + WAITED_BUDGET_MS
  const albums = await Promise.all(input.albumUrls.map((url) => fetchSharePage(url, deps, deadline)))
  await beforeWrite()
  const now = deps.now()
  await deps.db.transaction([
    createdFrom === null
      ? {
          sql: `insert into spaces (id, name, handle, secret_hash, created_at, kind, origin)
                values ($1, $2, $3, $4, $5, 'trusted', 'operator')`,
          params: [spaceId, input.name, handleFrom(input.name, 'us'), secretHash, now],
        }
      : {
          sql: `insert into spaces (id, name, handle, secret_hash, created_at, created_from, kind, origin)
                values ($1, $2, $3, $4, $5, $6, 'public', 'app')`,
          params: [spaceId, input.name, handleFrom(input.name, 'us'), secretHash, now, createdFrom],
        },
    ...input.members.map((member, position) => ({
      sql: 'insert into members (id, space_id, name, handle, position, created_at) values ($1, $2, $3, $4, $5, $6)',
      params: [memberId(position), spaceId, member.name, handleFrom(member.name, `member${position + 1}`), position, now],
    })),
    // Staggered timestamps keep the albums in the order they were given.
    ...albums.map(({ shareUrl, page }, position) => albumInsert(spaceId, shareUrl, page.album, now + position)),
  ])
  return { space: await readSpace(deps, spaceId), invite }
}

/** Replaces a space's invite. The old one stops working at once; likes and comments stay. */
export async function rotateInvite(deps: Deps, spaceId: string): Promise<{ invite: string }> {
  const { invite, secretHash } = createInvite(spaceId)
  const updated = await deps.db.query('update spaces set secret_hash = $2 where id = $1 returning id', [spaceId, secretHash])
  if (updated.length === 0) throw notFound('no such space')
  return { invite }
}

/**
 * Adds an album to a space, or refreshes the link of one that is already there. `added` says
 * which of the two it was. Google has until `deadline` (on the clock of `deps.now`) to open the link.
 * `beforeWrite` runs once the link has opened and the space has room, and stops the write by throwing.
 */
export async function addAlbum(
  deps: Deps,
  spaceId: string,
  url: string,
  deadline: number,
  beforeWrite: () => Promise<void> = async () => {},
): Promise<AlbumInfo & { added: boolean }> {
  const { shareUrl, page } = await fetchSharePage(url, deps, deadline)
  const known = await deps.db.query('select id from albums where space_id = $1', [spaceId])
  const added = !known.some((row) => row.id === page.album.id)
  if (added && known.length >= MAX_ALBUMS) {
    throw new ApiError(409, 'conflict', `a space holds at most ${MAX_ALBUMS} albums: remove one first`)
  }
  await beforeWrite()
  await deps.db.transaction([albumInsert(spaceId, shareUrl, page.album, deps.now())])
  return { ...page.album, added }
}

/**
 * Takes an album and its photos out of a space; likes and comments stay with their photo keys.
 * With `onlyUnsynced` the album goes only if no scrape of it ever finished.
 */
export async function removeAlbum(deps: Deps, spaceId: string, albumId: string, onlyUnsynced = false): Promise<boolean> {
  const removed = await deps.db.query(
    `delete from albums where space_id = $1 and id = $2 and (not $3 or last_synced is null) returning id`,
    [spaceId, albumId, onlyUnsynced],
  )
  return removed.length > 0
}

export async function readSpace(deps: Deps, spaceId: string): Promise<SpaceView> {
  const [spaces, members] = await Promise.all([
    deps.db.query('select id, name, handle, bio, avatar_key, anniversary from spaces where id = $1', [spaceId]),
    deps.db.query('select id, name, handle, avatar_key from members where space_id = $1 order by position', [spaceId]),
  ])
  const space = spaceRow.parse(spaces[0])
  return {
    id: space.id,
    name: space.name,
    handle: space.handle,
    bio: space.bio,
    avatarKey: space.avatar_key,
    anniversary: space.anniversary,
    members: members.map(memberView),
  }
}

const COLUMNS = { name: 'name', handle: 'handle', bio: 'bio', avatarKey: 'avatar_key', anniversary: 'anniversary' }

type Patch = Partial<Record<keyof typeof COLUMNS, string | null>>

/** Builds `update <table> set <the given fields> where <where>`; `where` owns the first params. */
function updateStatement(table: 'spaces' | 'members', patch: Patch, where: string, whereParams: unknown[]): Statement {
  const fields = Object.entries(patch).filter(([, value]) => value !== undefined)
  const sets = fields.map(([field], i) => {
    const column = COLUMNS[field as keyof typeof COLUMNS]
    return `${column} = $${whereParams.length + i + 1}`
  })
  return {
    sql: `update ${table} set ${sets.join(', ')} where ${where} returning id, name, handle, avatar_key`,
    params: [...whereParams, ...fields.map(([, value]) => value)],
  }
}

export async function updateSpace(deps: Deps, spaceId: string, patch: z.infer<typeof spacePatch>): Promise<SpaceView> {
  const { sql, params } = updateStatement('spaces', patch, 'id = $1', [spaceId])
  await deps.db.query(sql, params)
  return readSpace(deps, spaceId)
}

export async function updateMember(
  deps: Deps,
  spaceId: string,
  memberId: string,
  patch: z.infer<typeof memberPatch>,
): Promise<MemberView> {
  const { sql, params } = updateStatement('members', patch, 'space_id = $1 and id = $2', [spaceId, memberId])
  const [updated] = await deps.db.query(sql, params)
  if (!updated) throw notFound('no such member in this space')
  return memberView(updated)
}
