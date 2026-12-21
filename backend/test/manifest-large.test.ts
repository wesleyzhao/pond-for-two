import { afterEach, beforeAll, beforeEach, describe, expect, it } from 'vitest'
import { BACKGROUND_BUDGET_MS, WAITED_BUDGET_MS } from '../src/budget.js'
import type { Manifest } from '../src/manifest/build.js'
import { type FakeAlbum, type SeenRequest, batchResponseText, fakeAlbum, fakePhoto } from './support/fake-google.js'
import { type Harness, type TestSpace, createHarness } from './support/harness.js'

/**
 * Albums that take Google longer to hand over than one run of the function has. The fake Google
 * answers on the fake clock, so "three seconds an answer" costs the test no time.
 */
const SECOND = 1000
const MINUTE = 60 * SECOND
const DAY = 24 * 60 * MINUTE

let h: Harness

beforeAll(async () => {
  h = await createHarness()
})

beforeEach(() => {
  h.google.pageSize = 20
})

// Every test has its own space, but all share the clock: nothing of one test may still be
// reading, or be slow, when the next one begins.
afterEach(async () => {
  h.google.latency = 0
  h.google.hanging = false
  await h.settle()
})

const asksForPage = (request: SeenRequest) => request.pageTokens.length > 0
const tokensAsked = (from: number) => h.google.requests.slice(from).flatMap((request) => request.pageTokens)
const keysOf = (album: FakeAlbum) => album.photos.map((photo) => photo.key)
const sorted = (keys: string[]) => [...keys].sort()

async function manifestOf(space: TestSpace): Promise<{ etag: string; manifest: Manifest }> {
  const response = await space.theo('GET', '/v1/manifest')
  expect(response.status).toBe(200)
  return { etag: response.headers.get('etag')!, manifest: (await response.json()) as Manifest }
}

interface Refreshed {
  version: string
  failed: { id: string; error: string }[]
  unfinished: { id: string; title: string }[]
}

async function refresh(space: TestSpace): Promise<Refreshed> {
  const response = await space.theo('POST', '/v1/manifest/refresh')
  expect(response.status).toBe(200)
  return (await response.json()) as Refreshed
}

/** What is kept of the album's unfinished read, if anything. */
async function checkpointOf(space: TestSpace, album: FakeAlbum) {
  const [row] = await h.db.query(
    `select started_at, revision, last_page_token, items::text as items, details::text as details
     from album_checkpoints where space_id = $1 and album_id = $2`,
    [space.id, album.id],
  )
  if (row === undefined) return null
  return {
    startedAt: Number(row.started_at),
    revision: Number(row.revision),
    lastPageToken: row.last_page_token,
    itemIds: (JSON.parse(String(row.items)) as { id: string }[]).map((item) => item.id),
    details: (JSON.parse(String(row.details)) as unknown[]).length,
  }
}

/** The manifest as it is stored now. Unlike a request for it, this does not have an unfinished read go on. */
async function storedManifest(space: TestSpace): Promise<Manifest> {
  const [row] = await h.db.query('select body from manifests where space_id = $1', [space.id])
  return JSON.parse(String(row!.body)) as Manifest
}

async function storedKeys(space: TestSpace, album: FakeAlbum): Promise<string[]> {
  const rows = await h.db.query(
    'select dedup_key from album_items where space_id = $1 and album_id = $2 order by position',
    [space.id, album.id],
  )
  return rows.map((row) => String(row.dedup_key))
}

/** Everything stored of the album, row by row: what the manifest is built from. */
async function storedRows(space: TestSpace, album: FakeAlbum) {
  return h.db.query('select * from album_items where space_id = $1 and album_id = $2 order by item_id', [space.id, album.id])
}

/** The bytes that are served, as they are stored. */
async function storedBody(space: TestSpace): Promise<string> {
  const [row] = await h.db.query('select body from manifests where space_id = $1', [space.id])
  return String(row!.body)
}

/**
 * Asks for the manifest the way the app keeps doing, letting each background run end, until no
 * read is unfinished any more. Returns the manifest stored then. No photo may leave on the way.
 */
async function askUntilWhole(space: TestSpace): Promise<Manifest> {
  let shown: string[] = []
  for (let asks = 0; asks < 30; asks++) {
    await space.theo('GET', '/v1/manifest')
    const asked = h.clock.now
    await h.settle()
    expect(h.clock.now - asked).toBeLessThanOrEqual(BACKGROUND_BUDGET_MS)
    const [row] = await h.db.query('select unfinished from manifests where space_id = $1', [space.id])
    if (row === undefined) continue
    const manifest = await storedManifest(space)
    const keys = manifest.photos.map((photo) => photo.key)
    expect(shown.filter((key) => !keys.includes(key))).toEqual([])
    shown = keys
    if (row.unfinished === false) return manifest
  }
  throw new Error('the read was still unfinished after thirty requests')
}

/** The manifest of another space, which reads the same album in one go. */
async function readInOneGo(album: FakeAlbum): Promise<Manifest> {
  const { latency } = h.google
  h.google.latency = 0
  const other = await h.createSpace([album])
  const { manifest } = await manifestOf(other)
  h.google.latency = latency
  return manifest
}

/**
 * A space whose album of 200 photos was read for the twelve seconds a waited request has, at
 * three seconds an answer: the album page and two more pages, 60 photos. The fourth answer would
 * have come at the twelfth second, which is too late.
 */
async function spaceWithUnfinishedRead() {
  const album = fakeAlbum('Ten years', 200)
  const space = await h.createSpace([album])
  h.google.latency = 3 * SECOND
  const { manifest } = await manifestOf(space)
  h.google.latency = 0
  expect(manifest.photos).toHaveLength(60)
  return { album, space, shown: manifest }
}

describe('the first manifest of a large album', () => {
  it('comes in time with the photos read so far, and the rest arrives over the next requests', async () => {
    const album = fakeAlbum('Ten years', 600)
    const space = await h.createSpace([album])
    h.google.latency = 2 * SECOND
    const began = h.clock.now

    const first = await manifestOf(space)

    // Twelve seconds: the album page and four more pages. The app hangs up after twenty.
    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
    expect(first.manifest.albums).toEqual([{ id: album.id, title: 'Ten years', count: 100, loading: true }])
    expect(first.manifest.photos.map((photo) => photo.key)).toEqual(keysOf(album).slice(0, 100))

    const stored = [first.manifest]
    while (stored.at(-1)!.albums[0]!.loading) {
      expect(stored.length).toBeLessThan(10)
      // A request for the manifest is answered at once with what there is…
      const asked = h.clock.now
      const again = await manifestOf(space)
      expect(h.clock.now).toBe(asked)
      expect(again.manifest).toEqual(stored.at(-1))
      // …and has the read go on behind it, for no longer than a run may take.
      expect(h.backgroundTasks()).toBe(1)
      await h.settle()
      expect(h.clock.now - asked).toBeLessThanOrEqual(BACKGROUND_BUDGET_MS)
      stored.push(await storedManifest(space))
    }

    expect(stored.map((manifest) => manifest.photos.length)).toEqual([100, 500, 600])
    // Nothing that was shown is ever taken away again.
    for (const [i, manifest] of stored.entries()) {
      const keys = new Set(manifest.photos.map((photo) => photo.key))
      expect((stored[i - 1]?.photos ?? []).every((photo) => keys.has(photo.key))).toBe(true)
    }
    const whole = await readInOneGo(album)
    const last = await manifestOf(space)
    expect(last.manifest.photos).toEqual(whole.photos)
    expect(last.manifest.version).toBe(whole.version)
    expect(last.manifest.albums).toEqual([{ id: album.id, title: 'Ten years', count: 600 }])
    // The read is over: nothing is kept of it and nothing more is started.
    expect(await checkpointOf(space, album)).toBeNull()
    expect(h.backgroundTasks()).toBe(0)
    expect(h.google.requests.every((request) => request.signal !== null)).toBe(true)
  })

  it('holds the small album whole while the large one is still being read, and does not read it again for that', async () => {
    const large = fakeAlbum('Large', 200)
    const small = fakeAlbum('Small', 5)
    const space = await h.createSpace([large, small])
    h.google.latency = 3.1 * SECOND
    const forSmall = (from: number) =>
      h.google.requests.slice(from).filter((request) => request.url.href.includes(small.id)).length

    // The large album comes first and uses up the twelve seconds.
    const first = await manifestOf(space)
    expect(first.manifest.albums).toEqual([{ id: large.id, title: 'Large', count: 60, loading: true }])

    // From then on the album in the middle of a read goes last, so the small one gets its turn.
    // The large one is listed to its end in this run, but not all its details arrive.
    await manifestOf(space)
    await h.settle()
    expect((await storedManifest(space)).albums).toEqual([
      { id: large.id, title: 'Large', count: 200, loading: true },
      { id: small.id, title: 'Small', count: 5 },
    ])
    expect(await checkpointOf(space, large)).toMatchObject({ lastPageToken: 'fake-page-180', details: 120 })

    // The run after that has only the large album left to do.
    const requestsBefore = h.google.requests.length
    await manifestOf(space)
    await h.settle()
    const { manifest } = await manifestOf(space)
    expect(manifest.albums).toEqual([
      { id: large.id, title: 'Large', count: 200 },
      { id: small.id, title: 'Small', count: 5 },
    ])
    expect(manifest.photos).toHaveLength(205)
    expect(forSmall(requestsBefore)).toBe(0)
    expect(h.google.requests.slice(requestsBefore).flatMap((request) => request.detailIds)).toHaveLength(80)
  })

  it('is refused while Google does not answer at all, and built once it does', async () => {
    const album = fakeAlbum('Unreachable', 30)
    const space = await h.createSpace([album])
    h.google.hanging = true
    const began = h.clock.now
    const requestsBefore = h.google.requests.length

    const response = await space.theo('GET', '/v1/manifest')

    expect(response.status).toBe(502)
    expect(await response.json()).toMatchObject({ error: { code: 'google_unavailable', message: expect.stringMatching(/^out_of_time: /) } })
    // The one request the app waited for was cut off at twelve seconds. (The clock itself may
    // have moved on by now: the run goes on behind the answer.)
    const waitedFor = h.google.requests[requestsBefore]!.signal!
    expect([h.clock.dueOf(waitedFor)! - began, waitedFor.aborted]).toEqual([WAITED_BUDGET_MS, true])
    // Behind the answer the run tries on for the rest of its time, and no longer.
    expect(h.backgroundTasks()).toBe(1)
    await h.settle()
    expect(h.clock.now - began).toBe(BACKGROUND_BUDGET_MS)
    expect(await h.db.query('select 1 from manifests where space_id = $1', [space.id])).toEqual([])

    h.google.hanging = false
    expect((await manifestOf(space)).manifest.photos).toHaveLength(30)
  })

  it('holds the album page alone when Google is too slow for anything more to arrive while the app waits', async () => {
    const album = fakeAlbum('Six seconds an answer', 200)
    const space = await h.createSpace([album])
    h.google.latency = 6 * SECOND + 1
    const began = h.clock.now

    const first = await manifestOf(space)

    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
    expect(first.manifest.albums).toEqual([{ id: album.id, title: 'Six seconds an answer', count: 20, loading: true }])
    expect(first.manifest.photos.map((photo) => photo.key)).toEqual(keysOf(album).slice(0, 20))
    expect(await checkpointOf(space, album)).toMatchObject({ revision: 1, lastPageToken: null })

    // Google stays as slow as it is, and the rest still arrives.
    const last = await askUntilWhole(space)
    const whole = await readInOneGo(album)
    expect(last.photos).toEqual(whole.photos)
    expect(last.albums).toEqual([{ id: album.id, title: 'Six seconds an answer', count: 200 }])
    expect(await checkpointOf(space, album)).toBeNull()
  })

  it('goes on behind a refusal when not even the album page arrives while the app waits, so the next request is answered', async () => {
    const album = fakeAlbum('Twelve seconds an answer', 200)
    const space = await h.createSpace([album])
    h.google.latency = 12 * SECOND + 1
    const began = h.clock.now
    const requestsBefore = h.google.requests.length

    const first = await space.theo('GET', '/v1/manifest')

    expect(first.status).toBe(502)
    expect(await first.json()).toMatchObject({ error: { code: 'google_unavailable', message: expect.stringMatching(/^out_of_time: /) } })
    expect(h.clock.dueOf(h.google.requests[requestsBefore]!.signal!)! - began).toBe(WAITED_BUDGET_MS)
    // The run has 45 seconds from when the request came in, not from the refusal.
    expect(h.backgroundTasks()).toBe(1)
    await h.settle()
    expect(h.clock.now - began).toBe(BACKGROUND_BUDGET_MS)

    // The album page and one more page arrived in that time.
    const asked = h.clock.now
    const second = await manifestOf(space)
    expect(h.clock.now).toBe(asked)
    expect(second.manifest.albums).toEqual([{ id: album.id, title: 'Twelve seconds an answer', count: 40, loading: true }])

    const last = await askUntilWhole(space)
    expect(last.photos).toEqual((await readInOneGo(album)).photos)
    expect(await checkpointOf(space, album)).toBeNull()
  })
})

describe('an album that was read whole before', () => {
  it('keeps being served as it was while a newer read of it is unfinished', async () => {
    const album = fakeAlbum('Grown since', 300)
    const space = await h.createSpace([album])
    const before = await manifestOf(space)
    const [gone] = album.photos.splice(5, 1)
    album.photos.push(fakePhoto(), fakePhoto())
    h.clock.now += 16 * MINUTE
    h.google.latency = 4 * SECOND

    // The background refresh lists 220 of the 301 photos in its 45 seconds.
    expect((await manifestOf(space)).etag).toBe(before.etag)
    const asked = h.clock.now
    await h.settle()
    expect(h.clock.now - asked).toBe(BACKGROUND_BUDGET_MS)
    expect((await checkpointOf(space, album))?.itemIds).toHaveLength(220)
    expect(await storedKeys(space, album)).toHaveLength(300)

    h.google.latency = 0
    const during = await manifestOf(space)
    expect(during.etag).toBe(before.etag)
    expect(during.manifest).toEqual(before.manifest)
    expect(during.manifest.photos.map((photo) => photo.key)).toContain(gone!.key)

    // That request had the read go on, and this time it reaches the end.
    await h.settle()
    const after = await manifestOf(space)
    expect(after.etag).not.toBe(before.etag)
    expect(after.manifest.photos.map((photo) => photo.key)).toEqual(keysOf(album))
    expect(after.manifest.albums).toEqual([{ id: album.id, title: 'Grown since', count: 301 }])
    expect(await checkpointOf(space, album)).toBeNull()
  })

  it('is served byte for byte as it was while a read that has already seen it change is unfinished', async () => {
    const album = fakeAlbum('Changed at the front', 300)
    const space = await h.createSpace([album])
    const before = await manifestOf(space)
    const rowsBefore = await storedRows(space, album)
    const bodyBefore = await storedBody(space)
    // A new photo, one that left and one whose link changed, all in the pages the next run gets to.
    const added = fakePhoto()
    album.photos.unshift(added)
    const [gone] = album.photos.splice(10, 1)
    album.photos[30] = { ...album.photos[30]!, url: 'https://lh3.googleusercontent.com/pw/FAKE-moved' }
    h.clock.now += 16 * MINUTE
    h.google.latency = 4 * SECOND

    expect((await manifestOf(space)).etag).toBe(before.etag)
    await h.settle()

    const kept = await checkpointOf(space, album)
    expect(kept!.itemIds).toHaveLength(220)
    expect(kept!.itemIds).toContain(added.id)
    expect(kept!.itemIds).not.toContain(gone!.id)
    // Not one stored row and not one served byte has changed for that.
    expect(await storedRows(space, album)).toEqual(rowsBefore)
    expect(await storedBody(space)).toBe(bodyBefore)
    h.google.latency = 0
    const during = await manifestOf(space)
    expect(during.etag).toBe(before.etag)
    expect(during.manifest).toEqual(before.manifest)

    await h.settle()
    const after = await manifestOf(space)
    expect(after.manifest.photos).toEqual((await readInOneGo(album)).photos)
    expect(after.manifest.photos.map((photo) => photo.key)).toContain(added.key)
    expect(after.manifest.photos.map((photo) => photo.key)).not.toContain(gone!.key)
  })

  it('tells a forced refresh which album it could not finish, and finishes it on the next one', async () => {
    const album = fakeAlbum('Forced', 200)
    const space = await h.createSpace([album])
    const before = await manifestOf(space)
    album.photos.push(fakePhoto())
    h.google.latency = 3 * SECOND
    const began = h.clock.now

    const first = await refresh(space)

    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
    expect(first).toMatchObject({ version: before.manifest.version, failed: [], unfinished: [{ id: album.id, title: 'Forced' }] })
    h.google.latency = 0
    expect((await manifestOf(space)).etag).toBe(before.etag)

    await h.settle()
    const second = await refresh(space)
    expect(second).toMatchObject({ failed: [], unfinished: [] })
    expect((await manifestOf(space)).manifest.photos).toHaveLength(201)
  })
})

describe('a read that Google fails in the middle of the album', () => {
  it('keeps the pages it had read, and the next refresh goes on from there to the same album', async () => {
    const album = fakeAlbum('Fails at the sixth page', 200)
    const space = await h.createSpace([album])
    const sixthPage = (request: SeenRequest) => request.pageTokens.includes('fake-page-100')
    const down = () => new Response('unavailable', { status: 503 })
    h.google.interceptNext(sixthPage, down)
    h.google.interceptNext(sixthPage, down)

    const failed = await space.theo('GET', '/v1/manifest')

    expect(failed.status).toBe(502)
    expect(await checkpointOf(space, album)).toMatchObject({
      revision: 1,
      lastPageToken: 'fake-page-80',
      itemIds: album.photos.slice(0, 100).map((photo) => photo.id),
    })
    // A read that failed shows nothing of an album that was never read whole.
    expect(await storedKeys(space, album)).toEqual([])

    const requestsBefore = h.google.requests.length
    const { manifest } = await manifestOf(space)

    // The last kept page once more, then only the pages that were missing.
    expect(tokensAsked(requestsBefore)).toEqual(['fake-page-80', 'fake-page-100', 'fake-page-120', 'fake-page-140', 'fake-page-160', 'fake-page-180'])
    const whole = await readInOneGo(album)
    expect(manifest.photos).toEqual(whole.photos)
    expect(manifest.version).toBe(whole.version)
    expect(await checkpointOf(space, album)).toBeNull()
  })
})

describe('what is kept of an unfinished read', () => {
  it.each([
    ['is gone on from when it is two days old', 2 * DAY, 'fake-page-40'],
    ['is thrown away when it is more than three days old, and the album read from its first page', 3 * DAY + 1, 'fake-page-20'],
  ])('%s', async (_, age, firstToken) => {
    const { album, space, shown } = await spaceWithUnfinishedRead()
    const kept = await checkpointOf(space, album)
    expect(kept).toMatchObject({ lastPageToken: 'fake-page-40' })
    h.clock.now += age
    h.google.latency = 3 * SECOND
    const requestsBefore = h.google.requests.length

    // Too slow to finish in one run, so what is kept afterwards shows where the read began.
    await refresh(space)

    expect(tokensAsked(requestsBefore)[0]).toBe(firstToken)
    const now = await checkpointOf(space, album)
    expect(now!.startedAt === kept!.startedAt).toBe(firstToken === 'fake-page-40')
    // Whichever it was, the photos that were shown stay.
    h.google.latency = 0
    const keys = (await manifestOf(space)).manifest.photos.map((photo) => photo.key)
    expect(shown.photos.every((photo) => keys.includes(photo.key))).toBe(true)

    await h.settle()
    await refresh(space)
    expect((await manifestOf(space)).manifest.photos.map((photo) => photo.key)).toEqual(keysOf(album))
  })

  it('is replaced when Google refuses its page token, without a photo leaving the feed', async () => {
    const { album, space, shown } = await spaceWithUnfinishedRead()
    const kept = await checkpointOf(space, album)
    h.clock.now += MINUTE
    h.google.latency = 4 * SECOND
    h.google.interceptNext(asksForPage, () =>
      new Response(batchResponseText([{ rpcId: 'snAcKc', payload: null, label: 'generic' }])),
    )

    // Twelve seconds: the album page, the refusal, and no time for a page of the new list.
    const refreshed = await refresh(space)

    expect(refreshed).toMatchObject({ failed: [], unfinished: [{ id: album.id }] })
    const replaced = await checkpointOf(space, album)
    expect(replaced).toMatchObject({ revision: 1, lastPageToken: null })
    expect(replaced!.startedAt).toBeGreaterThan(kept!.startedAt)
    expect(replaced!.itemIds).toEqual(album.photos.slice(0, 20).map((photo) => photo.id))
    // The new list is shorter than what the feed already shows. The feed keeps what it shows.
    h.google.latency = 0
    expect((await manifestOf(space)).manifest.photos).toEqual(shown.photos)

    await h.settle()
    expect(await refresh(space)).toMatchObject({ failed: [], unfinished: [] })
    const { manifest } = await manifestOf(space)
    expect(manifest.photos).toEqual((await readInOneGo(album)).photos)
  })

  it('stays as it is when Google answers that it is asked too often, however often', async () => {
    const { album, space, shown } = await spaceWithUnfinishedRead()
    const kept = await checkpointOf(space, album)
    expect(kept).toMatchObject({ revision: 1, lastPageToken: 'fake-page-40' })
    expect(kept!.itemIds).toHaveLength(60)
    const tooOften = () => new Response('slow down', { status: 429 })
    h.google.interceptNext(asksForPage, tooOften)
    h.google.interceptNext(asksForPage, tooOften)

    for (const _ of ['once', 'twice']) {
      h.clock.now += MINUTE
      const response = await space.theo('POST', '/v1/manifest/refresh')

      expect(response.status).toBe(502)
      expect(await response.json()).toMatchObject({ error: { message: 'http_error: Google answered 429' } })
      // Being asked too often says nothing about the token: the 60 photos read stay kept.
      expect(await checkpointOf(space, album)).toEqual(kept)
      expect((await storedManifest(space)).photos).toEqual(shown.photos)
    }

    // Once Google answers again, the read goes on from the third page, not from the first.
    const requestsBefore = h.google.requests.length
    expect(await refresh(space)).toMatchObject({ failed: [], unfinished: [] })
    expect(tokensAsked(requestsBefore).slice(0, 2)).toEqual(['fake-page-40', 'fake-page-60'])
    expect((await manifestOf(space)).manifest.photos).toEqual((await readInOneGo(album)).photos)
  })

  it('goes with the album when the album is taken out of the space', async () => {
    const { album, space } = await spaceWithUnfinishedRead()

    expect((await space.theo('DELETE', `/v1/albums/${album.id}`)).status).toBe(200)

    expect(await checkpointOf(space, album)).toBeNull()
    expect((await manifestOf(space)).manifest).toMatchObject({ albums: [], photos: [] })
    // Nothing is left to go on with.
    await h.settle()
    await manifestOf(space)
    expect(h.backgroundTasks()).toBe(0)
  })
})

describe('an album that changes between two runs of one read', () => {
  it.each([
    ['a photo is added to the part not read yet', (album: FakeAlbum) => void album.photos.push(fakePhoto())],
    ['a photo is added to the part already read', (album: FakeAlbum) => void album.photos.unshift(fakePhoto())],
    ['a photo leaves the part not read yet', (album: FakeAlbum) => void album.photos.splice(150, 1)],
    ['a photo leaves the part already read', (album: FakeAlbum) => void album.photos.splice(10, 1)],
  ])('ends with exactly the album as it is when %s', async (_, change) => {
    // Read whole once, so that the details of every photo are held and nothing but the list can tell.
    const album = fakeAlbum('Changing', 200)
    const space = await h.createSpace([album])
    const before = await manifestOf(space)
    h.google.latency = 3 * SECOND
    expect(await refresh(space)).toMatchObject({ unfinished: [{ id: album.id }] })
    expect((await checkpointOf(space, album))?.itemIds).toHaveLength(60)
    h.google.latency = 0

    change(album)
    const refreshed = await refresh(space)

    expect(refreshed).toMatchObject({ failed: [], unfinished: [] })
    const { manifest } = await manifestOf(space)
    const keys = manifest.photos.map((photo) => photo.key)
    expect(sorted(keys)).toEqual(sorted(keysOf(album)))
    expect(new Set(keys).size).toBe(keys.length)
    expect(manifest.albums).toEqual([{ id: album.id, title: 'Changing', count: album.photos.length }])
    // Every photo that is in the album before and after was in the feed all along.
    const stayed = before.manifest.photos.filter((photo) => keysOf(album).includes(photo.key))
    expect(stayed.every((photo) => keys.includes(photo.key))).toBe(true)
  })
})

describe('two refreshes of one space at once', () => {
  it('add to what is kept only once when both go on from it', async () => {
    const { album, space } = await spaceWithUnfinishedRead()
    const held = h.google.holdNext((request) => request.pageTokens.includes('fake-page-80'))
    // The first goes on from the 60 kept photos, reads one more page, and waits for Google.
    const slower = space.theo('POST', '/v1/manifest/refresh')
    await held.arrived

    // The second goes on from the same 60, reads the same page, runs out of time and saves it.
    h.google.latency = 3 * SECOND
    const other = await space.iris('POST', '/v1/manifest/refresh')
    expect(other.status).toBe(200)
    expect(await checkpointOf(space, album)).toMatchObject({ revision: 2, lastPageToken: 'fake-page-60' })

    // The first is out of time by now as well. The page it read is the one that was saved already.
    held.release()
    expect((await slower).status).toBe(200)

    const kept = await checkpointOf(space, album)
    expect(kept).toMatchObject({ revision: 2, lastPageToken: 'fake-page-60' })
    expect(kept!.itemIds).toEqual(album.photos.slice(0, 80).map((photo) => photo.id))

    h.google.latency = 0
    expect(await refresh(space)).toMatchObject({ failed: [], unfinished: [] })
    expect((await manifestOf(space)).manifest.photos).toEqual((await readInOneGo(album)).photos)
  })

  it('both reach the end from the same kept part and leave one whole album', async () => {
    const { album, space } = await spaceWithUnfinishedRead()

    const responses = await Promise.all([
      space.theo('POST', '/v1/manifest/refresh'),
      space.iris('POST', '/v1/manifest/refresh'),
    ])

    expect(responses.map((response) => response.status)).toEqual([200, 200])
    expect(await checkpointOf(space, album)).toBeNull()
    expect(await storedKeys(space, album)).toEqual(keysOf(album))
    const { manifest } = await manifestOf(space)
    expect(manifest.photos).toEqual((await readInOneGo(album)).photos)
    expect(manifest.albums).toEqual([{ id: album.id, title: 'Ten years', count: 200 }])
  })

  it('keep the checkpoint of the one that saved first when both begin the album anew', async () => {
    const album = fakeAlbum('Begun twice', 200)
    const space = await h.createSpace([album])
    await manifestOf(space)
    const held = h.google.holdNext((request) => request.pageTokens.includes('fake-page-40'))
    // The first reads the album page and one more page, and waits for Google.
    const slower = space.theo('POST', '/v1/manifest/refresh')
    await held.arrived

    // The second begins the album too, gets a page further in its twelve seconds, and saves.
    h.google.latency = 3 * SECOND
    expect((await space.iris('POST', '/v1/manifest/refresh')).status).toBe(200)
    held.release()
    expect((await slower).status).toBe(200)

    const kept = await checkpointOf(space, album)
    expect(kept).toMatchObject({ revision: 1, lastPageToken: 'fake-page-40' })
    expect(kept!.itemIds).toEqual(album.photos.slice(0, 60).map((photo) => photo.id))

    h.google.latency = 0
    expect(await refresh(space)).toMatchObject({ failed: [], unfinished: [] })
    expect((await manifestOf(space)).manifest.photos).toEqual((await readInOneGo(album)).photos)
  })
})

describe('a Google that stops answering', () => {
  it('cannot hold a background refresh: each request is given up after twenty seconds', async () => {
    const first = fakeAlbum('Hangs', 3)
    const second = fakeAlbum('Hangs too', 3)
    const space = await h.createSpace([first, second])
    const before = await manifestOf(space)
    h.clock.now += 16 * MINUTE
    h.google.hanging = true

    await manifestOf(space)
    const asked = h.clock.now
    await h.settle()

    // Two tries of twenty seconds for the first album, and the five that are left for the second.
    expect(h.clock.now - asked).toBe(BACKGROUND_BUDGET_MS)
    expect(h.google.requests.slice(-3).map((request) => request.signal!.aborted)).toEqual([true, true, true])
    const errors = await h.db.query('select last_error from albums where space_id = $1 order by created_at', [space.id])
    expect(errors).toEqual([{ last_error: 'network_error: request failed (TimeoutError)' }, { last_error: null }])
    expect((await manifestOf(space)).etag).toBe(before.etag)
  })

  it('cannot hold a request the app waits for either, and what is stored stays', async () => {
    const album = fakeAlbum('Hangs', 3)
    const space = await h.createSpace([album])
    const before = await manifestOf(space)
    h.google.hanging = true
    const began = h.clock.now

    const response = await space.theo('POST', '/v1/manifest/refresh')

    expect(response.status).toBe(502)
    expect(await response.json()).toMatchObject({ error: { code: 'google_unavailable' } })
    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
    expect((await manifestOf(space)).etag).toBe(before.etag)
  })
})

describe('checking an album link', () => {
  it('gives Google no longer than the app waits, when a space is created', async () => {
    const url = h.google.add(fakeAlbum('Never opens', 3))
    h.google.hanging = true
    const began = h.clock.now

    const response = await h.admin('/admin/spaces', { name: 'Waiting', members: [{ name: 'Theo' }], albumUrls: [url] })

    expect(response.status).toBe(502)
    expect(await response.json()).toMatchObject({ error: { code: 'google_unavailable' } })
    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
  })

  it('gives Google no longer than the app waits, when an album is added', async () => {
    const space = await h.createSpace([])
    const url = h.google.add(fakeAlbum('Never opens', 3))
    h.google.hanging = true
    const began = h.clock.now

    const response = await space.theo('POST', '/v1/albums', { body: { url } })

    expect(response.status).toBe(502)
    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
    expect(await h.db.query('select 1 from albums where space_id = $1', [space.id])).toEqual([])
  })
})

describe('adding a large album', () => {
  it('answers in time with the part that was read, and keeps the album', async () => {
    const small = fakeAlbum('Small', 5)
    const large = fakeAlbum('Large', 200)
    const space = await h.createSpace([small])
    await manifestOf(space)
    const url = h.google.add(large)
    h.google.latency = 2 * SECOND
    const began = h.clock.now

    const response = await space.theo('POST', '/v1/albums', { body: { url } })

    expect(response.status).toBe(200)
    expect(h.clock.now - began).toBe(WAITED_BUDGET_MS)
    const added = (await response.json()) as { album: { id: string; count: number }; version: string }
    expect(added.album).toEqual({ id: large.id, title: 'Large', count: 200 })
    const { manifest } = await manifestOf(space)
    expect(manifest.version).toBe(added.version)
    expect(manifest.albums).toEqual([
      { id: small.id, title: 'Small', count: 5 },
      { id: large.id, title: 'Large', count: 60, loading: true },
    ])
  })

  it('does not keep an album of which Google handed over nothing in time', async () => {
    const large = fakeAlbum('Too slow', 200)
    const space = await h.createSpace([])
    const url = h.google.add(large)
    // Checking the link takes seven of the twelve seconds, and the album page does not come in the other five.
    h.google.latency = 7 * SECOND

    const response = await space.theo('POST', '/v1/albums', { body: { url } })

    expect(response.status).toBe(502)
    expect(await h.db.query('select 1 from albums where space_id = $1', [space.id])).toEqual([])

    h.google.latency = 0
    expect((await space.theo('POST', '/v1/albums', { body: { url } })).status).toBe(200)
    expect((await manifestOf(space)).manifest.photos).toHaveLength(200)
  })
})
