import { beforeAll, describe, expect, it } from 'vitest'
import type { Manifest } from '../src/manifest/build.js'
import { type FakeAlbum, type SeenRequest, fakeAlbum, fakePhoto, rawItem, sharePageHtml } from './support/fake-google.js'
import { type Harness, type TestSpace, createHarness } from './support/harness.js'

const MINUTE = 60_000

let h: Harness

beforeAll(async () => {
  h = await createHarness()
})

const isBatch = (request: SeenRequest) => request.method === 'POST'
const down = () => new Response('unavailable', { status: 503 })

/** Makes Google fail the next request and its one retry. */
function googleDownOnce(): void {
  h.google.interceptNext(() => true, down)
  h.google.interceptNext(() => true, down)
}

async function manifestOf(space: TestSpace): Promise<{ etag: string; manifest: Manifest }> {
  const response = await space.theo('GET', '/v1/manifest')
  expect(response.status).toBe(200)
  return { etag: response.headers.get('etag')!, manifest: (await response.json()) as Manifest }
}

async function albumState(space: TestSpace, album: FakeAlbum) {
  const [row] = await h.db.query('select last_error, last_synced, item_count from albums where space_id = $1 and id = $2', [
    space.id,
    album.id,
  ])
  return row!
}

/** A space whose manifest has been built and has since gone stale. */
async function staleSpace(album: FakeAlbum): Promise<{ space: TestSpace; etag: string }> {
  const space = await h.createSpace([album])
  const { etag } = await manifestOf(space)
  h.clock.now += 16 * MINUTE
  return { space, etag }
}

describe('GET /v1/manifest', () => {
  it('builds the manifest on first use and serves it with a strong ETag', async () => {
    const album = fakeAlbum('First', 7)
    const space = await h.createSpace([album])

    const response = await space.theo('GET', '/v1/manifest')
    const manifest = (await response.json()) as Manifest

    expect(response.status).toBe(200)
    expect(response.headers.get('etag')).toMatch(/^"[0-9a-f]{64}"$/)
    expect(manifest.version).toMatch(/^[0-9a-f]{64}$/)
    expect(response.headers.get('content-type')).toContain('application/json')
    expect(manifest.generatedAt).toBe(h.clock.now)
    expect(manifest.albums).toEqual([{ id: album.id, title: 'First', count: 7 }])
    expect(manifest.photos.map((p) => p.key)).toEqual(album.photos.map((p) => p.key))
    expect(manifest.photos[0]).toMatchObject({ lat: 10.25, lng: 20.5, place: 'Duckburg, CA' })
    expect(manifest.photos[1]).toMatchObject({ place: 'Pondtown, Freedonia' })
    expect(manifest.photos[6]).toMatchObject({ live: 1506 })
  })

  it('answers 304 without a body when the client already has this version', async () => {
    const space = await h.createSpace([fakeAlbum('Cached', 3)])
    const { etag } = await manifestOf(space)

    const same = await space.iris('GET', '/v1/manifest', { headers: { 'if-none-match': etag } })
    const weak = await space.iris('GET', '/v1/manifest', { headers: { 'if-none-match': `"other", W/${etag}` } })
    const other = await space.iris('GET', '/v1/manifest', { headers: { 'if-none-match': '"other"' } })

    expect([same.status, await same.text(), same.headers.get('etag')]).toEqual([304, '', etag])
    expect(weak.status).toBe(304)
    expect(other.status).toBe(200)
  })

  it('serves a fresh manifest without contacting Google', async () => {
    const space = await h.createSpace([fakeAlbum('Fresh', 3)])
    await manifestOf(space)
    const before = h.google.requests.length
    h.clock.now += 14 * MINUTE

    await manifestOf(space)

    expect(h.google.requests.length).toBe(before)
    expect(h.backgroundTasks()).toBe(0)
  })

  it('merges the albums of a space and counts a shared photo once', async () => {
    const one = fakeAlbum('One', 3)
    const two = fakeAlbum('Two', 2)
    two.photos.push({ ...one.photos[0]!, id: 'AF1QipFAKEITEMsecondcopy', added: one.photos[0]!.added + 1000 })
    const space = await h.createSpace([one, two])

    const { manifest } = await manifestOf(space)

    expect(manifest.albums.map((album) => album.count)).toEqual([3, 3])
    expect(manifest.photos).toHaveLength(5)
    expect(manifest.photos.find((p) => p.key === one.photos[0]!.key)?.added).toBe(one.photos[0]!.added)
  })

  it('answers 502 and stores nothing when the first build fails', async () => {
    const album = fakeAlbum('Unreachable', 3)
    const space = await h.createSpace([album])
    googleDownOnce()

    const response = await space.theo('GET', '/v1/manifest')

    expect(response.status).toBe(502)
    expect(await response.json()).toMatchObject({ error: { code: 'google_unavailable' } })
    expect((await albumState(space, album)).last_error).toBe('server_error: Google answered 503')
    expect((await manifestOf(space)).manifest.photos).toHaveLength(3)
  })
})

describe('a stale manifest', () => {
  it('is served as it is while one background refresh brings the new photos', async () => {
    const album = fakeAlbum('Growing', 4)
    const { space, etag } = await staleSpace(album)
    const added = fakePhoto({ location: { lat: 1, lng: 2, place: 'Chicago, IL' } })
    album.photos.push(added)
    const requestsBefore = h.google.requests.length

    const [first, second] = await Promise.all([space.theo('GET', '/v1/manifest'), space.iris('GET', '/v1/manifest')])

    expect([first.headers.get('etag'), second.headers.get('etag')]).toEqual([etag, etag])
    expect(h.backgroundTasks()).toBe(1)
    await h.settle()

    const refreshed = await manifestOf(space)
    expect(refreshed.etag).not.toBe(etag)
    expect(refreshed.manifest.photos).toHaveLength(5)
    expect(refreshed.manifest.photos.at(-1)).toMatchObject({ key: added.key, place: 'Chicago, IL' })
    expect(refreshed.manifest.generatedAt).toBe(h.clock.now)
    const detailIds = h.google.requests.slice(requestsBefore).flatMap((request) => request.detailIds)
    expect(detailIds).toEqual([added.id])
  })

  it('keeps its version and bytes when the refresh finds nothing new', async () => {
    const { space, etag } = await staleSpace(fakeAlbum('Still', 3))
    const before = await (await space.theo('GET', '/v1/manifest')).text()
    await h.settle()

    const after = await space.theo('GET', '/v1/manifest', { headers: { 'if-none-match': etag } })
    const body = await (await space.theo('GET', '/v1/manifest')).text()

    expect(after.status).toBe(304)
    expect(body).toBe(before)
    expect(h.backgroundTasks()).toBe(0)
  })

  it('drops photos that left the album', async () => {
    const album = fakeAlbum('Shrinking', 4)
    const { space } = await staleSpace(album)
    const [removed] = album.photos.splice(1, 1)

    await space.theo('GET', '/v1/manifest')
    await h.settle()

    const { manifest } = await manifestOf(space)
    expect(manifest.photos).toHaveLength(3)
    expect(manifest.photos.map((p) => p.key)).not.toContain(removed!.key)
  })

  it('survives a failed refresh, records the error and recovers later', async () => {
    const album = fakeAlbum('Flaky', 3)
    const { space, etag } = await staleSpace(album)
    album.photos.push(fakePhoto())
    googleDownOnce()

    await space.theo('GET', '/v1/manifest')
    await h.settle()

    expect((await manifestOf(space)).etag).toBe(etag)
    expect(await albumState(space, album)).toMatchObject({ last_error: 'server_error: Google answered 503', item_count: 3 })

    // The failed attempt still holds the claim, so the next request does not hammer Google.
    expect(h.backgroundTasks()).toBe(0)

    h.clock.now += 2 * MINUTE + 1
    await space.theo('GET', '/v1/manifest')
    expect(h.backgroundTasks()).toBe(1)
    await h.settle()

    expect((await manifestOf(space)).manifest.photos).toHaveLength(4)
    expect(await albumState(space, album)).toMatchObject({ last_error: null, last_synced: h.clock.now, item_count: 4 })
  })

  it('is not replaced by a partial one when part of the scrape is malformed', async () => {
    const album = fakeAlbum('Half broken', 2)
    const { space, etag } = await staleSpace(album)
    album.photos.push(fakePhoto(), fakePhoto())
    h.google.interceptNext(isBatch, () => new Response(")]}'\n\n10\n[[\"wrb.fr\",\"fDcn4b\",\"[[1]]\"]]\n"))

    await space.theo('GET', '/v1/manifest')
    await h.settle()

    expect((await manifestOf(space)).etag).toBe(etag)
    expect((await albumState(space, album)).last_error).toMatch(/^malformed_response: /)
  })
})

describe('a scrape that lists fewer photos than the album holds', () => {
  const isSharePage = (request: SeenRequest) => request.url.pathname.startsWith('/share/')

  it.each([
    ['none', 0],
    ['all but one', 2],
  ])('does not replace the manifest when Google lists %s of the photos', async (_, listed) => {
    const album = fakeAlbum('Cut short', 3)
    const { space, etag } = await staleSpace(album)
    const items = album.photos.slice(0, listed).map(rawItem)
    h.google.interceptNext(isSharePage, () => new Response(sharePageHtml(album, items, '', '-1')))

    await space.theo('GET', '/v1/manifest')
    await h.settle()

    const after = await manifestOf(space)
    expect(after.etag).toBe(etag)
    expect(after.manifest.photos).toHaveLength(3)
    expect((await albumState(space, album)).last_error).toMatch(/^malformed_response: /)
  })
})

describe('POST /v1/manifest/refresh', () => {
  it('re-scrapes now and returns the new version', async () => {
    const album = fakeAlbum('Forced', 2)
    const space = await h.createSpace([album])
    const { etag } = await manifestOf(space)
    album.photos.push(fakePhoto())

    const response = await space.iris('POST', '/v1/manifest/refresh')
    const refreshed = (await response.json()) as { version: string; generatedAt: number }

    expect(response.status).toBe(200)
    expect(refreshed).toMatchObject({ generatedAt: h.clock.now, failed: [] })
    const after = await manifestOf(space)
    expect(after.etag).not.toBe(etag)
    expect(after.manifest.version).toBe(refreshed.version)
    expect(after.manifest.photos).toHaveLength(3)
  })

  it('answers 502 and keeps the manifest when Google fails', async () => {
    const album = fakeAlbum('Forced flaky', 2)
    const space = await h.createSpace([album])
    const { etag } = await manifestOf(space)
    album.photos.push(fakePhoto())
    googleDownOnce()

    const response = await space.theo('POST', '/v1/manifest/refresh')

    expect(response.status).toBe(502)
    expect((await manifestOf(space)).etag).toBe(etag)
  })

  it('allows thirty an hour per space, and the first manifest counts as one', async () => {
    const hour = 60 * MINUTE
    h.clock.now = Math.ceil(h.clock.now / hour) * hour
    const space = await h.createSpace([fakeAlbum('Tapped a lot', 1)])
    const other = await h.createSpace([fakeAlbum('Left alone', 1)])
    const { etag } = await manifestOf(space)
    const refresh = async (who: TestSpace) => (await who.theo('POST', '/v1/manifest/refresh')).status

    const statuses = []
    for (let i = 0; i < 30; i++) statuses.push(await refresh(space))

    expect(statuses).toEqual([...Array.from({ length: 29 }, () => 200), 429])
    const requestsBefore = h.google.requests.length
    const refused = await space.iris('POST', '/v1/manifest/refresh')
    expect(await refused.json()).toMatchObject({ error: { code: 'rate_limited' } })
    expect(h.google.requests.length).toBe(requestsBefore)
    // Reading is not refreshing, and another space has its own allowance.
    expect((await manifestOf(space)).etag).toBe(etag)
    expect(await refresh(other)).toBe(200)

    h.clock.now += hour
    expect(await refresh(space)).toBe(200)
  })
})

describe('a space where one album stopped working', () => {
  /** Two albums with a built manifest; the second is then taken down in Google Photos. */
  async function withDeadAlbum() {
    const alive = fakeAlbum('Alive', 3)
    const dead = fakeAlbum('Unshared', 2)
    const space = await h.createSpace([alive, dead])
    const { etag } = await manifestOf(space)
    h.google.remove(dead)
    return { space, alive, dead, etag }
  }

  it('still takes in the new photos of the other on a forced refresh, and says which album failed', async () => {
    const { space, alive, dead } = await withDeadAlbum()
    const added = fakePhoto()
    alive.photos.push(added)

    const response = await space.theo('POST', '/v1/manifest/refresh')
    const refreshed = (await response.json()) as { version: string; failed: unknown[] }

    expect(response.status).toBe(200)
    expect(refreshed.failed).toEqual([{ id: dead.id, title: 'Unshared', error: 'album_not_found' }])
    const { manifest } = await manifestOf(space)
    expect(manifest.version).toBe(refreshed.version)
    // The dead album keeps the photos it had.
    expect(manifest.photos).toHaveLength(6)
    expect(manifest.photos.map((p) => p.key)).toContain(added.key)
    expect((await albumState(space, dead)).last_error).toBe('album_not_found: Google does not know this album')
    expect((await albumState(space, alive)).last_error).toBeNull()
  })

  it('still takes them in on background refreshes, at the usual pace', async () => {
    const { space, alive } = await withDeadAlbum()
    alive.photos.push(fakePhoto())
    h.clock.now += 16 * MINUTE

    await space.theo('GET', '/v1/manifest')
    await h.settle()

    const { manifest } = await manifestOf(space)
    expect(manifest.photos).toHaveLength(6)
    expect(manifest.generatedAt).toBe(h.clock.now)
    // The manifest is as fresh as it can be: the dead album is not tried again every two minutes.
    h.clock.now += 3 * MINUTE
    await space.theo('GET', '/v1/manifest')
    expect(h.backgroundTasks()).toBe(0)
  })

  it('builds the first manifest from the albums that can be read', async () => {
    const alive = fakeAlbum('Alive from the start', 3)
    const dead = fakeAlbum('Gone before the first look', 2)
    const space = await h.createSpace([alive, dead])
    h.google.remove(dead)

    const { manifest } = await manifestOf(space)

    expect(manifest.albums).toEqual([{ id: alive.id, title: 'Alive from the start', count: 3 }])
    expect(manifest.photos).toHaveLength(3)
  })

  it('comes back by itself when the album does', async () => {
    const { space, dead } = await withDeadAlbum()
    await space.theo('POST', '/v1/manifest/refresh')
    h.google.add(dead)
    dead.photos.push(fakePhoto())

    const refreshed = (await (await space.theo('POST', '/v1/manifest/refresh')).json()) as { failed: unknown[] }

    expect(refreshed.failed).toEqual([])
    expect((await manifestOf(space)).manifest.photos).toHaveLength(6)
    expect((await albumState(space, dead)).last_error).toBeNull()
  })
})

describe('refreshes that overlap', () => {
  const asksForDetails = (request: SeenRequest) => request.detailIds.length > 0

  it('do not let the slower, older one bring back the older list', async () => {
    const album = fakeAlbum('Raced', 4)
    const space = await h.createSpace([album])
    const slow = h.google.holdNext(asksForDetails)
    const older = space.theo('POST', '/v1/manifest/refresh')
    await slow.arrived

    h.clock.now += 5000
    const added = fakePhoto()
    album.photos.push(added)
    expect((await space.iris('POST', '/v1/manifest/refresh')).status).toBe(200)
    expect((await manifestOf(space)).manifest.photos).toHaveLength(5)

    h.clock.now += 5000
    slow.release()
    expect((await older).status).toBe(200)

    const { manifest } = await manifestOf(space)
    expect(manifest.photos.map((p) => p.key)).toContain(added.key)
    expect(manifest.albums).toEqual([{ id: album.id, title: 'Raced', count: 5 }])
    expect(await albumState(space, album)).toMatchObject({ item_count: 5, last_error: null })
  })

  it('share one scrape while the first manifest is being built', async () => {
    const album = fakeAlbum('Opened on both phones', 50)
    const space = await h.createSpace([album])
    const requestsBefore = h.google.requests.length

    const responses = await Promise.all([
      space.theo('GET', '/v1/manifest'),
      space.iris('GET', '/v1/manifest'),
      space.theo('GET', '/v1/manifest'),
    ])

    expect(responses.map((response) => response.status)).toEqual([200, 200, 200])
    // The album page and two details calls, once.
    expect(h.google.requests.length - requestsBefore).toBe(3)
  })
})

describe('a scrape that fails half way through the details', () => {
  const asksForDetails = (request: SeenRequest) => request.detailIds.length > 0
  const throttled = () => new Response('slow down', { status: 429 })

  it('keeps the details that did arrive, so the next attempt only asks for the rest', async () => {
    const album = fakeAlbum('Throttled', 130)
    const space = await h.createSpace([album])
    h.google.interceptNext(asksForDetails, throttled)

    const failed = await space.theo('GET', '/v1/manifest')

    expect(failed.status).toBe(502)
    expect(await failed.json()).toMatchObject({ error: { code: 'google_unavailable', message: 'http_error: Google answered 429' } })
    // They wait with the list in the album's checkpoint. Nothing of the album is shown yet.
    const [kept] = await h.db.query(
      'select jsonb_array_length(items) as items, jsonb_array_length(details) as details from album_checkpoints where space_id = $1',
      [space.id],
    )
    expect(kept).toEqual({ items: 130, details: 90 })
    expect(await h.db.query('select 1 from album_items where space_id = $1', [space.id])).toEqual([])
    expect(await albumState(space, album)).toMatchObject({ last_synced: null, last_error: 'http_error: Google answered 429' })

    const requestsBefore = h.google.requests.length
    const { manifest } = await manifestOf(space)

    expect(manifest.photos).toHaveLength(130)
    const asked = h.google.requests.slice(requestsBefore).flatMap((request) => request.detailIds)
    expect(asked).toHaveLength(40)
  })

  it('does not show the kept part of an album that was never read to the end', async () => {
    const whole = fakeAlbum('Whole', 2)
    const half = fakeAlbum('Half', 90)
    const space = await h.createSpace([whole, half])
    h.google.interceptNext((request) => asksForDetails(request) && request.url.search.includes(half.id), throttled)

    const { manifest } = await manifestOf(space)

    expect(manifest.albums).toEqual([{ id: whole.id, title: 'Whole', count: 2 }])
    expect(manifest.photos).toHaveLength(2)

    await space.theo('POST', '/v1/manifest/refresh')
    expect((await manifestOf(space)).manifest.photos).toHaveLength(92)
  })
})

describe('the album list', () => {
  it('follows a renamed album although no photo changed, without calling it new photos', async () => {
    const album = fakeAlbum('Old name', 2)
    const space = await h.createSpace([album])
    const before = await manifestOf(space)
    album.title = 'New name'

    await space.theo('POST', '/v1/manifest/refresh')

    const revalidated = await space.iris('GET', '/v1/manifest', { headers: { 'if-none-match': before.etag } })
    expect(revalidated.status).toBe(200)
    const manifest = (await revalidated.json()) as Manifest
    expect(manifest.albums).toEqual([{ id: album.id, title: 'New name', count: 2 }])
    expect(manifest.version).toBe(before.manifest.version)
    expect(revalidated.headers.get('etag')).not.toBe(before.etag)
  })
})
