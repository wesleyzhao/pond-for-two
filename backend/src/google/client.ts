import { GoogleScrapeError } from './errors.js'
import { PHOTOS_HOST, parseAlbumLink, shareUrlOf } from './link.js'
import {
  type AlbumInfo,
  type AlbumItem,
  type ItemDetails,
  type ItemsPage,
  type RpcResult,
  type RpcSession,
  type SharePage,
  parseBatchResponse,
  parseItemDetails,
  parseItemsPage,
  parseSharePage,
} from './parser.js'

export type FetchLike = (url: string, init?: RequestInit) => Promise<Response>

export interface ScrapeDeps {
  fetch: FetchLike
  /** Milliseconds since the epoch. The system clock when absent. */
  now?: () => number
  /** A signal that aborts after so many milliseconds. `AbortSignal.timeout` when absent; tests bring a clock they can move. */
  timeout?: (ms: number) => AbortSignal
}

/** How far the listing of an album got: what a later read needs to go on from there. */
export interface ListProgress {
  /** The items listed so far, in album order. */
  items: AlbumItem[]
  /** The token that fetched the last page read, or `null` when that was the album page itself. */
  lastPageToken: string | null
}

export interface AlbumSnapshot extends ListProgress {
  /** Canonical long-form share URL, also when a short link was given. */
  shareUrl: string
  album: AlbumInfo
  /** The details this read fetched, by item id: not those the caller said it holds already. */
  details: Map<string, ItemDetails>
  /** False when the read was given a list to go on from and had to start the list over. */
  resumed: boolean
}

export interface ReadOptions {
  /** Ids of the items whose details the caller already holds. */
  cachedItemIds?: ReadonlySet<string>
  /** Where an earlier read of this album stopped. This one goes on from there instead of from the first page. */
  resume?: ListProgress
  /** When the read has to stop, on the clock of `deps.now`. */
  deadline?: number
  /**
   * Called before a read that stops early throws, with what it had read by then, so the caller can
   * keep it. Not called when the read brought nothing the caller has a use for: no page after the
   * one it went on from and no details, or only the album page before a call failed.
   */
  onIncomplete?: (partial: AlbumSnapshot) => void | Promise<void>
}

const BATCH_URL = `https://${PHOTOS_HOST}/_/PhotosUi/data/batchexecute`
const USER_AGENT =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
const WINDOWS_USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
/**
 * The ways a short link is asked for, in the order they are tried. Google answers the same link
 * with a redirect to the album or with a script page that holds no album address, and which of
 * the two depends on who asks. Measured on 2026-12-20: a browser on a Mac gets the page (it may
 * be an iPad, which the page sends on into the Photos app), every other browser and every plain
 * program gets the redirect. So the link is asked for as a browser that is not on a Mac; then at
 * the address the page itself sends a desktop browser to, which redirects whoever asks; then as
 * no browser at all. Three ways, so that Google changing its mind about one of them breaks nothing.
 */
const SHORT_LINK_WAYS: readonly { query: string; agent: string }[] = [
  { query: '', agent: WINDOWS_USER_AGENT },
  { query: '?_imcp=1', agent: WINDOWS_USER_AGENT },
  { query: '', agent: 'node' },
]
const REQUEST_TIMEOUT_MS = 20_000
const MAX_REDIRECTS = 3
const DETAILS_PER_REQUEST = 40
const DETAIL_CONCURRENCY = 6

/** Google sends signed-out or unconsented visitors elsewhere; we report that instead of working around it. */
function classifyRedirect(target: URL): GoogleScrapeError {
  if (target.hostname === 'accounts.google.com') {
    return new GoogleScrapeError('sign_in_required', 'Google asked for a sign-in')
  }
  if (target.hostname === 'consent.google.com') {
    return new GoogleScrapeError('consent_required', 'Google asked for cookie consent')
  }
  return new GoogleScrapeError('unexpected_redirect', `redirected to ${target.hostname}`)
}

interface Exchange {
  method?: 'POST'
  headers?: Record<string, string>
  body?: string
}

interface Reply {
  status: number
  location: string | null
  body: string
}

const outOfTime = () => new GoogleScrapeError('out_of_time', 'the time for asking Google ran out')

/**
 * One HTTP exchange, read to the end and never following redirects. It is aborted after
 * REQUEST_TIMEOUT_MS, or at `deadline` when that comes first, so a connection that hangs costs
 * no more than that.
 */
async function exchange(deps: ScrapeDeps, url: string, init: Exchange, deadline: number): Promise<Reply> {
  const now = deps.now ?? Date.now
  const left = Math.min(REQUEST_TIMEOUT_MS, deadline - now())
  if (left <= 0) throw outOfTime()
  let reply: Reply
  try {
    const response = await deps.fetch(url, {
      ...init,
      redirect: 'manual',
      signal: deps.timeout?.(left) ?? AbortSignal.timeout(left),
      headers: { 'User-Agent': USER_AGENT, ...init.headers },
    })
    reply = { status: response.status, location: response.headers.get('location'), body: await response.text() }
  } catch (cause) {
    // Cut off by the deadline, which says nothing about Google.
    if (now() >= deadline) throw outOfTime()
    const reason = cause instanceof Error ? cause.name : 'unknown'
    throw new GoogleScrapeError('network_error', `request failed (${reason})`)
  }
  if (reply.status >= 500) throw new GoogleScrapeError('server_error', `Google answered ${reply.status}`)
  return reply
}

async function exchangeWithRetry(deps: ScrapeDeps, url: string, deadline: number, init: Exchange = {}): Promise<Reply> {
  try {
    return await exchange(deps, url, init, deadline)
  } catch (error) {
    const retryable =
      error instanceof GoogleScrapeError && (error.kind === 'network_error' || error.kind === 'server_error')
    if (!retryable) throw error
    return exchange(deps, url, init, deadline)
  }
}

function redirectTarget(reply: Reply, from: string): URL | null {
  if (reply.status < 300 || reply.status >= 400) return null
  if (!reply.location || !URL.canParse(reply.location, from)) {
    throw new GoogleScrapeError('malformed_response', 'redirect without a usable location')
  }
  return new URL(reply.location, from)
}

function bodyOf(reply: Reply): string {
  if (reply.status === 404) throw new GoogleScrapeError('album_not_found', 'Google does not know this album')
  if (reply.status < 200 || reply.status >= 300) {
    throw new GoogleScrapeError('http_error', `Google answered ${reply.status}`, reply.status)
  }
  return reply.body
}

/**
 * Asks Google where a short link leads, and returns the album's canonical address. A 404 means
 * Google does not know the link, which is the fault of whoever pasted it. An answer that is
 * neither that nor a redirect is tried again in the next of `SHORT_LINK_WAYS`; when none of them
 * brings a redirect, Google is in the way and the link may well be fine.
 */
async function followShortLink(shortUrl: string, deps: ScrapeDeps, deadline: number): Promise<string> {
  let status = 0
  for (const { query, agent } of SHORT_LINK_WAYS) {
    const asked = shortUrl + query
    const reply = await exchangeWithRetry(deps, asked, deadline, { headers: { 'User-Agent': agent } })
    const target = redirectTarget(reply, asked)
    if (target) {
      // Where it lands is held to the same rules as a pasted address, and is not gone to otherwise.
      if (target.hostname !== PHOTOS_HOST) throw classifyRedirect(target)
      return shareUrlOf(target)
    }
    if (reply.status === 404) throw new GoogleScrapeError('album_not_found', 'Google does not know this short link')
    status = reply.status
  }
  throw new GoogleScrapeError(
    'short_link_not_followed',
    `Google answered the short link with ${status} and no redirect, in each of the ${SHORT_LINK_WAYS.length} ways it was asked`,
  )
}

/**
 * Loads the album page and its first items. This is also how a pasted link is validated. Fails
 * with `out_of_time` when `deadline` (on the clock of `deps.now`) comes first.
 */
export async function fetchSharePage(
  shareUrl: string,
  deps: ScrapeDeps,
  deadline = Infinity,
): Promise<{ shareUrl: string; page: SharePage }> {
  const link = parseAlbumLink(shareUrl)
  const canonical = 'shareUrl' in link ? link.shareUrl : await followShortLink(link.shortUrl, deps, deadline)
  let current = canonical
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    const reply = await exchangeWithRetry(deps, current, deadline)
    const target = redirectTarget(reply, current)
    if (!target) return { shareUrl: canonical, page: parseSharePage(bodyOf(reply)) }
    if (target.protocol !== 'https:' || target.hostname !== PHOTOS_HOST) throw classifyRedirect(target)
    current = target.href
  }
  throw new GoogleScrapeError('unexpected_redirect', 'too many redirects')
}

interface RpcCall {
  rpcId: string
  args: unknown
}

class RpcClient {
  private requests = 0

  constructor(
    private readonly deps: ScrapeDeps,
    private readonly albumId: string,
    private readonly session: RpcSession,
    private readonly deadline: number,
  ) {}

  async call(calls: readonly RpcCall[]): Promise<RpcResult[]> {
    const query = new URLSearchParams({
      rpcids: [...new Set(calls.map((c) => c.rpcId))].join(','),
      'source-path': `/share/${this.albumId}`,
      'f.sid': this.session.sid,
      bl: this.session.build,
      hl: 'en',
      'soc-app': '165',
      'soc-platform': '1',
      'soc-device': '1',
      _reqid: String(100_000 * this.requests++ + 1),
      rt: 'c',
    })
    const envelopes = calls.map((c, i) => [
      c.rpcId,
      JSON.stringify(c.args),
      null,
      calls.length === 1 ? 'generic' : String(i + 1),
    ])
    const url = `${BATCH_URL}?${query}`
    const reply = await exchangeWithRetry(this.deps, url, this.deadline, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8' },
      body: new URLSearchParams({ 'f.req': JSON.stringify([envelopes]) }).toString(),
    })
    const target = redirectTarget(reply, url)
    if (target) throw classifyRedirect(target)
    return parseBatchResponse(bodyOf(reply))
  }
}

/**
 * Runs `task` over `inputs` with at most `limit` in flight. The first failure stops new work and
 * is thrown once the calls already in flight have ended, so nothing is still running afterwards.
 */
async function mapConcurrently<T, R>(inputs: readonly T[], limit: number, task: (input: T) => Promise<R>): Promise<R[]> {
  const results = new Array<R>(inputs.length)
  let next = 0
  let failed = false
  const worker = async () => {
    while (!failed && next < inputs.length) {
      const index = next++
      try {
        results[index] = await task(inputs[index] as T)
      } catch (error) {
        failed = true
        throw error
      }
    }
  }
  const ended = await Promise.allSettled(Array.from({ length: Math.min(limit, inputs.length) }, worker))
  const failure = ended.find((outcome) => outcome.status === 'rejected')
  if (failure) throw failure.reason
  return results
}

function chunk<T>(values: readonly T[], size: number): T[][] {
  const chunks: T[][] = []
  for (let i = 0; i < values.length; i += size) chunks.push(values.slice(i, i + size))
  return chunks
}

/**
 * Whether Google said no to the page token itself: an answer that does not hold the page, or a
 * 400, which calls the request a bad one when nothing in it but the token is old. Every other
 * failure says nothing about the token. Google answering that it is asked too often (429) is the
 * common one, and the kept list has to outlive it, or a large album would start over whenever
 * Google is busy.
 */
function refusesToken(error: unknown): boolean {
  if (!(error instanceof GoogleScrapeError)) return false
  return error.kind === 'malformed_response' || (error.kind === 'http_error' && error.status === 400)
}

/**
 * Scrapes a whole shared album. Details are immutable per item, so the caller passes the ids it
 * already holds and only the rest cost a details RPC.
 *
 * A read that stops early, because a call failed or `deadline` came (`out_of_time`), still
 * throws; before it does, `onIncomplete` is handed what was read. Given that list back as
 * `resume`, a later read goes on from where it stopped. It first reads the last kept page once
 * more: the album may have changed in between, and a page that no longer ends where the kept
 * list ends means the pages after it would not join on. Then, and when Google refuses the kept
 * token (see `refusesToken`) or the album holds more than the list can account for, the list is
 * started over. Any other failure of that call fails the read and leaves the kept list as it is.
 */
export async function fetchAlbum(shareUrl: string, deps: ScrapeDeps, options: ReadOptions = {}): Promise<AlbumSnapshot> {
  const { cachedItemIds = new Set<string>(), resume, deadline = Infinity, onIncomplete } = options
  const { shareUrl: canonical, page } = await fetchSharePage(shareUrl, deps, deadline)
  const { album } = page
  const rpc = new RpcClient(deps, album.id, page.session, deadline)

  const firstPage = () => new Map(page.items.map((item) => [item.id, item]))
  let items = firstPage()
  let lastPageToken: string | null = null
  let nextPageToken = page.nextPageToken
  let resumed = false
  let startedOver = false
  let pagesRead = 0
  const details = new Map<string, ItemDetails>()
  const snapshot = (): AlbumSnapshot => ({ shareUrl: canonical, album, items: [...items.values()], lastPageToken, details, resumed })

  const readPage = async (token: string): Promise<ItemsPage> => {
    const [result] = await rpc.call([{ rpcId: 'snAcKc', args: [album.id, token, null, album.authKey] }])
    if (!result || result.payload === null) {
      throw new GoogleScrapeError('malformed_response', 'paging call returned no result')
    }
    return parseItemsPage(result.payload)
  }
  const readRemainingPages = async () => {
    const seenTokens = new Set<string>()
    while (nextPageToken !== null) {
      if (seenTokens.has(nextPageToken)) throw new GoogleScrapeError('malformed_response', 'paging went in a circle')
      seenTokens.add(nextPageToken)
      const next = await readPage(nextPageToken)
      for (const item of next.items) if (!items.has(item.id)) items.set(item.id, item)
      lastPageToken = nextPageToken
      nextPageToken = next.nextPageToken
      pagesRead++
    }
  }

  try {
    if (resume !== undefined) {
      const kept = new Map(resume.items.map((item) => [item.id, item]))
      const seam =
        resume.lastPageToken === null
          ? page
          : await readPage(resume.lastPageToken).catch((error: unknown) => {
              if (refusesToken(error)) return null
              throw error
            })
      const joinsOn =
        seam !== null &&
        seam.items.every((item) => kept.has(item.id)) &&
        seam.items.at(-1)?.id === resume.items.at(-1)?.id
      if (joinsOn) {
        items = kept
        lastPageToken = resume.lastPageToken
        nextPageToken = seam.nextPageToken
        resumed = true
      } else {
        startedOver = true
      }
    }
    await readRemainingPages()
    // Photos were added where the kept list had already passed: it no longer describes the album.
    if (resumed && items.size < album.itemCount) {
      items = firstPage()
      lastPageToken = null
      nextPageToken = page.nextPageToken
      resumed = false
      startedOver = true
      await readRemainingPages()
    }
    // A page without items and an early end of paging both parse cleanly. Google's own count is
    // what tells them from the whole album, and storing less would drop photos from the feed.
    if (items.size < album.itemCount) {
      throw new GoogleScrapeError('malformed_response', `the album has ${album.itemCount} items but only ${items.size} were listed`)
    }

    const missing = [...items.keys()].filter((id) => !cachedItemIds.has(id))
    await mapConcurrently(chunk(missing, DETAILS_PER_REQUEST), DETAIL_CONCURRENCY, async (ids) => {
      const results = await rpc.call(ids.map((id) => ({ rpcId: 'fDcn4b', args: [id, null, album.authKey] })))
      const answers = results.filter((r) => r.payload !== null).map((r) => parseItemDetails(r.payload))
      const answered = new Set(answers.map((d) => d.itemId))
      if (answers.length !== ids.length || ids.some((id) => !answered.has(id))) {
        throw new GoogleScrapeError('malformed_response', 'details call did not answer for every item')
      }
      for (const answer of answers) details.set(answer.itemId, answer)
    })
  } catch (error) {
    // When only the time ran out, a list the caller does not hold yet is handed over even if it
    // is the album page alone. A first list has photos to show, which is all a slow Google may
    // give in one run; a list that was started over tells the caller to stop going on from the
    // old one. After a failed call neither holds: the album page alone saves the next read
    // nothing, and what made the call fail may be what looked like Google's no to the kept token.
    const stopped = error instanceof GoogleScrapeError && error.kind === 'out_of_time'
    const newList = resume === undefined || startedOver
    if (pagesRead > 0 || details.size > 0 || (stopped && newList)) await onIncomplete?.(snapshot())
    throw error
  }
  return snapshot()
}
