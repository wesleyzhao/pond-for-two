import { createHmac } from 'node:crypto'
import type { Context, Hono } from 'hono'
import { z } from 'zod'
import { type AppEnv, requireMember } from '../auth.js'
import type { Deps } from '../deps.js'
import { GoogleScrapeError } from '../google/errors.js'
import { ApiError, dbInt, limitPerHour, madePerHour, notFound, parse, parseBody, uuid } from '../http.js'
import { rebuildManifest, refreshManifest, waitedRun } from '../manifest/service.js'
import {
  addAlbum,
  createSpace,
  memberPatch,
  newSpaceInput,
  readSpace,
  removeAlbum,
  spacePatch,
  updateMember,
  updateSpace,
} from '../spaces.js'

// Two counts by the hour for a new space and for a new album. What is made is held to a small
// number, and is counted at the moment it is written. Tries are held to a much larger one,
// because a try that fails on the link or on Google is usually a person finding the right link,
// and still has to end somewhere: each one makes the server ask Google. The buckets carry other
// names than the ones before 2026-12-20 (`spaces:` and `albums:`, which counted every try against
// the small number), so that what those had counted locks nobody out once this is live.
//
// Over the hour, two ceilings that the spaces table itself counts: spaces made from one address
// in the last day, and spaces made through this route at all. The source is public, so these
// are what bound what a stranger can make the server hold and ask Google for. Each can be set
// from the environment (src/env-limits.ts); 0 for `spacesMax` closes the route.
export const spaceLimits = {
  spacesPerHourPerAddress: 5,
  /** Across all addresses, so spreading the requests over many of them does not lift the cap. */
  spacesPerHour: 30,
  spaceTriesPerHourPerAddress: 30,
  /** Only tries that name an album count here: the others do not make the server ask Google. */
  spaceTriesPerHour: 300,
  spacesPerDayPerAddress: 20,
  /** Spaces made through POST /v1/spaces, ever. The ones the operator makes are not counted. */
  spacesMax: 200,
}
/** Adding or removing an album scrapes or rebuilds the whole space. */
const ALBUM_CHANGES_PER_HOUR = 10
/** As many as the scrapes a space may ask for in an hour: a try can cost one. */
const ALBUM_TRIES_PER_HOUR = 30

const albumId = z.string().regex(/^[A-Za-z0-9_-]{1,200}$/, 'must be an album id')

/** Vercel sets `x-real-ip` itself, so a client cannot pick its own bucket. */
function clientIp(c: Context): string {
  return c.req.header('x-real-ip') ?? c.req.header('x-forwarded-for')?.split(',')[0]?.trim() ?? 'unknown'
}

/** The eight groups of an IPv6 address as numbers, or null when it is not one. */
function ipv6Groups(address: string): number[] | null {
  const [head = '', tail, ...more] = address.split('::')
  if (more.length > 0) return null
  const split = (part: string) => (part === '' ? [] : part.split(':'))
  const left = split(head)
  const right = split(tail ?? '')
  // An IPv4 address at the end (`::ffff:192.0.2.1`) stands for the last two groups.
  const last = right.length > 0 ? right : left
  const dotted = last.at(-1)?.split('.')
  if (dotted !== undefined && dotted.length === 4) {
    const octets = dotted.map(Number)
    if (octets.some((octet) => !Number.isInteger(octet) || octet < 0 || octet > 255)) return null
    last.splice(-1, 1, ((octets[0]! << 8) | octets[1]!).toString(16), ((octets[2]! << 8) | octets[3]!).toString(16))
  }
  const missing = 8 - left.length - right.length
  if (tail === undefined ? missing !== 0 : missing < 1) return null
  const groups = [...left, ...Array<string>(tail === undefined ? 0 : missing).fill('0'), ...right]
  if (!groups.every((group) => /^[0-9a-f]{1,4}$/i.test(group))) return null
  return groups.map((group) => parseInt(group, 16))
}

/**
 * The network an address belongs to, as far as limits are concerned. An IPv4 address is itself.
 * Of IPv6 only the first 56 bits count: one subscriber is usually handed a /56 or a /64, so an
 * address picked anew from one's own network is still the same network here. An IPv4 address
 * written as IPv6 (`::ffff:a.b.c.d`) is the IPv4 address.
 */
export function addressNetwork(address: string): string {
  const bare = address.trim().replace(/^\[|\]$/g, '').replace(/%.*$/, '')
  if (!bare.includes(':')) return bare
  const groups = ipv6Groups(bare)
  if (groups === null) return bare
  if (groups.slice(0, 5).every((group) => group === 0) && groups[5] === 0xffff) {
    return [groups[6]! >> 8, groups[6]! & 255, groups[7]! >> 8, groups[7]! & 255].join('.')
  }
  const prefix = [...groups.slice(0, 3), groups[3]! & 0xff00].map((group) => group.toString(16)).join(':')
  return `${prefix}::/56`
}

/**
 * What the limits and the spaces table know an address by: a keyed hash of its network. The key
 * is the admin token, a secret the server has anyway, so that the stored value cannot be turned
 * back into an address by hashing all four billion of them.
 */
export function addressKey(address: string, secret: string): string {
  return createHmac('sha256', secret).update(addressNetwork(address)).digest('hex')
}

const DAY_MS = 24 * 60 * 60 * 1000
const madeCounts = z.object({ from_address: dbInt, everyone: dbInt })

/**
 * The two ceilings the spaces table counts: spaces made from `address` in the last day, and
 * spaces made through the public route ever. Checked before Google is asked, and again right
 * before the write. Two tries at the same moment can both pass the second check, so either
 * ceiling can be passed by as many tries as run at once; the hourly counts, which are exact,
 * bound that.
 */
async function checkCeilings(deps: Deps, address: string): Promise<void> {
  const [row] = await deps.db.query(
    `select count(*) filter (where created_from = $1 and created_at > $2) as from_address,
            count(*) as everyone
     from spaces where created_from is not null`,
    [address, deps.now() - DAY_MS],
  )
  const counts = madeCounts.parse(row)
  // The shipped app reads only the status here, and words every 429 as "too many tries, wait an
  // hour" and every other refusal as "we couldn't set up your space, try again in a few minutes".
  // A full day at one address is too many tries, so 429 is the closer of the two; a route the
  // operator closed is nothing the person did, so it is 503. The codes are for later builds.
  if (counts.everyone >= spaceLimits.spacesMax) {
    throw new ApiError(503, 'spaces_closed', 'no new spaces are being made right now')
  }
  if (counts.from_address >= spaceLimits.spacesPerDayPerAddress) {
    throw new ApiError(429, 'daily_limit', 'too many spaces created from this address today, try again tomorrow')
  }
}

/** Public: must be registered before the space auth middleware. */
export function registerSpaceCreation(app: Hono<AppEnv>, deps: Deps): void {
  app.post('/v1/spaces', async (c) => {
    const address = addressKey(clientIp(c), deps.adminToken)
    // Counted before the body is read, so junk from one address runs into the limit as well.
    await limitPerHour(
      deps.db,
      deps.now(),
      `space-tries:${address}`,
      spaceLimits.spaceTriesPerHourPerAddress,
      'too many tries at creating a space from this address, try again in an hour',
    )
    const input = await parseBody(c, newSpaceInput)
    // Only a try that names an album makes the server ask Google, which is what this count is
    // for. A space without one costs nothing a stranger could run up across addresses here, so
    // it does not spend the allowance every new couple shares.
    if (input.albumUrls.length > 0) {
      await limitPerHour(
        deps.db,
        deps.now(),
        'space-tries:everyone',
        spaceLimits.spaceTriesPerHour,
        'too many tries at creating a space right now, try again in an hour',
      )
    }
    await checkCeilings(deps, address)
    const created = await madePerHour(
      deps.db,
      deps.now(),
      [
        {
          bucket: `spaces-made:${address}`,
          max: spaceLimits.spacesPerHourPerAddress,
          message: 'too many spaces created from this address, try again in an hour',
        },
        {
          bucket: 'spaces-made:everyone',
          max: spaceLimits.spacesPerHour,
          message: 'too many spaces are being created right now, try again in an hour',
        },
      ],
      (take) =>
        createSpace(deps, input, undefined, async () => {
          await checkCeilings(deps, address)
          await take()
        }, address),
    )
    return c.json(created, 201)
  })
}

export function registerSpaceRoutes(app: Hono<AppEnv>, deps: Deps): void {
  // The one route that works without X-Member: a freshly joined phone lists the members here to
  // ask which of them is holding it.
  app.get('/v1/space', async (c) => c.json(await readSpace(deps, c.get('caller').spaceId)))

  app.patch('/v1/space', async (c) => {
    const { spaceId } = requireMember(c)
    return c.json(await updateSpace(deps, spaceId, await parseBody(c, spacePatch)))
  })

  app.patch('/v1/members/:id', async (c) => {
    const { spaceId } = requireMember(c)
    const memberId = parse(uuid, c.req.param('id'), 'id')
    return c.json(await updateMember(deps, spaceId, memberId, await parseBody(c, memberPatch)))
  })

  /** Counts an album change at the moment `change` takes it; one that fails is not counted. */
  const albumChange = <T>(spaceId: string, change: (take: () => Promise<void>) => Promise<T>) =>
    madePerHour(
      deps.db,
      deps.now(),
      [{ bucket: `albums-changed:${spaceId}`, max: ALBUM_CHANGES_PER_HOUR, message: 'too many album changes, try again in an hour' }],
      change,
    )

  app.post('/v1/albums', async (c) => {
    const { spaceId } = requireMember(c)
    const { url } = await parseBody(c, z.object({ url: z.string().max(500) }))
    await limitPerHour(deps.db, deps.now(), `album-tries:${spaceId}`, ALBUM_TRIES_PER_HOUR, 'too many tries at adding an album, try again in an hour')
    return albumChange(spaceId, async (take) => {
      // One limit for checking the link and for the scrape: the app waits for both.
      const run = waitedRun(deps)
      // Taken once the link has opened, before the album is written and scraped. A link that
      // does not open takes nothing, so tries at the same moment are not turned away for it.
      // An album that opens and then fails its scrape holds its one for as long as that scrape
      // takes, because the scrape is what the count is there to bound.
      const album = await addAlbum(deps, spaceId, url, run.deadline, take)
      // Scraped right away so the reply can say which manifest holds the new photos. Of an album
      // too large to read while the app waits, that manifest holds the part that was read.
      const refresh = await refreshManifest(deps, spaceId, run)
      const own = refresh.failed.find((failure) => failure.id === album.id)
      // A new album that could not be scraped is not kept: it would only fail every later refresh.
      // Nor is one added while Google answered nothing at all, which the app is told as a failure.
      if (album.added && (own !== undefined || refresh.manifest === null)) {
        await removeAlbum(deps, spaceId, album.id, true)
      }
      if (own !== undefined) throw own.cause
      // Without a manifest and without a failure of its own, this album was still being waited
      // for when the time ran out. Another album's failure is not this link's: the app would
      // word a dead album elsewhere in the space as "that link doesn't open an album".
      if (refresh.manifest === null) throw new GoogleScrapeError('out_of_time', 'Google did not answer in time')
      // Another album failing is not this one's failure: the manifest took the new photos in anyway.
      return c.json({
        album: { id: album.id, title: album.title, count: album.itemCount },
        version: refresh.manifest.version,
      })
    })
  })

  // The way out when an album was unshared or deleted in Google Photos and fails every refresh.
  app.delete('/v1/albums/:id', async (c) => {
    const { spaceId } = requireMember(c)
    const id = parse(albumId, c.req.param('id'), 'id')
    return albumChange(spaceId, async (take) => {
      await take()
      if (!(await removeAlbum(deps, spaceId, id))) throw notFound('no such album in this space')
      const manifest = await rebuildManifest(deps, spaceId)
      return c.json({ version: manifest?.version ?? null })
    })
  })
}
