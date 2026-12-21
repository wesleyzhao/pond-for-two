import { createHash } from 'node:crypto'
import type { Hono } from 'hono'
import { z } from 'zod'
import { type AppEnv, requireWriter } from '../auth.js'
import type { Deps } from '../deps.js'
import { ApiError, dbInt, invalid, limitPerHour, notFound, parse, uuid } from '../http.js'
import { IS_PUBLIC_SQL, PUBLIC_KIND_SQL, PUBLIC_MEDIA_LOCK, collectionName, limits, publicGrowthLockSql, recordKey } from '../records/rules.js'
import { readBytes } from './records.js'

/** The two kinds of photo the app makes. The bytes are not looked at. */
const CONTENT_TYPES: ReadonlySet<string> = new Set(['image/heic', 'image/jpeg'])

/**
 * Removes, in every space, media older than a week that no record names: an upload whose record
 * never came. A record names media at its collection and key when it is live and is the space's
 * or the uploader's. `$1` the time before which unnamed media goes.
 */
export const MEDIA_SWEEP_SQL = `
delete from media m
where m.created_at < $1
  and not exists (
    select 1 from records r
    where r.space_id = m.space_id and r.collection = m.collection and r.key = m.key
      and r.owner in ('', m.owner::text) and not r.deleted)`

/**
 * Stores a new media object unless that would take the space or all spaces over their quota, or
 * the id is taken. A public space has the smaller quota of its own, and all public spaces together
 * may not fill the last `mediaBytesReserved` of the quota over all spaces (see `limits`). `$1` space id, `$2` media id, `$3` uploader, `$4` collection, `$5` key,
 * `$6` gate or null, `$7` content type, `$8` size, `$9` SHA-256 in hex, `$10` the bytes in base64
 * (text crosses both database drivers the same way), `$11` now.
 */
export const mediaInsertSql = () => `
insert into media (space_id, id, owner, collection, key, gate, content_type, size, sha256, body, created_at)
select $1, $2, $3, $4, $5, $6, $7, $8::int, $9, decode($10, 'base64'), $11
where (select coalesce(sum(size), 0) from media where space_id = $1) + $8::int
      <= case when ${IS_PUBLIC_SQL} then ${limits.publicMediaBytesPerSpace} else ${limits.mediaBytesPerSpace} end
  and (select coalesce(sum(size), 0) from media) + $8::int <= ${limits.mediaBytesTotal}
  and (not ${IS_PUBLIC_SQL}
       or (select coalesce(sum(m.size), 0) from media m join spaces s on s.id = m.space_id where s.${PUBLIC_KIND_SQL}) + $8::int
          <= ${limits.mediaBytesTotal - limits.mediaBytesReserved})
on conflict (space_id, id) do nothing
returning id`

/** What the id holds after the insert was tried. `$1` space id, `$2` media id. */
export const MEDIA_CHECK_SQL = `select sha256, size from media where space_id = $1 and id = $2`

/**
 * The bytes, when the caller may read them: no gate, their own upload, or they have a record of
 * their own (live or deleted) in the media's collection under its gate. `$1` space id, `$2`
 * media id, `$3` the caller's member id.
 */
export const MEDIA_READ_SQL = `
with found as (
  select m.content_type, m.body,
         (m.gate is null or m.owner = $3::uuid or exists (
            select 1 from records r
            where r.space_id = m.space_id and r.collection = m.collection
              and r.gate = m.gate and r.owner = $3::text)) as readable
  from media m where m.space_id = $1 and m.id = $2)
select content_type, readable, case when readable then encode(body, 'base64') end as body
from found`

/**
 * Deletes the caller's own upload. `existed` is read from the snapshot before the delete, so it
 * tells "someone else's" from "nothing there". `$1` space id, `$2` media id, `$3` member id.
 */
export const MEDIA_DELETE_SQL = `
with gone as (
  delete from media where space_id = $1 and id = $2 and owner = $3::uuid returning 1)
select exists (select 1 from gone) as deleted,
       exists (select 1 from media where space_id = $1 and id = $2) as existed`

/** Where a media object belongs: the record it was uploaded for, and who uploaded it. */
export interface MediaRow {
  spaceId: string
  id: string
  owner: string
  collection: string
  key: string
  gate: string | null
  contentType: string
}

export type Stored = { status: 'stored'; size: number } | { status: 'same'; size: number } | { status: 'quota' } | { status: 'conflict' }

const checkRow = z.object({ sha256: z.string(), size: dbInt })
const readRow = z.object({ content_type: z.string(), readable: z.boolean(), body: z.string().nullable() })
const deleteRow = z.object({ deleted: z.boolean(), existed: z.boolean() })

/**
 * Keeps the bytes of a media object. Together with `loadMedia` this is the only code that
 * touches them, so moving photos to object storage replaces these two bodies and nothing else.
 * An id means one sequence of bytes for ever: the same bytes again change nothing (`same`), and
 * other bytes are a `conflict`.
 */
export async function storeMedia(deps: Deps, row: MediaRow, bytes: Uint8Array): Promise<Stored> {
  const now = deps.now()
  const sha256 = createHash('sha256').update(bytes).digest('hex')
  // A public space first waits its turn at the public pool (publicGrowthLockSql). The sweep runs
  // next, so the room it frees counts for this upload.
  const turn = publicGrowthLockSql(PUBLIC_MEDIA_LOCK).map((sql) => ({ sql, params: [row.spaceId] }))
  const [, , , inserted, checked] = await deps.db.transaction([
    ...turn,
    { sql: MEDIA_SWEEP_SQL, params: [now - limits.mediaUnnamedMs] },
    {
      sql: mediaInsertSql(),
      params: [
        row.spaceId,
        row.id,
        row.owner,
        row.collection,
        row.key,
        row.gate,
        row.contentType,
        bytes.byteLength,
        sha256,
        Buffer.from(bytes).toString('base64'),
        now,
      ],
    },
    { sql: MEDIA_CHECK_SQL, params: [row.spaceId, row.id] },
  ])
  if (inserted?.[0] !== undefined) return { status: 'stored', size: bytes.byteLength }
  // Nothing was inserted and nothing is there: only the quota can have refused it.
  if (checked?.[0] === undefined) return { status: 'quota' }
  const existing = checkRow.parse(checked[0])
  return existing.sha256 === sha256 ? { status: 'same', size: existing.size } : { status: 'conflict' }
}

export type Loaded = { contentType: string; bytes: Uint8Array<ArrayBuffer> } | 'sealed' | null

/** The bytes of a media object as `memberId` may see them: `null` when the space has no such id. */
export async function loadMedia(deps: Deps, spaceId: string, id: string, memberId: string): Promise<Loaded> {
  const [row] = await deps.db.query(MEDIA_READ_SQL, [spaceId, id, memberId])
  if (row === undefined) return null
  const found = readRow.parse(row)
  if (!found.readable || found.body === null) return 'sealed'
  return { contentType: found.content_type, bytes: new Uint8Array(Buffer.from(found.body, 'base64')) }
}

export function registerMediaRoutes(app: Hono<AppEnv>, deps: Deps): void {
  app.put('/v1/media/:id', async (c) => {
    const { spaceId, memberId } = requireWriter(c, deps)
    const id = parse(uuid, c.req.param('id'), 'id')
    const collection = parse(collectionName, c.req.query('collection'), 'collection')
    const key = parse(recordKey, c.req.query('key'), 'key')
    // `gate=` with nothing after it is an empty gate, which the pattern refuses.
    const gate = parse(recordKey.optional(), c.req.query('gate'), 'gate') ?? null
    // Counted before the body is read, so a request that is refused below has spent its upload.
    await limitPerHour(deps.db, deps.now(), `media:${spaceId}`, limits.mediaUploadsPerHour, 'too many uploads, try again in an hour')

    const contentType = (c.req.header('content-type') ?? '').trim().toLowerCase()
    if (!CONTENT_TYPES.has(contentType)) {
      throw new ApiError(415, 'unsupported_type', 'Content-Type must be image/heic or image/jpeg')
    }
    const bytes = await readBytes(c, limits.mediaBytes)
    if (bytes.byteLength === 0) throw invalid('body: must not be empty')

    const stored = await storeMedia(deps, { spaceId, id, owner: memberId, collection, key, gate, contentType }, bytes)
    if (stored.status === 'quota') throw new ApiError(409, 'quota', 'no room left for media')
    if (stored.status === 'conflict') throw new ApiError(409, 'conflict', 'this media id already holds other bytes')
    return c.json({ id, size: stored.size }, stored.status === 'stored' ? 201 : 200)
  })

  app.get('/v1/media/:id', async (c) => {
    const { spaceId, memberId } = requireWriter(c, deps)
    const id = parse(uuid, c.req.param('id'), 'id')
    const media = await loadMedia(deps, spaceId, id, memberId)
    if (media === null) throw notFound('no such media in this space')
    if (media === 'sealed') throw new ApiError(403, 'sealed', 'post your own to see this')
    // The bytes under an id never change, so the phone may keep them for good.
    return c.body(media.bytes, 200, {
      'Content-Type': media.contentType,
      'Content-Length': String(media.bytes.byteLength),
      'Cache-Control': 'private, max-age=31536000, immutable',
    })
  })

  app.delete('/v1/media/:id', async (c) => {
    const { spaceId, memberId } = requireWriter(c, deps)
    const id = parse(uuid, c.req.param('id'), 'id')
    await limitPerHour(
      deps.db,
      deps.now(),
      `writes:${spaceId}`,
      limits.writeUnitsPerHour,
      'too many changes, try again in an hour',
      limits.mediaDeleteCost,
    )
    const [row] = await deps.db.query(MEDIA_DELETE_SQL, [spaceId, id, memberId])
    const { deleted, existed } = deleteRow.parse(row)
    if (existed && !deleted) throw new ApiError(403, 'forbidden', 'only the member who uploaded it can delete media')
    // Also when there was nothing with that id: deleting twice is not an error.
    return c.body(null, 204)
  })
}
