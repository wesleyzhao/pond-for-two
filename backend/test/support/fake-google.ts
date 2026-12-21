/**
 * A synthetic Google Photos: generates share pages and batchexecute answers with the same
 * structure as the real ones (positions, filler fields, chunked framing), from made-up albums.
 * Nothing in here comes from a real album.
 */
import type { FetchLike } from '../../src/google/client.js'
import type { FakeClock } from './fake-clock.js'

export interface FakePhoto {
  id: string
  key: string
  url: string
  w: number
  h: number
  taken: number
  tz: number
  added: number
  motionMs?: number
  filename: string
  location?: { lat: number; lng: number; place: string }
}

export interface FakeAlbum {
  id: string
  /** Both the `key` of the share link and the album's auth key: Google uses one value for the two. */
  key: string
  title: string
  photos: FakePhoto[]
}

export interface SeenRequest {
  method: string
  url: URL
  /** Item ids asked for in a details call. */
  detailIds: string[]
  /** Page tokens asked for in a paging call. */
  pageTokens: string[]
  /** What aborts the request, if the caller gave it anything. */
  signal: AbortSignal | null
  /** Who the caller said it is. */
  userAgent: string
}

type Responder = (request: SeenRequest) => Response | Promise<Response>

const ORIGIN = 'https://photos.google.com'
const SHORT_ORIGIN = 'https://photos.app.goo.gl'
const HOUR = 3_600_000
const FIRST_TAKEN = Date.UTC(2031, 0, 1, 18)
const FIRST_ADDED = Date.UTC(2032, 5, 1)
const PLACES = [
  { lat: 10.25, lng: 20.5, place: 'Duckburg, CA' },
  { lat: 11.5, lng: 21.75, place: 'Mallard District, Pondtown, Freedonia' },
  { lat: 12.75, lng: 22.25, place: 'Quackville, Province of Reeds, Freedonia' },
]

let serial = 0

/** A photo with plausible defaults; every call yields a new id and key. */
export function fakePhoto(overrides: Partial<FakePhoto> = {}): FakePhoto {
  const n = ++serial
  return {
    id: `AF1QipFAKEITEM${String(n).padStart(8, '0')}`,
    key: `FAKEKEY${String(n).padStart(8, '0')}`,
    url: `https://lh3.googleusercontent.com/pw/FAKE-${n}`,
    w: 4032,
    h: 3024,
    taken: FIRST_TAKEN + n * HOUR,
    tz: -28_800_000,
    added: FIRST_ADDED + n * 1000,
    filename: `FAKE_${n}.HEIC`,
    ...overrides,
  }
}

/** An album of `count` photos: two in three have a location, every seventh is a motion photo. */
export function fakeAlbum(title: string, count: number): FakeAlbum {
  const n = ++serial
  return {
    id: `AF1QipFAKEALBUM${String(n).padStart(8, '0')}`,
    key: `FAKEAUTHKEY${String(n).padStart(8, '0')}`,
    title,
    photos: Array.from({ length: count }, (_, i) =>
      fakePhoto({
        ...(i % 3 !== 2 && { location: PLACES[i % PLACES.length]! }),
        ...(i % 7 === 6 && { motionMs: 1500 + i }),
      }),
    ),
  }
}

export function shareUrl(album: FakeAlbum): string {
  return `${ORIGIN}/share/${album.id}?key=${album.key}`
}

/** One album item as it sits in `ds:1[1]` and in paging results. */
export function rawItem(photo: FakePhoto): unknown[] {
  return [
    photo.id,
    [photo.url, photo.w, photo.h, null, null, null, null, null, [null, null, 1], [4], null, [1]],
    photo.taken,
    photo.key,
    photo.tz,
    photo.added,
    ['0'.repeat(32)],
    [[1], [2, 3, 4], [5, 6, 7], [8, 9, 10], [11], [12], [13], [14]],
    1,
    {
      '15': 1,
      '101428965': [1, 'fakefake'],
      ...(photo.motionMs !== undefined && { '146008172': [null, photo.motionMs] }),
      '525000002': [['0'.repeat(70)]],
    },
  ]
}

/** The payload of one details call. */
export function rawDetails(photo: FakePhoto): unknown[] {
  const detail: unknown[] = new Array(34).fill(null)
  detail[0] = photo.id
  detail[1] = ''
  detail[2] = photo.filename
  detail[3] = photo.taken
  detail[4] = photo.tz
  detail[5] = photo.added
  detail[6] = photo.w
  detail[7] = photo.h
  detail[11] = photo.key
  detail[23] = [null, null, null, null, null, null, null, null, 1]
  if (photo.location) {
    const { lat, lng, place } = photo.location
    detail[9] = [[Math.round(lat * 1e7), Math.round(lng * 1e7)], true, null, 1]
    detail[13] = [null, null, [[null, [[place, null, 1]]]]]
  }
  return [detail]
}

/** A signed-out share page. Like the real one it mentions the sign-in host without being a sign-in page. */
export function sharePageHtml(album: FakeAlbum, items: unknown[], nextPageToken: string, sid: string): string {
  const info: unknown[] = new Array(43).fill(null)
  info[0] = album.id
  info[1] = album.title
  info[7] = album.id
  info[19] = album.key
  info[21] = album.photos.length
  info[42] = { '117194011': [[]] }
  const wiz = { AfY8Hf: false, FdrFJe: sid, Im6cmf: '/_/PhotosUi', cfb2h: 'boq_photosuiserver_20310101.00_p0', qwAQke: 'PhotosUi' }
  return [
    '<!doctype html><html lang="en-US" dir="ltr"><head><base href="https://photos.google.com/">',
    `<script data-id="_gd" nonce="fake">window.WIZ_global_data = ${JSON.stringify(wiz)};</script>`,
    `<title>${album.title} - Google Photos</title></head><body>`,
    '<a href="https://accounts.google.com/ServiceLogin">Sign in</a>',
    `<script class="ds:0" nonce="fake">AF_initDataCallback({key: 'ds:0', hash: '1', data:[], sideChannel: {}});</script>`,
    `<script class="ds:1" nonce="fake">AF_initDataCallback({key: 'ds:1', hash: '2', data:${JSON.stringify([null, items, nextPageToken, info, null, 0])}, sideChannel: {}});</script>`,
    '</body></html>',
  ].join('')
}

/**
 * The script page Google answers a short link with when a browser on a Mac asks. Like the real
 * one (read on 2026-12-20, cut down to what matters and with made-up values) it names the short
 * link and where a desktop browser and an iPad are sent next, and nowhere the album.
 */
export function shortLinkPageHtml(short: string): string {
  const wiz = { FdrFJe: '1000', Im6cmf: '/_/DurableDeepLinkUi', cfb2h: 'boq_durabledeeplinkserver_20310101.00_p0', qwAQke: 'DurableDeepLinkUi' }
  return [
    '<!doctype html><html lang="en-US" dir="ltr"><head><base href="https://photos.app.goo.gl/">',
    `<link rel="canonical" href="${short}">`,
    `<script data-id="_gd" nonce="fake">window.WIZ_global_data = ${JSON.stringify(wiz)};</script></head><body>`,
    `<div jscontroller="KjEEgd" data-desktop-link="${short}?_imcp=1" data-iPad-link="${short}?_iipp=1"></div>`,
    `<a href="https://accounts.google.com/ServiceLogin?continue=${encodeURIComponent(short)}">Sign in</a>`,
    '</body></html>',
  ].join('')
}

/** Frames RPC results the way `rt=c` does: a guard line, then length-prefixed chunks. */
export function batchResponseText(results: { rpcId: string; payload: unknown; label: string }[]): string {
  const chunks: unknown[][] = results.map(({ rpcId, payload, label }) =>
    payload === null
      ? [['wrb.fr', rpcId, null, null, null, [5], label]]
      : [['wrb.fr', rpcId, JSON.stringify(payload), null, null, null, label]],
  )
  chunks.push([['di', 38], ['af.httprm', 38, '-1', 5]], [['e', 4, null, null, 999]])
  const framed = chunks.map((chunk) => JSON.stringify(chunk)).map((line) => `${line.length + 2}\n${line}\n`)
  return `)]}'\n\n${framed.join('')}`
}

export class FakeGoogle {
  /** Items per page; the real site uses 300. */
  pageSize = 300
  /** How long every answer takes, in milliseconds on `clock`. */
  latency = 0
  /** While true no request is answered: each stays open until its caller aborts it. */
  hanging = false
  readonly requests: SeenRequest[] = []
  private readonly albums = new Map<string, FakeAlbum>()
  private readonly shortLinks = new Map<string, string>()
  private readonly issuedSids = new Set<string>()
  private readonly interceptors: { matches: (request: SeenRequest) => boolean; respond: Responder }[] = []
  private readonly holds: { matches: (request: SeenRequest) => boolean; arrived: () => void; released: Promise<void> }[] = []
  private readonly hangs: ((request: SeenRequest) => boolean)[] = []

  /** With a clock, answers can take time (`latency`) and requests can hang, all without waiting. */
  constructor(private readonly clock?: FakeClock) {}

  /** Publishes an album and returns its share link. */
  add(album: FakeAlbum): string {
    this.albums.set(album.id, album)
    return shareUrl(album)
  }

  /** Unpublishes an album, as when it is deleted or its link sharing is switched off. */
  remove(album: FakeAlbum): void {
    this.albums.delete(album.id)
  }

  /** Publishes a `photos.app.goo.gl` link that leads to `target`. */
  shorten(target: string): string {
    const short = `${SHORT_ORIGIN}/fake${this.shortLinks.size + 1}`
    this.shortLinks.set(short, target)
    return short
  }

  /**
   * Answers for a short link as the real Google was measured to on 2026-12-20. A browser on a Mac
   * gets a script page that does not say where the link leads, whether the link exists or not.
   * Everyone else, and anyone who asks at the address that page sends a desktop browser to
   * (`?_imcp=1`), gets the redirect, or a 404 for a link Google does not know.
   */
  private shortLink({ url, userAgent }: SeenRequest): Response {
    const short = url.origin + url.pathname
    if (userAgent.includes('Macintosh') && !url.searchParams.has('_imcp')) {
      return new Response(shortLinkPageHtml(short), { headers: { 'content-type': 'text/html; charset=utf-8' } })
    }
    const target = this.shortLinks.get(short)
    if (target === undefined) return new Response('not found', { status: 404 })
    return new Response(null, { status: 302, headers: { location: target } })
  }

  /** Answers the next request that `matches` with `respond` instead of the normal behaviour. */
  interceptNext(matches: (request: SeenRequest) => boolean, respond: Responder): void {
    this.interceptors.push({ matches, respond })
  }

  /**
   * Keeps the next request that `matches` waiting. `arrived` resolves once it is; after `release`
   * it is answered as usual, from the albums as they are by then.
   */
  holdNext(matches: (request: SeenRequest) => boolean): { arrived: Promise<void>; release: () => void } {
    const arrival = Promise.withResolvers<void>()
    const gate = Promise.withResolvers<void>()
    this.holds.push({ matches, arrived: arrival.resolve, released: gate.promise })
    return { arrived: arrival.promise, release: gate.resolve }
  }

  /** Leaves the next request that `matches` without an answer, as a connection that hangs does. */
  hangNext(matches: (request: SeenRequest) => boolean): void {
    this.hangs.push(matches)
  }

  /**
   * Lets `ms` pass before an answer. A request whose timeout comes first is aborted at that
   * moment, like a real one, and gets no answer.
   */
  private spend(ms: number, signal: AbortSignal | null): void {
    if (this.clock === undefined || ms <= 0) return
    const due = (signal && this.clock.dueOf(signal)) ?? Infinity
    this.clock.now = Math.min(this.clock.now + ms, due)
    signal?.throwIfAborted()
  }

  readonly fetch: FetchLike = async (rawUrl, init = {}) => {
    const request = describe(rawUrl, init)
    this.requests.push(request)
    if (init.redirect !== 'manual') return new Response('the scraper must not follow redirects blindly', { status: 500 })

    const hung = this.hanging ? 0 : this.hangs.findIndex((matches) => matches(request))
    if (hung >= 0) {
      if (!this.hanging) this.hangs.splice(hung, 1)
      // Without a timeout on this clock nothing would ever end the request, and the test with it.
      if (request.signal === null || this.clock?.dueOf(request.signal) == null) {
        throw new Error('a request without a timeout would hang for ever')
      }
      this.spend(Infinity, request.signal)
    }
    this.spend(this.latency, request.signal)

    const hit = this.interceptors.findIndex((interceptor) => interceptor.matches(request))
    if (hit >= 0) return this.interceptors.splice(hit, 1)[0]!.respond(request)

    const held = this.holds.findIndex((hold) => hold.matches(request))
    if (held >= 0) {
      const [hold] = this.holds.splice(held, 1)
      hold!.arrived()
      await hold!.released
      // A request whose timeout came while it waited was aborted, and gets no answer.
      request.signal?.throwIfAborted()
    }

    const { url } = request
    if (url.origin === SHORT_ORIGIN) return this.shortLink(request)
    if (url.origin !== ORIGIN) return new Response('unknown host', { status: 502 })
    if (url.pathname === '/_/PhotosUi/data/batchexecute') return this.batchExecute(url, init)

    const album = this.albums.get(url.pathname.replace('/share/', ''))
    if (!album || url.searchParams.get('key') !== album.key) return new Response('not found', { status: 404 })
    const sid = `-${1000 + this.issuedSids.size}`
    this.issuedSids.add(sid)
    return new Response(sharePageHtml(album, this.page(album, 0).items, this.page(album, 0).token, sid), {
      headers: { 'content-type': 'text/html; charset=utf-8' },
    })
  }

  private page(album: FakeAlbum, offset: number): { items: unknown[]; token: string } {
    const end = offset + this.pageSize
    return {
      items: album.photos.slice(offset, end).map(rawItem),
      token: end < album.photos.length ? `fake-page-${end}` : '',
    }
  }

  private batchExecute(url: URL, init: RequestInit): Response {
    const album = this.albums.get((url.searchParams.get('source-path') ?? '').replace('/share/', ''))
    const calls = rpcCalls(init)
    const wellFormed =
      init.method === 'POST' &&
      album !== undefined &&
      this.issuedSids.has(url.searchParams.get('f.sid') ?? '') &&
      url.searchParams.get('bl')?.startsWith('boq_photosuiserver_') === true &&
      url.searchParams.get('rt') === 'c' &&
      calls.length > 0 &&
      calls.length <= 40
    if (!wellFormed) return new Response('bad request', { status: 400 })

    return new Response(
      batchResponseText(
        calls.map(({ rpcId, args }, i) => {
          const label = calls.length === 1 ? 'generic' : String(i + 1)
          if (rpcId === 'snAcKc' && args[0] === album.id && args[3] === album.key) {
            const { items, token } = this.page(album, Number(String(args[1]).replace('fake-page-', '')))
            return { rpcId, label, payload: [null, items, token] }
          }
          const photo = album.photos.find((p) => p.id === args[0])
          if (rpcId === 'fDcn4b' && photo && args[2] === album.key) return { rpcId, label, payload: rawDetails(photo) }
          return { rpcId, label, payload: null }
        }),
      ),
      { headers: { 'content-type': 'application/json; charset=utf-8' } },
    )
  }
}

function rpcCalls(init: RequestInit): { rpcId: string; args: unknown[] }[] {
  const form = new URLSearchParams(typeof init.body === 'string' ? init.body : '')
  const envelopes = (JSON.parse(form.get('f.req') ?? '[[]]') as [string, string][][])[0] ?? []
  return envelopes.map(([rpcId, args]) => ({ rpcId, args: JSON.parse(args) as unknown[] }))
}

function describe(rawUrl: string, init: RequestInit): SeenRequest {
  const calls = init.method === 'POST' ? rpcCalls(init) : []
  return {
    method: init.method ?? 'GET',
    signal: init.signal ?? null,
    userAgent: new Headers(init.headers).get('user-agent') ?? '',
    url: new URL(rawUrl),
    detailIds: calls.filter((call) => call.rpcId === 'fDcn4b').map((call) => String(call.args[0])),
    pageTokens: calls.filter((call) => call.rpcId === 'snAcKc').map((call) => String(call.args[1])),
  }
}
