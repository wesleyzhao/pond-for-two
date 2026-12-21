import { beforeEach, describe, expect, it } from 'vitest'
import { type AlbumSnapshot, type ScrapeDeps, fetchAlbum, fetchSharePage } from '../src/google/client.js'
import { GoogleScrapeError, type ScrapeFailure } from '../src/google/errors.js'
import { FakeClock } from './support/fake-clock.js'
import {
  FakeGoogle,
  type SeenRequest,
  batchResponseText,
  fakeAlbum,
  fakePhoto,
  rawDetails,
  rawItem,
  sharePageHtml,
  shareUrl,
  shortLinkPageHtml,
} from './support/fake-google.js'

let google: FakeGoogle

beforeEach(() => {
  google = new FakeGoogle()
})

const isBatch = (request: SeenRequest) => request.method === 'POST'
const isSharePage = (request: SeenRequest) => request.url.pathname.startsWith('/share/')
const hosts = () => google.requests.map((request) => request.url.hostname)

async function failure(run: Promise<unknown>): Promise<ScrapeFailure> {
  const error = await run.then(
    () => new Error('expected the scrape to fail'),
    (thrown: unknown) => thrown,
  )
  if (error instanceof Error && 'kind' in error) return error.kind as ScrapeFailure
  throw error
}

describe('fetchAlbum', () => {
  it('follows the paging tokens to the end and keeps album order', async () => {
    const album = fakeAlbum('Paged', 8)
    google.pageSize = 3

    const snapshot = await fetchAlbum(google.add(album), google)

    expect(snapshot.album).toEqual({ id: album.id, title: 'Paged', authKey: album.key, itemCount: 8 })
    expect(snapshot.items.map((item) => item.id)).toEqual(album.photos.map((photo) => photo.id))
    expect(google.requests.flatMap((request) => request.pageTokens)).toEqual(['fake-page-3', 'fake-page-6'])
  })

  it('asks for details 40 items at a time and returns them by item id', async () => {
    const album = fakeAlbum('Batched', 95)

    const snapshot = await fetchAlbum(google.add(album), google)

    const batches = google.requests.filter((request) => request.detailIds.length > 0)
    expect(batches.map((request) => request.detailIds.length).sort()).toEqual([15, 40, 40])
    expect(snapshot.details.size).toBe(95)
    const located = album.photos[0]!
    expect(snapshot.details.get(located.id)).toEqual({
      itemId: located.id,
      filename: located.filename,
      location: { lat: located.location!.lat, lng: located.location!.lng },
      place: located.location!.place,
    })
    expect(snapshot.details.get(album.photos[2]!.id)).toMatchObject({ location: null, place: null })
  })

  it('runs at most six detail requests at once', async () => {
    const album = fakeAlbum('Wide', 330)
    const url = google.add(album)
    let inFlight = 0
    let peak = 0
    const slowFetch: typeof google.fetch = async (...args) => {
      peak = Math.max(peak, ++inFlight)
      await new Promise((resolve) => setTimeout(resolve, 5))
      inFlight--
      return google.fetch(...args)
    }

    await fetchAlbum(url, { fetch: slowFetch })

    expect(google.requests.filter((request) => request.detailIds.length > 0)).toHaveLength(9)
    expect(peak).toBe(6)
  })

  it('skips the details of items the caller already has', async () => {
    const album = fakeAlbum('Cached', 5)
    const cached = new Set(album.photos.slice(0, 3).map((photo) => photo.id))

    const snapshot = await fetchAlbum(google.add(album), google, { cachedItemIds: cached })

    expect(snapshot.items).toHaveLength(5)
    expect(google.requests.flatMap((request) => request.detailIds)).toEqual(album.photos.slice(3).map((photo) => photo.id))
    expect([...snapshot.details.keys()]).toEqual(album.photos.slice(3).map((photo) => photo.id))
  })

  it('makes no details request when everything is cached', async () => {
    const album = fakeAlbum('All cached', 4)

    await fetchAlbum(google.add(album), google, { cachedItemIds: new Set(album.photos.map((photo) => photo.id)) })

    expect(google.requests.filter(isBatch)).toHaveLength(0)
  })

  it.each([
    ['a 503', () => new Response('unavailable', { status: 503 })],
    ['a dropped connection', () => Promise.reject(new TypeError('fetch failed'))],
  ])('retries once after %s', async (_, respond) => {
    const album = fakeAlbum('Flaky', 3)
    google.interceptNext(isBatch, respond)

    const snapshot = await fetchAlbum(google.add(album), google)

    expect(snapshot.details.size).toBe(3)
    expect(google.requests.filter(isBatch)).toHaveLength(2)
  })

  it('gives up after the second failure', async () => {
    const album = fakeAlbum('Down', 3)
    google.interceptNext(isBatch, () => new Response('unavailable', { status: 503 }))
    google.interceptNext(isBatch, () => new Response('unavailable', { status: 503 }))

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('server_error')
    expect(google.requests.filter(isBatch)).toHaveLength(2)
  })

  it('does not retry a request Google refused', async () => {
    const album = fakeAlbum('Refused', 3)
    google.interceptNext(isBatch, () => new Response('slow down', { status: 429 }))

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('http_error')
    expect(google.requests.filter(isBatch)).toHaveLength(1)
  })

  it('still fails when one details call is refused, after handing over the details that did arrive', async () => {
    const album = fakeAlbum('Refused in part', 130)
    google.interceptNext((request) => request.detailIds.length > 0, () => new Response('slow down', { status: 429 }))
    const handed: number[] = []

    const scrape = fetchAlbum(google.add(album), google, {
      onIncomplete: async (partial) => {
        // Every call that was in flight has ended by now: nothing arrives after this.
        await new Promise((resolve) => setTimeout(resolve, 5))
        handed.push(partial.details.size, partial.items.length)
      },
    })

    expect(await failure(scrape)).toBe('http_error')
    expect(handed).toEqual([90, 130])
  })

  it('hands nothing over when no details arrived at all', async () => {
    const album = fakeAlbum('Refused', 3)
    google.interceptNext(isBatch, () => new Response('slow down', { status: 429 }))
    let handed = false

    const scrape = fetchAlbum(google.add(album), google, { onIncomplete: () => void (handed = true) })

    expect(await failure(scrape)).toBe('http_error')
    expect(handed).toBe(false)
  })

  it('fails the whole scrape when one item on a later page is malformed', async () => {
    const album = fakeAlbum('Broken page', 6)
    google.pageSize = 3
    google.interceptNext(isBatch, () => {
      const items = album.photos.slice(3).map(rawItem) as any[][]
      items[1]![1][1] = null
      return new Response(batchResponseText([{ rpcId: 'snAcKc', payload: [null, items, ''], label: 'generic' }]))
    })

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('malformed_response')
  })

  it('fails when Google does not answer for every item', async () => {
    const album = fakeAlbum('Partial details', 3)
    google.interceptNext(isBatch, ({ detailIds }) => {
      const results = detailIds.map((id, i) => ({
        rpcId: 'fDcn4b',
        payload: i === 1 ? null : rawDetails(album.photos.find((photo) => photo.id === id)!),
        label: String(i + 1),
      }))
      return new Response(batchResponseText(results))
    })

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('malformed_response')
  })

  it('fails when paging ends before every item of the album was listed', async () => {
    const album = fakeAlbum('Cut short', 6)
    google.pageSize = 3
    const lastPageWithoutItems = () =>
      new Response(batchResponseText([{ rpcId: 'snAcKc', payload: [null, null, ''], label: 'generic' }]))
    google.interceptNext(isBatch, lastPageWithoutItems)

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('malformed_response')
    expect(google.requests.flatMap((request) => request.detailIds)).toEqual([])
  })

  it('fails when the page lists no items for an album that has some', async () => {
    const album = fakeAlbum('Looks empty', 4)
    google.interceptNext(isSharePage, () => new Response(sharePageHtml(album, [], '', '-1')))

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('malformed_response')
  })

  it('accepts an album that really is empty', async () => {
    const snapshot = await fetchAlbum(google.add(fakeAlbum('Empty', 0)), google)

    expect(snapshot.items).toEqual([])
    expect(snapshot.album.itemCount).toBe(0)
  })

  it('stops when paging goes in a circle', async () => {
    const album = fakeAlbum('Loop', 6)
    google.pageSize = 3
    const again = () =>
      new Response(batchResponseText([{ rpcId: 'snAcKc', payload: [null, [], 'fake-page-3'], label: 'generic' }]))
    google.interceptNext(isBatch, again)

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('malformed_response')
    expect(google.requests.filter(isBatch)).toHaveLength(1)
  })
})

describe('share links', () => {
  const MAC_CHROME =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
  const isShortLink = (request: SeenRequest) => request.url.hostname === 'photos.app.goo.gl'
  const scriptPage = (request: SeenRequest) => new Response(shortLinkPageHtml(request.url.origin + request.url.pathname))
  const asked = () => google.requests.map((request) => request.url.href)

  /** The kind of a failure together with what it tells a developer. */
  async function refusal(run: Promise<unknown>): Promise<{ kind: ScrapeFailure; message: string }> {
    const error = await run.then(
      () => new Error('expected the link to be refused'),
      (thrown: unknown) => thrown,
    )
    if (error instanceof GoogleScrapeError) return { kind: error.kind, message: error.message }
    throw error
  }

  it('resolves a short link once and reports the canonical URL', async () => {
    const album = fakeAlbum('Short', 2)
    const short = google.shorten(google.add(album))

    const { shareUrl: canonical, page } = await fetchSharePage(short, google)

    expect(canonical).toBe(shareUrl(album))
    expect(page.album.id).toBe(album.id)
    expect(hosts()).toEqual(['photos.app.goo.gl', 'photos.google.com'])
  })

  // What the fake is held to is what the real Google answered on 2026-12-20. Asking as a browser
  // on a Mac, which the scraper did until then, got no redirect for any short link.
  it('is asked for a short link in a way Google redirects: a browser on a Mac gets a page without the album', async () => {
    const album = fakeAlbum('Short', 2)
    const short = google.shorten(google.add(album))
    const unknown = 'https://photos.app.goo.gl/fakeUnknown'
    const ask = async (url: string, userAgent: string) => {
      const response = await google.fetch(url, { redirect: 'manual', headers: { 'User-Agent': userAgent } })
      return { status: response.status, location: response.headers.get('location'), body: await response.text() }
    }

    for (const url of [short, unknown]) {
      const page = await ask(url, MAC_CHROME)
      expect([page.status, page.location]).toEqual([200, null])
      expect(page.body).toContain('DurableDeepLinkUi')
      expect(page.body).not.toContain(album.id)
      expect(page.body).not.toContain('photos.google.com')
    }
    for (const userAgent of ['Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/126.0.0.0', 'node', '']) {
      expect(await ask(short, userAgent)).toMatchObject({ status: 302, location: shareUrl(album) })
      expect((await ask(unknown, userAgent)).status).toBe(404)
    }
    // Where the page sends a desktop browser next, which redirects a Mac too.
    expect(await ask(`${short}?_imcp=1`, MAC_CHROME)).toMatchObject({ status: 302, location: shareUrl(album) })
    expect((await ask(`${unknown}?_imcp=1`, MAC_CHROME)).status).toBe(404)

    google.requests.length = 0
    await fetchSharePage(short, google)
    expect(google.requests[0]!.userAgent).not.toContain('Macintosh')
  })

  it('asks another way when Google answers a short link with its script page instead of a redirect', async () => {
    const album = fakeAlbum('Short', 2)
    const short = google.shorten(google.add(album))

    google.interceptNext(isShortLink, scriptPage)
    expect((await fetchSharePage(short, google)).shareUrl).toBe(shareUrl(album))
    expect(asked()).toEqual([short, `${short}?_imcp=1`, shareUrl(album)])

    // And a third way, as no browser at all, when that address brings the page as well.
    google.requests.length = 0
    google.interceptNext(isShortLink, scriptPage)
    google.interceptNext(isShortLink, scriptPage)
    expect((await fetchSharePage(short, google)).shareUrl).toBe(shareUrl(album))
    expect(asked()).toEqual([short, `${short}?_imcp=1`, short, shareUrl(album)])
    expect(new Set(google.requests.slice(0, 3).map((request) => `${request.userAgent} ${request.url.search}`)).size).toBe(3)
  })

  it.each([
    ['its script page', scriptPage],
    ['a refusal', () => new Response('forbidden', { status: 403 })],
    ['"asked too often"', () => new Response('slow down', { status: 429 })],
  ])('blames Google, not the link, when every way of asking for a short link brings %s', async (_, respond) => {
    const short = google.shorten(google.add(fakeAlbum('Short', 2)))
    for (let way = 0; way < 3; way++) google.interceptNext(isShortLink, respond)

    const { kind, message } = await refusal(fetchSharePage(short, google))

    expect(kind).toBe('short_link_not_followed')
    expect(message).toMatch(/^Google answered the short link with (200|403|429) and no redirect, in each of the 3 ways/)
    expect(hosts()).toEqual(['photos.app.goo.gl', 'photos.app.goo.gl', 'photos.app.goo.gl'])
  })

  it('calls a short link Google does not know a bad link, after asking once', async () => {
    const { kind, message } = await refusal(fetchSharePage('https://photos.app.goo.gl/fakeUnknown', google))

    expect([kind, message]).toEqual(['album_not_found', 'Google does not know this short link'])
    expect(google.requests).toHaveLength(1)
  })

  // Every shape below was seen in what people paste. `short` and `long` stand for the two links
  // Google Photos hands out for the same album.
  it.each<[string, (short: string, long: string) => string]>([
    ['the short link the Photos app gives', (short) => short],
    ['the long link from a browser', (_, long) => long],
    ['a long link with parameters before the key', (_, long) => long.replace('?key=', '?pli=1&authuser=0&key=')],
    ['a long link with parameters after the key', (_, long) => `${long}&pli=1&hl=en`],
    ['a long link of a second signed-in account', (_, long) => long.replace('/share/', '/u/1/share/')],
    ['a long link with a photo of the album open', (_, long) => long.replace('?key=', '/photo/AF1QipFAKEOPENPHOTO?key=')],
    ['a long link with a slash before the query', (_, long) => long.replace('?key=', '/?key=')],
    ['spaces and line breaks around the link', (short) => `  \n${short}\r\n\t`],
    ['a short link in the sentence a share sheet writes', (short) => `Shared album: ${short}`],
    ['a long link in a sentence', (_, long) => `New shared album from Iris · ${long}`],
    ['a link followed by text', (short) => `${short} have a look at these!\nSent from my iPhone`],
    ['a link at the end of a sentence', (short) => `The album is at ${short}.`],
    ['a link in brackets', (_, long) => `Our trip (${long})`],
    ['a link in angle brackets', (short) => `<${short}>`],
    ['http instead of https on the short link', (short) => short.replace('https://', 'http://')],
    ['http instead of https on the long link', (_, long) => long.replace('https://', 'http://')],
    ['capital letters in the scheme and the host', (_, long) => long.replace('https://photos.google.com', 'HTTPS://Photos.Google.com')],
    ['a link to another site before the album link', (short) => `see https://example.com/trip and ${short}`],
  ])('opens %s', async (_, pasted) => {
    const album = fakeAlbum('Pasted', 2)
    const long = google.add(album)
    const short = google.shorten(long)

    const { shareUrl: canonical, page } = await fetchSharePage(pasted(short, long), google)

    expect(canonical).toBe(shareUrl(album))
    expect(page.album.id).toBe(album.id)
    expect(asked().filter((url) => url !== short && url !== shareUrl(album))).toEqual([])
  })

  it.each([
    ['another host', 'https://photos.example.com/share/AF1QipFAKE?key=k', /^a link to photos\.example\.com, not to Google Photos/],
    ['a look-alike host', 'https://photos.google.com.example.com/share/AF1QipFAKE?key=k', /^a link to photos\.google\.com\.example\.com,/],
    ['another Google host', 'https://drive.google.com/share/AF1QipFAKE?key=k', /^a link to drive\.google\.com,/],
    ['an album address without a key', 'https://photos.google.com/share/AF1QipFAKE', /^the album address has no key/],
    ['an album address with an empty key', 'https://photos.google.com/share/AF1QipFAKE?key=', /^the album address has no key/],
    ['an album address from the owner\'s own library', 'https://photos.google.com/album/AF1QipFAKE?key=k', /^a Google Photos address, but not the link of a shared album \(\/album\/AF1QipFAKE\)/],
    ['a single photo', 'https://photos.google.com/photo/AF1QipFAKEPHOTO', /but not the link of a shared album \(\/photo\/AF1QipFAKEPHOTO\)/],
    ['the Google Photos home page', 'https://photos.google.com/', /but not the link of a shared album \(\/\)/],
    ['the short link host alone', 'https://photos.app.goo.gl/', /^a photos\.app\.goo\.gl address without the id of a link/],
    ['a short link with more than an id', 'https://photos.app.goo.gl/fake1/more', /^a photos\.app\.goo\.gl address without the id of a link/],
    ['a link that is not http', 'ftp://photos.google.com/share/AF1QipFAKE?key=k', /^no link in the text/],
    ['a link without its scheme', 'photos.app.goo.gl/fake1', /^no link in the text/],
    ['text with no link', 'my album', /^no link in the text/],
    ['nothing', '   ', /^no link in the text/],
  ])('refuses %s without contacting anyone, and says what an album link is', async (_, pasted, expected) => {
    const { kind, message } = await refusal(fetchSharePage(pasted, google))

    expect(kind).toBe('invalid_share_url')
    expect(message).toMatch(expected)
    expect(message).toContain('https://photos.app.goo.gl/<id> or https://photos.google.com/share/<album>?key=<key>')
    expect(google.requests).toHaveLength(0)
  })

  // Server-side request forgery: nothing that is pasted may choose the host the server asks. It
  // cannot, because no pasted address is ever fetched. The link is taken apart, and the address
  // that is fetched is written from one of two fixed host names plus the ids found in it.
  it.each([
    ['a look-alike host', 'https://photos.google.com.evil.example/share/AF1QipFAKE?key=k'],
    ['the Google host as a user name', 'https://photos.google.com@evil.example/share/AF1QipFAKE?key=k'],
    ['the Google host as a user name behind a backslash', 'https://evil.example\\@photos.google.com/share/AF1QipFAKE?key=k'],
    ['a short link as the path of another host', 'https://evil.example/https://photos.app.goo.gl/fake1'],
    ['a short link as a parameter of another host', 'https://evil.example/?next=https://photos.app.goo.gl/fake1'],
    ['an address inside the server\'s own network', 'http://169.254.169.254/latest/meta-data/'],
    ['the server itself', 'http://localhost:3000/admin/migrate'],
    ['a host that ends in a dot', 'https://photos.google.com./share/AF1QipFAKE?key=k'],
    ['a host in another alphabet that looks the same', 'https://photos.goog\u043be.com/share/AF1QipFAKE?key=k'],
  ])('asks nobody when the pasted link is %s', async (_, pasted) => {
    expect((await refusal(fetchSharePage(pasted, google))).kind).toBe('invalid_share_url')
    expect(google.requests).toHaveLength(0)
  })

  it.each<[string, (short: string, long: string) => string]>([
    ['another port', (_, long) => long.replace('photos.google.com', 'photos.google.com:8443')],
    ['a user name and a password', (_, long) => long.replace('https://', 'https://user:secret@')],
    ['a short link with another port and more behind the id', (short) => `${short.replace('goo.gl', 'goo.gl:8443')}?next=https://evil.example#x`],
    ['a key that tries to carry the address on', (_, long) => `${long}%26x=1%23@evil.example/`],
  ])('asks the two Google hosts at their fixed addresses when the pasted link carries %s', async (_, pasted) => {
    const album = fakeAlbum('Pasted', 2)
    const long = google.add(album)
    const short = google.shorten(long)

    await fetchSharePage(pasted(short, long), google).catch(() => undefined)

    expect(google.requests.length).toBeGreaterThan(0)
    for (const { url } of google.requests) {
      expect(['https://photos.app.goo.gl', 'https://photos.google.com']).toContain(url.origin)
      expect([new URL(short).pathname, `/share/${album.id}`]).toContain(url.pathname)
      expect([url.username, url.password, url.hash]).toEqual(['', '', ''])
    }
  })

  it('rejects a short link that leads away from Google Photos, without going there', async () => {
    const short = google.shorten('https://example.com/share/AF1QipFAKE?key=k')

    expect(await failure(fetchSharePage(short, google))).toBe('unexpected_redirect')
    expect(hosts()).toEqual(['photos.app.goo.gl'])
  })

  it('rejects a short link that leads to a Google Photos page that is not a shared album, without going there', async () => {
    const short = google.shorten('https://photos.google.com/photo/AF1QipFAKEPHOTO')

    expect(await failure(fetchSharePage(short, google))).toBe('invalid_share_url')
    expect(hosts()).toEqual(['photos.app.goo.gl'])
  })

  it.each([
    ['sign_in_required', 'https://accounts.google.com/ServiceLogin?continue=x'],
    ['consent_required', 'https://consent.google.com/m?continue=x'],
  ] as const)('reports %s instead of following Google there', async (kind, location) => {
    const album = fakeAlbum('Walled', 2)
    google.interceptNext(isSharePage, () => new Response(null, { status: 302, headers: { location } }))

    expect(await failure(fetchAlbum(google.add(album), google))).toBe(kind)
    expect(hosts()).toEqual(['photos.google.com'])
  })

  it('reports a sign-in wall in the middle of a scrape', async () => {
    const album = fakeAlbum('Walled later', 2)
    google.interceptNext(isBatch, () =>
      new Response(null, { status: 302, headers: { location: 'https://accounts.google.com/ServiceLogin' } }),
    )

    expect(await failure(fetchAlbum(google.add(album), google))).toBe('sign_in_required')
  })

  it('reports an album Google does not know', async () => {
    expect(await failure(fetchSharePage('https://photos.google.com/share/AF1QipFAKEGONE?key=k', google))).toBe(
      'album_not_found',
    )
  })
})

describe('time', () => {
  const SECOND = 1000
  const START = Date.UTC(2033, 0, 1)
  const asksForPage = (request: SeenRequest) => request.pageTokens.length > 0
  const tokensAsked = (from = 0) => google.requests.slice(from).flatMap((request) => request.pageTokens)
  const ids = (snapshot: AlbumSnapshot) => snapshot.items.map((item) => item.id)

  let clock: FakeClock
  let deps: ScrapeDeps

  beforeEach(() => {
    clock = new FakeClock(START)
    google = new FakeGoogle(clock)
    deps = { fetch: google.fetch, now: () => clock.now, timeout: clock.timeout }
  })

  /** Reads until `deadline` and returns what the read handed over when it ran out of time. */
  async function readUntil(url: string, deadline: number, resume?: AlbumSnapshot): Promise<AlbumSnapshot> {
    let handed: AlbumSnapshot | undefined
    const read = fetchAlbum(url, deps, { deadline, ...(resume && { resume }), onIncomplete: (partial) => void (handed = partial) })
    expect(await failure(read)).toBe('out_of_time')
    if (handed === undefined) throw new Error('the read handed nothing over')
    return handed
  }

  it('gives every request to Google twenty seconds and no more', async () => {
    const album = fakeAlbum('Timed', 95)
    google.pageSize = 30
    const short = google.shorten(google.add(album))

    await fetchAlbum(short, deps)

    // The short link, the album page, three more pages and three details calls.
    expect(google.requests).toHaveLength(8)
    expect(google.requests.map((request) => request.signal && clock.dueOf(request.signal))).toEqual(
      google.requests.map(() => START + 20 * SECOND),
    )
  })

  it('aborts a request that hangs when its twenty seconds are over, and asks once more', async () => {
    const album = fakeAlbum('Hangs once', 3)
    google.hangNext(isBatch)

    const snapshot = await fetchAlbum(google.add(album), deps)

    expect(snapshot.details.size).toBe(3)
    expect(clock.now - START).toBe(20 * SECOND)
    const [hung, again] = google.requests.filter(isBatch)
    expect([hung!.signal!.aborted, again!.signal!.aborted]).toEqual([true, false])
  })

  it('gives up when the second try hangs as well: forty seconds, not for ever', async () => {
    const album = fakeAlbum('Hangs', 3)
    google.hanging = true

    expect(await failure(fetchAlbum(google.add(album), deps))).toBe('network_error')

    expect(clock.now - START).toBe(40 * SECOND)
    expect(google.requests).toHaveLength(2)
  })

  it('cuts a hung request off at the deadline, without a second try and without blaming Google', async () => {
    const album = fakeAlbum('Hangs near the end', 3)
    google.hangNext(isBatch)
    let handed: AlbumSnapshot | undefined

    const read = fetchAlbum(google.add(album), deps, { deadline: START + 5 * SECOND, onIncomplete: (partial) => void (handed = partial) })

    expect(await failure(read)).toBe('out_of_time')
    expect(clock.now - START).toBe(5 * SECOND)
    expect(google.requests.filter(isBatch)).toHaveLength(1)
    expect(google.requests.at(-1)!.signal!.aborted).toBe(true)
    // The album page had arrived, so its list is handed over, without details.
    expect(handed?.items).toHaveLength(3)
    expect(handed?.details.size).toBe(0)
  })

  it('hands over the album page alone when the time runs out before a second page arrives', async () => {
    const album = fakeAlbum('Slow', 50)
    google.pageSize = 10
    google.latency = SECOND

    const partial = await readUntil(google.add(album), START + 1.5 * SECOND)

    expect(ids(partial)).toEqual(album.photos.slice(0, 10).map((photo) => photo.id))
    expect(partial).toMatchObject({ lastPageToken: null, resumed: false })
  })

  it('hands over nothing when a call fails before a second page arrives: the caller has no use for the album page alone', async () => {
    const album = fakeAlbum('Fails at once', 50)
    google.pageSize = 10
    google.interceptNext(asksForPage, () => new Response('slow down', { status: 429 }))
    let handed = false

    const read = fetchAlbum(google.add(album), deps, { onIncomplete: () => void (handed = true) })

    expect(await failure(read)).toBe('http_error')
    expect(handed).toBe(false)
  })

  it('does not ask Google anything once the deadline has passed', async () => {
    const url = google.add(fakeAlbum('Too late', 3))

    expect(await failure(fetchSharePage(url, deps, START))).toBe('out_of_time')
    expect(await failure(fetchAlbum(url, deps, { deadline: START - 1 }))).toBe('out_of_time')
    expect(google.requests).toHaveLength(0)
  })

  it('stops at the deadline in the middle of the list and hands over the pages it read', async () => {
    const album = fakeAlbum('Long', 100)
    google.pageSize = 10
    google.latency = SECOND

    // The album page and three more pages take four seconds; the next answer would come too late.
    const partial = await readUntil(google.add(album), START + 4.5 * SECOND)

    expect(clock.now - START).toBe(4.5 * SECOND)
    expect(ids(partial)).toEqual(album.photos.slice(0, 40).map((photo) => photo.id))
    expect(partial).toMatchObject({ lastPageToken: 'fake-page-30', resumed: false })
    expect(partial.details.size).toBe(0)
  })

  it('goes on from the kept list over several reads and ends with the album a single read finds', async () => {
    const album = fakeAlbum('Long', 100)
    google.pageSize = 10
    const url = google.add(album)
    const whole = await fetchAlbum(url, deps)
    google.latency = SECOND

    let kept = await readUntil(url, clock.now + 4.5 * SECOND)
    const requestsBefore = google.requests.length
    kept = await readUntil(url, clock.now + 5.5 * SECOND, kept)
    // After the album page: the last kept page once more, three new ones, and one that the deadline cut off.
    expect(tokensAsked(requestsBefore)).toEqual(['fake-page-30', 'fake-page-40', 'fake-page-50', 'fake-page-60', 'fake-page-70'])
    expect(google.requests.at(-1)!.signal!.aborted).toBe(true)
    expect(kept).toMatchObject({ lastPageToken: 'fake-page-60', resumed: true })
    expect(kept.items).toHaveLength(70)

    google.latency = 0
    const last = await fetchAlbum(url, deps, { resume: kept })

    expect(last.resumed).toBe(true)
    expect(last.items).toEqual(whole.items)
    expect(last.details).toEqual(whole.details)
    expect(new Set(ids(last)).size).toBe(100)
  })

  it('keeps the details that arrived before the deadline, so the next read asks for the rest only', async () => {
    const album = fakeAlbum('Many details', 130)
    const url = google.add(album)
    google.latency = SECOND

    // The album page, then two of the four details calls.
    const partial = await readUntil(url, START + 3.5 * SECOND)

    expect(partial.items).toHaveLength(130)
    expect(partial.details.size).toBe(80)
    const requestsBefore = google.requests.length
    google.latency = 0
    const rest = await fetchAlbum(url, deps, { resume: partial, cachedItemIds: new Set(partial.details.keys()) })
    expect(google.requests.slice(requestsBefore).flatMap((request) => request.detailIds)).toHaveLength(50)
    expect(rest.details.size).toBe(50)
  })

  it('starts the list over when Google refuses the kept page token', async () => {
    const album = fakeAlbum('Token expired', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    google.latency = 0
    google.interceptNext(asksForPage, () =>
      new Response(batchResponseText([{ rpcId: 'snAcKc', payload: null, label: 'generic' }])),
    )
    const requestsBefore = google.requests.length

    const snapshot = await fetchAlbum(url, deps, { resume: kept })

    expect(tokensAsked(requestsBefore)).toEqual(['fake-page-20', 'fake-page-10', 'fake-page-20', 'fake-page-30', 'fake-page-40'])
    expect(snapshot.resumed).toBe(false)
    expect(ids(snapshot)).toEqual(album.photos.map((photo) => photo.id))
  })

  it('starts the list over when Google calls the request with the kept page token a bad one', async () => {
    const album = fakeAlbum('Token no good', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    google.latency = 0
    google.interceptNext(asksForPage, () => new Response('bad request', { status: 400 }))
    const requestsBefore = google.requests.length

    const snapshot = await fetchAlbum(url, deps, { resume: kept })

    expect(tokensAsked(requestsBefore)).toEqual(['fake-page-20', 'fake-page-10', 'fake-page-20', 'fake-page-30', 'fake-page-40'])
    expect(snapshot.resumed).toBe(false)
    expect(ids(snapshot)).toEqual(album.photos.map((photo) => photo.id))
  })

  it.each([
    ['that it is asked too often', 429],
    ['that it will not serve the request', 403],
  ])('fails and leaves the kept list alone when Google answers %s: that says nothing about the token', async (_, status) => {
    const album = fakeAlbum('Not the token', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    google.latency = 0
    google.interceptNext(asksForPage, () => new Response('no', { status }))
    const requestsBefore = google.requests.length
    let handed = false

    const read = fetchAlbum(url, deps, { resume: kept, onIncomplete: () => void (handed = true) })

    expect(await failure(read)).toBe('http_error')
    // The list was not started over, and the caller is not told to let go of what it keeps.
    expect(tokensAsked(requestsBefore)).toEqual(['fake-page-20'])
    expect(handed).toBe(false)
  })

  it('leaves the kept list alone when a call fails right behind a refused token, before the new list got anywhere', async () => {
    const album = fakeAlbum('Refused, then failed', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    google.latency = 0
    const bad = () => new Response('bad request', { status: 400 })
    google.interceptNext(asksForPage, bad)
    google.interceptNext(asksForPage, bad)
    const requestsBefore = google.requests.length
    let handed = false

    const read = fetchAlbum(url, deps, { resume: kept, onIncomplete: () => void (handed = true) })

    expect(await failure(read)).toBe('http_error')
    expect(tokensAsked(requestsBefore)).toEqual(['fake-page-20', 'fake-page-10'])
    // What made the second call fail may be what looked like a no to the token.
    expect(handed).toBe(false)
  })

  it.each([
    ['a photo was added to', (album: { photos: unknown[] }) => album.photos.unshift(fakePhoto())],
    ['a photo has left', (album: { photos: unknown[] }) => album.photos.splice(4, 1)],
  ])('starts the list over when %s the part already read, so the pages no longer join on', async (_, change) => {
    const album = fakeAlbum('Changed behind the read', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    google.latency = 0
    change(album)

    const snapshot = await fetchAlbum(url, deps, { resume: kept })

    expect(snapshot.resumed).toBe(false)
    expect(ids(snapshot)).toEqual(album.photos.map((photo) => photo.id))
  })

  it.each([
    ['a photo was added to', (album: { photos: unknown[] }) => album.photos.push(fakePhoto())],
    ['a photo has left', (album: { photos: unknown[] }) => album.photos.splice(44, 1)],
  ])('goes on when %s the part not read yet', async (_, change) => {
    const album = fakeAlbum('Changed ahead of the read', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    google.latency = 0
    change(album)

    const snapshot = await fetchAlbum(url, deps, { resume: kept })

    expect(snapshot.resumed).toBe(true)
    expect(ids(snapshot)).toEqual(album.photos.map((photo) => photo.id))
  })

  it('tells the caller that the list was started over even when the time runs out right after', async () => {
    const album = fakeAlbum('Started over, then stopped', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    album.photos.unshift(fakePhoto())

    // Time for the album page and the page that no longer joins on, and for nothing else.
    const partial = await readUntil(url, clock.now + 2.5 * SECOND, kept)

    expect(partial).toMatchObject({ resumed: false, lastPageToken: null })
    expect(ids(partial)).toEqual(album.photos.slice(0, 10).map((photo) => photo.id))
  })

  it('leaves the kept list alone when the time runs out before Google said whether it still joins on', async () => {
    const album = fakeAlbum('Stopped at the seam', 50)
    google.pageSize = 10
    const url = google.add(album)
    google.latency = SECOND
    const kept = await readUntil(url, START + 3.5 * SECOND)
    let handed = false

    const read = fetchAlbum(url, deps, { resume: kept, deadline: clock.now + 1.5 * SECOND, onIncomplete: () => void (handed = true) })

    expect(await failure(read)).toBe('out_of_time')
    expect(handed).toBe(false)
  })
})
