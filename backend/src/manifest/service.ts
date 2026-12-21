import { z } from 'zod'
import { BACKGROUND_BUDGET_MS, WAITED_BUDGET_MS } from '../budget.js'
import type { Statement } from '../db/db.js'
import type { Deps } from '../deps.js'
import { type AlbumSnapshot, type ListProgress, fetchAlbum } from '../google/client.js'
import { GoogleScrapeError } from '../google/errors.js'
import type { AlbumItem, ItemDetails } from '../google/parser.js'
import { dbInt } from '../http.js'
import { type SourceAlbum, buildManifest } from './build.js'

export interface StoredManifest {
  /** Names the photo list alone; the album list can change under one version. */
  version: string
  body: string
  /** When a scrape last brought in at least one album. */
  generatedAt: number
  /** True while an album of the space is in the middle of a read that ran out of time. */
  unfinished: boolean
}

export interface AlbumFailure {
  id: string
  title: string
  /** What the scrape threw. */
  cause: unknown
}

export interface Refresh {
  /** `null` when not one album brought anything; what was stored is then left as it was. */
  manifest: StoredManifest | null
  /** The albums that could not be scraped this time. They keep the photos they had. */
  failed: AlbumFailure[]
  /** The albums whose read ran out of time. What was read is kept, and a later refresh goes on from there. */
  unfinished: { id: string; title: string }[]
}

/** How long one refresh may ask Google, and which albums it reads. */
export interface Run {
  /** When the run has to stop asking Google, on the clock of `deps.now`. */
  deadline: number
  /** Reads every album again, also one read a moment ago: what a member asks for by hand. */
  everyAlbum: boolean
}

/** A refresh whose answer the app is waiting for. */
export const waitedRun = (deps: Deps): Run => ({ deadline: deps.now() + WAITED_BUDGET_MS, everyAlbum: true })

/**
 * A refresh after the response has gone out: it has the rest of the function's run to itself.
 * `since` is when that run began, for a refresh that starts some way into it.
 */
export const backgroundRun = (deps: Deps, since = deps.now()): Run => ({
  deadline: since + BACKGROUND_BUDGET_MS,
  everyAlbum: false,
})

const STALE_AFTER_MS = 15 * 60 * 1000
const REFRESH_GUARD_MS = 2 * 60 * 1000
/**
 * A read only moves on when the app asks for the manifest, so a couple who opens the app once a
 * day needs days to get through an album larger than one run. Past this age the kept part is
 * thrown away and the album is read from its first page again.
 */
const CHECKPOINT_MAX_AGE_MS = 3 * 24 * 60 * 60 * 1000

const manifestRow = z
  .object({ version: z.string(), body: z.string(), generated_at: dbInt, unfinished: z.boolean() })
  .transform(
    (row): StoredManifest => ({
      version: row.version,
      body: row.body,
      generatedAt: row.generated_at,
      unfinished: row.unfinished,
    }),
  )

const albumRow = z.object({
  id: z.string(),
  share_url: z.string(),
  title: z.string(),
  last_synced: dbInt.nullable(),
  /** Whether a read of the album stopped half way and waits to be gone on with. */
  reading: z.boolean(),
})

type AlbumRow = z.infer<typeof albumRow>

const keptItem: z.ZodType<AlbumItem> = z.object({
  id: z.string(),
  key: z.string(),
  url: z.string(),
  w: z.number(),
  h: z.number(),
  taken: z.number(),
  tz: z.number(),
  added: z.number(),
  motionMs: z.number().nullable(),
})

const keptDetails: z.ZodType<ItemDetails> = z.object({
  itemId: z.string(),
  filename: z.string(),
  location: z.object({ lat: z.number(), lng: z.number() }).nullable(),
  place: z.string().nullable(),
})

/** What is kept of a read that has not reached the end of its album. */
interface Checkpoint extends ListProgress {
  /** When the read began. */
  startedAt: number
  /** How often it was saved: a save only lands on the revision it went on from. */
  revision: number
  /** The details fetched so far, for items that the stored album does not have them for. */
  details: ItemDetails[]
}

const checkpointRow = z
  .object({
    started_at: dbInt,
    revision: dbInt,
    last_page_token: z.string().nullable(),
    items: z.string(),
    details: z.string(),
  })
  .transform(
    (row): Checkpoint => ({
      startedAt: row.started_at,
      revision: row.revision,
      lastPageToken: row.last_page_token,
      items: z.array(keptItem).parse(JSON.parse(row.items)),
      details: z.array(keptDetails).parse(JSON.parse(row.details)),
    }),
  )

const itemRow = z.object({
  album_id: z.string(),
  dedup_key: z.string(),
  url: z.string(),
  w: dbInt,
  h: dbInt,
  taken: dbInt,
  tz: dbInt,
  added: dbInt,
  motion_ms: dbInt.nullable(),
  lat: z.number().nullable(),
  lng: z.number().nullable(),
  raw_place: z.string().nullable(),
})

export async function readManifest(deps: Deps, spaceId: string): Promise<StoredManifest | null> {
  const [row] = await deps.db.query(
    'select version, body, generated_at, unfinished from manifests where space_id = $1',
    [spaceId],
  )
  return row ? manifestRow.parse(row) : null
}

/**
 * Claims the right to refresh a manifest that is stale, or that has an album in the middle of a
 * read. Only one caller wins until the refresh lands or the claim is two minutes old, so a burst
 * of requests starts a single scrape. A fresh, finished manifest costs no query.
 */
export async function claimStaleRefresh(deps: Deps, spaceId: string, manifest: StoredManifest): Promise<boolean> {
  const now = deps.now()
  if (!manifest.unfinished && now - manifest.generatedAt <= STALE_AFTER_MS) return false
  const claimed = await deps.db.query(
    `update manifests set refreshing_since = $2
     where space_id = $1 and (unfinished or generated_at < $3) and (refreshing_since is null or refreshing_since < $4)
     returning space_id`,
    [spaceId, now, now - STALE_AFTER_MS, now - REFRESH_GUARD_MS],
  )
  return claimed.length > 0
}

function describeFailure(error: unknown): string {
  if (error instanceof GoogleScrapeError) return `${error.kind}: ${error.message}`
  return `internal_error: ${error instanceof Error ? error.message : String(error)}`.slice(0, 300)
}

/** True while no scrape that began later has stored the album ($1 space, $2 album, $4 when this one began). */
const NOT_SUPERSEDED = `exists (select 1 from albums a where a.space_id = $1 and a.id = $2
                                 and (a.last_synced is null or a.last_synced <= $4))`

/** True while no read of the album has ever reached its end ($1 space, $2 album). */
const NEVER_READ = `exists (select 1 from albums a where a.space_id = $1 and a.id = $2 and a.last_synced is null)`

/** Statements about one album run one at a time behind this, so each sees the same last_synced. */
const lockAlbum = (spaceId: string, albumId: string): Statement => ({
  sql: 'select 1 from albums where space_id = $1 and id = $2 for update',
  params: [spaceId, albumId],
})

/**
 * Writes listed items into the album while `guard` holds. `extraParams` are the guard's own, from
 * $4 on. Details are written once: an item that already has them keeps them.
 */
function upsertItems(
  spaceId: string,
  albumId: string,
  items: readonly AlbumItem[],
  details: ReadonlyMap<string, ItemDetails>,
  guard: string,
  extraParams: readonly unknown[] = [],
): Statement {
  const rows = items.map((item, position) => {
    const detail = details.get(item.id)
    return {
      item_id: item.id,
      dedup_key: item.key,
      url: item.url,
      w: item.w,
      h: item.h,
      taken: item.taken,
      tz: item.tz,
      added: item.added,
      motion_ms: item.motionMs,
      position,
      filename: detail?.filename ?? null,
      lat: detail?.location?.lat ?? null,
      lng: detail?.location?.lng ?? null,
      raw_place: detail?.place ?? null,
      details_fetched: detail !== undefined,
    }
  })
  return {
    sql: `insert into album_items
            (space_id, album_id, item_id, dedup_key, url, w, h, taken, tz, added, motion_ms, position,
             filename, lat, lng, raw_place, details_fetched)
          select $1, $2, x.item_id, x.dedup_key, x.url, x.w, x.h, x.taken, x.tz, x.added, x.motion_ms, x.position,
                 x.filename, x.lat, x.lng, x.raw_place, x.details_fetched
          from jsonb_to_recordset($3::text::jsonb) as x (
            item_id text, dedup_key text, url text, w int, h int, taken bigint, tz int, added bigint,
            motion_ms int, position int, filename text, lat double precision, lng double precision,
            raw_place text, details_fetched boolean)
          where ${guard}
          on conflict (space_id, album_id, item_id) do update set
            dedup_key = excluded.dedup_key, url = excluded.url, w = excluded.w, h = excluded.h,
            taken = excluded.taken, tz = excluded.tz, added = excluded.added,
            motion_ms = excluded.motion_ms, position = excluded.position,
            filename = case when excluded.details_fetched then excluded.filename else album_items.filename end,
            lat = case when excluded.details_fetched then excluded.lat else album_items.lat end,
            lng = case when excluded.details_fetched then excluded.lng else album_items.lng end,
            raw_place = case when excluded.details_fetched then excluded.raw_place else album_items.raw_place end,
            details_fetched = album_items.details_fetched or excluded.details_fetched`,
    params: [spaceId, albumId, JSON.stringify(rows), ...extraParams],
  }
}

/**
 * Stores the whole album a read that began at `startedAt` found, unless a read that began later
 * got there first: of two refreshes running at once, the slower one must not bring back the older
 * list. What was kept of an unfinished read has done its work and goes.
 */
async function storeSnapshot(deps: Deps, spaceId: string, snapshot: AlbumSnapshot, startedAt: number): Promise<void> {
  const { album, items, details } = snapshot
  await deps.db.transaction([
    lockAlbum(spaceId, album.id),
    upsertItems(spaceId, album.id, items, details, NOT_SUPERSEDED, [startedAt]),
    {
      sql: `delete from album_items
            where space_id = $1 and album_id = $2
              and item_id not in (select jsonb_array_elements_text($3::text::jsonb))
              and ${NOT_SUPERSEDED}`,
      params: [spaceId, album.id, JSON.stringify(items.map((item) => item.id)), startedAt],
    },
    {
      // last_synced is when the scrape began: that is the moment its list of photos is from.
      sql: `update albums set title = $3, auth_key = $4, item_count = $5, last_synced = $6, last_error = null
            where space_id = $1 and id = $2 and (last_synced is null or last_synced <= $6)`,
      params: [spaceId, album.id, album.title, album.authKey, items.length, startedAt],
    },
    { sql: 'delete from album_checkpoints where space_id = $1 and album_id = $2', params: [spaceId, album.id] },
  ])
}

async function loadCheckpoint(deps: Deps, spaceId: string, albumId: string): Promise<Checkpoint | null> {
  const [row] = await deps.db.query(
    `select started_at, revision, last_page_token, items::text as items, details::text as details
     from album_checkpoints where space_id = $1 and album_id = $2`,
    [spaceId, albumId],
  )
  return row ? checkpointRow.parse(row) : null
}

/** Removes a checkpoint, unless another refresh has saved to it or replaced it since it was loaded. */
const dropCheckpoint = (spaceId: string, albumId: string, checkpoint: Checkpoint): Statement => ({
  sql: 'delete from album_checkpoints where space_id = $1 and album_id = $2 and started_at = $3 and revision = $4',
  params: [spaceId, albumId, checkpoint.startedAt, checkpoint.revision],
})

/**
 * Keeps what a read that stopped early had read, for the next refresh to go on from. `base` is
 * the checkpoint the read was given, if any. A read that went on from it adds to it, and only if
 * no other refresh has added to it meanwhile; a read that began the list anew takes its place.
 *
 * With `showNow`, an album that was never read to its end also shows these photos in the feed.
 * That only ever adds photos: the first whole read is what takes away those that have left.
 */
async function keepProgress(
  deps: Deps,
  spaceId: string,
  partial: AlbumSnapshot,
  base: Checkpoint | null,
  startedAt: number,
  showNow: boolean,
): Promise<void> {
  const albumId = partial.album.id
  const fetched = [...partial.details.values()]
  const save: Statement[] =
    base !== null && partial.resumed
      ? [
          {
            sql: `update album_checkpoints
                  set revision = revision + 1, last_page_token = $5,
                      items = items || $6::text::jsonb, details = details || $7::text::jsonb
                  where space_id = $1 and album_id = $2 and started_at = $3 and revision = $4`,
            params: [
              spaceId,
              albumId,
              base.startedAt,
              base.revision,
              partial.lastPageToken,
              JSON.stringify(partial.items.slice(base.items.length)),
              JSON.stringify(fetched),
            ],
          },
        ]
      : [
          ...(base === null ? [] : [dropCheckpoint(spaceId, albumId, base)]),
          {
            // Not after a later read has stored the whole album: this list is older than that one.
            sql: `insert into album_checkpoints (space_id, album_id, started_at, last_page_token, items, details)
                  select $1, $2, $4::bigint, $5::text, $3::text::jsonb -> 'items', $3::text::jsonb -> 'details'
                  where ${NOT_SUPERSEDED}
                  on conflict (space_id, album_id) do nothing`,
            params: [
              spaceId,
              albumId,
              // Details do not depend on the list, so those of the checkpoint this one replaces stay.
              JSON.stringify({ items: partial.items, details: [...(base?.details ?? []), ...fetched] }),
              startedAt,
              partial.lastPageToken,
            ],
          },
        ]
  const known = new Map([...(base?.details ?? []), ...fetched].map((detail) => [detail.itemId, detail]))
  await deps.db.transaction([
    lockAlbum(spaceId, albumId),
    ...save,
    ...(showNow ? [upsertItems(spaceId, albumId, partial.items, known, NEVER_READ)] : []),
  ])
}

/** How the read of one album ended, when it did not fail. */
type ReadEnd =
  /** The whole album was read and stored. */
  | 'complete'
  /** The time ran out. What was read is kept. */
  | 'paused'
  /** The time ran out before the read brought anything. */
  | 'waiting'

/**
 * Reads one album, going on from where an earlier read stopped when there is one, and stops at
 * `deadline`. The stored album is replaced only by a read that reached the end; until then it is
 * served as it was.
 */
async function readAlbum(deps: Deps, spaceId: string, album: AlbumRow, deadline: number): Promise<ReadEnd> {
  if (deps.now() >= deadline) return 'waiting'
  const [cached, kept] = await Promise.all([
    deps.db.query('select item_id from album_items where space_id = $1 and album_id = $2 and details_fetched', [
      spaceId,
      album.id,
    ]),
    loadCheckpoint(deps, spaceId, album.id),
  ])
  const startedAt = deps.now()
  let base = kept
  if (base !== null && startedAt - base.startedAt > CHECKPOINT_MAX_AGE_MS) {
    await deps.db.transaction([dropCheckpoint(spaceId, album.id, base)])
    base = null
  }
  const keptDetailsById = new Map(base?.details.map((detail) => [detail.itemId, detail]))
  const cachedItemIds = new Set([...cached.map((row) => z.string().parse(row.item_id)), ...keptDetailsById.keys()])

  let partial: AlbumSnapshot | undefined
  let snapshot: AlbumSnapshot
  try {
    snapshot = await fetchAlbum(album.share_url, deps, {
      cachedItemIds,
      ...(base !== null && { resume: base }),
      deadline,
      onIncomplete: (read) => void (partial = read),
    })
  } catch (cause) {
    const kind = cause instanceof GoogleScrapeError ? cause.kind : undefined
    const outOfTime = kind === 'out_of_time'
    // Keeping these is a saving for the next attempt; the scrape's own failure is what gets reported.
    const keeping = async () => {
      if (kind === 'malformed_response' && base !== null) {
        // Google's answers no longer fit what was kept, as when a listed photo has left the album.
        await deps.db.transaction([dropCheckpoint(spaceId, album.id, base)])
      } else if (partial !== undefined && partial.album.id === album.id) {
        await keepProgress(deps, spaceId, partial, base, startedAt, outOfTime && album.last_synced === null)
      }
    }
    await keeping().catch((error: unknown) => console.error('could not keep what an unfinished read had read', error))
    if (!outOfTime) throw cause
    return partial === undefined ? 'waiting' : 'paused'
  }
  if (snapshot.album.id !== album.id) {
    throw new GoogleScrapeError('malformed_response', 'the share link now leads to a different album')
  }
  for (const [id, detail] of keptDetailsById) if (!snapshot.details.has(id)) snapshot.details.set(id, detail)
  await storeSnapshot(deps, spaceId, snapshot, startedAt)
  return 'complete'
}

async function listAlbums(deps: Deps, spaceId: string): Promise<AlbumRow[]> {
  const rows = await deps.db.query(
    `select a.id, a.share_url, a.title, a.last_synced,
            exists (select 1 from album_checkpoints c where c.space_id = a.space_id and c.album_id = a.id) as reading
     from albums a where a.space_id = $1 order by a.created_at, a.id`,
    [spaceId],
  )
  return z.array(albumRow).parse(rows)
}

/**
 * What the manifest is built from: for each album the photos of its last whole read. An album
 * that was never read to its end counts once a read that ran out of time has shown its photos,
 * and is marked as still loading.
 */
async function loadSources(deps: Deps, spaceId: string): Promise<SourceAlbum[]> {
  const [albums, items] = await Promise.all([
    listAlbums(deps, spaceId),
    deps.db.query(
      `select album_id, dedup_key, url, w, h, taken, tz, added, motion_ms, lat, lng, raw_place
       from album_items where space_id = $1 order by album_id, position`,
      [spaceId],
    ),
  ])
  const photos = Map.groupBy(z.array(itemRow).parse(items), (item) => item.album_id)
  const shown = albums.filter((album) => album.last_synced !== null || photos.has(album.id))
  return shown.map((album) => ({
    id: album.id,
    title: album.title,
    loading: album.last_synced === null,
    photos: (photos.get(album.id) ?? []).map((item) => ({
      key: item.dedup_key,
      url: item.url,
      w: item.w,
      h: item.h,
      taken: item.taken,
      tz: item.tz,
      added: item.added,
      motionMs: item.motion_ms,
      location: item.lat !== null && item.lng !== null ? { lat: item.lat, lng: item.lng } : null,
      rawPlace: item.raw_place,
    })),
  }))
}

/**
 * Reads the albums of the space again and stores a new manifest from whatever that brought. An
 * album that fails has the error recorded on it and keeps the photos it had, so one dead link
 * does not hold back the others. An album too large for the time `run` gives keeps what was read
 * and is gone on with by the next refresh; the manifest is marked unfinished until then. Only
 * when no album brought anything is nothing stored: a stale manifest then keeps its claim and is
 * tried again two minutes later.
 */
export async function refreshManifest(deps: Deps, spaceId: string, run: Run): Promise<Refresh> {
  const albums = await listAlbums(deps, spaceId)
  const staleBefore = deps.now() - STALE_AFTER_MS
  // A refresh nobody asked for by hand leaves alone an album it has just read. Without this, a
  // space larger than one run would never be done: finishing one album would start the next anew.
  const isDue = (album: AlbumRow) =>
    run.everyAlbum || album.reading || album.last_synced === null || album.last_synced < staleBefore
  const failed: AlbumFailure[] = []
  const unfinished: Refresh['unfinished'] = []
  let brought = albums.length === 0
  // An album in the middle of a read is known to be large. It goes last, so that it takes the
  // time the others leave instead of their turn.
  for (const album of albums.toSorted((a, b) => Number(a.reading) - Number(b.reading))) {
    if (!isDue(album)) {
      brought = true
      continue
    }
    try {
      const end = await readAlbum(deps, spaceId, album, run.deadline)
      if (end !== 'complete') unfinished.push({ id: album.id, title: album.title })
      if (end !== 'waiting') brought = true
    } catch (cause) {
      failed.push({ id: album.id, title: album.title, cause })
      await deps.db.query('update albums set last_error = $3 where space_id = $1 and id = $2', [
        spaceId,
        album.id,
        describeFailure(cause),
      ])
    }
  }
  if (!brought) return { manifest: null, failed, unfinished }

  const now = deps.now()
  const manifest = buildManifest(await loadSources(deps, spaceId), now)
  const [stored] = await deps.db.query(
    // The body is only replaced when the photos or the album list changed, so a refresh that
    // found nothing new leaves the bytes, and with them the ETag, as they were.
    `insert into manifests (space_id, version, generated_at, body, unfinished) values ($1, $2, $3, $4, $5)
     on conflict (space_id) do update set
       body = case when manifests.version = excluded.version
                    and manifests.body::jsonb -> 'albums' = excluded.body::jsonb -> 'albums'
                   then manifests.body else excluded.body end,
       version = excluded.version, generated_at = excluded.generated_at, refreshing_since = null,
       unfinished = excluded.unfinished
     returning version, body, generated_at, unfinished`,
    [spaceId, manifest.version, now, JSON.stringify(manifest), unfinished.length > 0],
  )
  return { manifest: manifestRow.parse(stored), failed, unfinished }
}

/**
 * The manifest a refresh stored. When no album brought anything, throws the first failure, or
 * `out_of_time` when the time simply ran out before Google had answered.
 */
export function requireManifest({ manifest, failed }: Refresh): StoredManifest {
  if (manifest !== null) return manifest
  throw failed[0]?.cause ?? new GoogleScrapeError('out_of_time', 'Google did not answer in time')
}

/**
 * Builds the stored manifest again from the photos already held, without asking Google: for when
 * an album was taken out of the space. The manifest keeps its age, so it is refreshed when it
 * would have been anyway. Returns `null` when no manifest has been built yet.
 */
export async function rebuildManifest(deps: Deps, spaceId: string): Promise<StoredManifest | null> {
  const current = await readManifest(deps, spaceId)
  if (current === null) return null
  const manifest = buildManifest(await loadSources(deps, spaceId), current.generatedAt)
  const [stored] = await deps.db.query(
    'update manifests set version = $2, body = $3 where space_id = $1 returning version, body, generated_at, unfinished',
    [spaceId, manifest.version, JSON.stringify(manifest)],
  )
  return stored ? manifestRow.parse(stored) : null
}
