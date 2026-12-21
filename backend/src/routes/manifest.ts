import { createHash } from 'node:crypto'
import type { Hono } from 'hono'
import { type AppEnv, requireMember } from '../auth.js'
import type { Deps } from '../deps.js'
import { GoogleScrapeError } from '../google/errors.js'
import { limitPerHour } from '../http.js'
import {
  type StoredManifest,
  backgroundRun,
  claimStaleRefresh,
  readManifest,
  refreshManifest,
  requireManifest,
  waitedRun,
} from '../manifest/service.js'

/** Scrapes a space may ask for in an hour: forced refreshes and attempts at its first manifest. */
const SCRAPES_PER_HOUR = 30

/**
 * A strong tag over the bytes that are served. The version would not do: it names the photo list
 * alone, and the album list can change without it.
 */
function etagOf(manifest: StoredManifest): string {
  return `"${createHash('sha256').update(manifest.body).digest('hex')}"`
}

function etagMatches(header: string | undefined, etag: string): boolean {
  if (header === undefined) return false
  return header.split(',').some((candidate) => {
    const tag = candidate.trim().replace(/^W\//, '')
    return tag === '*' || tag === etag
  })
}

export function registerManifestRoutes(app: Hono<AppEnv>, deps: Deps): void {
  const limitScrapes = (spaceId: string) =>
    limitPerHour(deps.db, deps.now(), `scrapes:${spaceId}`, SCRAPES_PER_HOUR, 'too many refreshes, try again in an hour')

  // Scrape failures are recorded on their album; anything else would vanish here.
  const refreshBehindTheAnswer = (spaceId: string, since?: number) =>
    deps.background(
      refreshManifest(deps, spaceId, backgroundRun(deps, since)).catch((error: unknown) =>
        console.error('manifest refresh failed', error),
      ),
    )

  // Before the first manifest there is no row to hold a refresh claim, so requests that arrive
  // while it is being built wait for that one build instead of each scraping every album. The
  // build stops in time for the app to get an answer: of an album too large for that, the first
  // manifest holds what was read, and the album is marked as loading until the rest has come.
  const firstBuilds = new Map<string, Promise<StoredManifest>>()
  const firstBuild = (spaceId: string): Promise<StoredManifest> => {
    let build = firstBuilds.get(spaceId)
    if (build === undefined) {
      build = limitScrapes(spaceId)
        .then(async () => {
          const began = deps.now()
          const refresh = await refreshManifest(deps, spaceId, waitedRun(deps))
          // Google handed over nothing while the app waited, so the app is told to come back. The
          // run has most of its time left and reads on behind that answer. Otherwise a Google that
          // takes longer for its first answer than the app waits would be asked the same thing
          // by every request, and no manifest would ever be built.
          if (refresh.manifest === null && refresh.unfinished.length > 0) refreshBehindTheAnswer(spaceId, began)
          return requireManifest(refresh)
        })
        .finally(() => firstBuilds.delete(spaceId))
      firstBuilds.set(spaceId, build)
    }
    return build
  }

  app.get('/v1/manifest', async (c) => {
    const { spaceId } = requireMember(c)
    let manifest = await readManifest(deps, spaceId)
    if (manifest === null) {
      manifest = await firstBuild(spaceId)
    } else if (await claimStaleRefresh(deps, spaceId, manifest)) {
      refreshBehindTheAnswer(spaceId)
    }

    const etag = etagOf(manifest)
    c.header('ETag', etag)
    c.header('Cache-Control', 'private, no-cache')
    if (etagMatches(c.req.header('if-none-match'), etag)) return c.body(null, 304)
    return c.body(manifest.body, 200, { 'Content-Type': 'application/json; charset=utf-8' })
  })

  app.post('/v1/manifest/refresh', async (c) => {
    const { spaceId } = requireMember(c)
    await limitScrapes(spaceId)
    const refresh = await refreshManifest(deps, spaceId, waitedRun(deps))
    const manifest = requireManifest(refresh)
    return c.json({
      version: manifest.version,
      generatedAt: manifest.generatedAt,
      // Albums that could not be read this time; the manifest holds what the others brought.
      failed: refresh.failed.map(({ id, title, cause }) => ({
        id,
        title,
        error: cause instanceof GoogleScrapeError ? cause.kind : 'internal_error',
      })),
      // Albums too large to read in one go. The read goes on each time the manifest is asked for.
      unfinished: refresh.unfinished,
    })
  })
}
