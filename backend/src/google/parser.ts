import { GoogleScrapeError } from './errors.js'

export interface AlbumInfo {
  id: string
  title: string
  authKey: string
  itemCount: number
}

export interface AlbumItem {
  id: string
  /** Google's content dedup key: identical when one photo sits in two albums. */
  key: string
  url: string
  w: number
  h: number
  taken: number
  tz: number
  added: number
  motionMs: number | null
}

export interface ItemDetails {
  itemId: string
  filename: string
  location: { lat: number; lng: number } | null
  place: string | null
}

/** Per-page values that batchexecute requests must echo back. */
export interface RpcSession {
  sid: string
  build: string
}

export interface ItemsPage {
  items: AlbumItem[]
  nextPageToken: string | null
}

export interface SharePage extends ItemsPage {
  album: AlbumInfo
  session: RpcSession
}

export interface RpcResult {
  rpcId: string
  /** `null` when Google rejected this call. */
  payload: unknown
}

export const PHOTO_KEY_PATTERN = /^[A-Za-z0-9_-]{1,128}$/

const MOTION_PHOTO_KEY = '146008172'

function malformed(what: string): never {
  throw new GoogleScrapeError('malformed_response', what)
}

function list(value: unknown, where: string): readonly unknown[] {
  if (!Array.isArray(value)) malformed(`${where}: expected a list`)
  return value
}

function text(value: unknown, where: string): string {
  if (typeof value !== 'string' || value === '') malformed(`${where}: expected a non-empty string`)
  return value
}

function integer(value: unknown, where: string): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value)) malformed(`${where}: expected an integer`)
  return value
}

function positive(value: unknown, where: string): number {
  const n = integer(value, where)
  if (n <= 0) malformed(`${where}: expected a positive integer`)
  return n
}

function json(source: string, where: string): unknown {
  try {
    return JSON.parse(source)
  } catch {
    return malformed(`${where}: not valid JSON`)
  }
}

function photoUrl(value: unknown, where: string): string {
  const raw = text(value, where)
  const url = URL.canParse(raw) ? new URL(raw) : malformed(`${where}: not a URL`)
  if (url.protocol !== 'https:' || !url.hostname.endsWith('.googleusercontent.com')) {
    malformed(`${where}: not a Google image URL`)
  }
  return raw
}

function parseItem(raw: unknown, where: string): AlbumItem {
  const item = list(raw, where)
  const media = list(item[1], `${where}[1]`)
  const extras = item[item.length - 1]
  if (typeof extras !== 'object' || extras === null || Array.isArray(extras)) {
    malformed(`${where}: expected a trailing dict`)
  }
  const motion = (extras as Record<string, unknown>)[MOTION_PHOTO_KEY]
  const key = text(item[3], `${where}[3]`)
  if (!PHOTO_KEY_PATTERN.test(key)) malformed(`${where}[3]: not a dedup key`)
  return {
    id: text(item[0], `${where}[0]`),
    key,
    url: photoUrl(media[0], `${where}[1][0]`),
    w: positive(media[1], `${where}[1][1]`),
    h: positive(media[2], `${where}[1][2]`),
    taken: integer(item[2], `${where}[2]`),
    tz: integer(item[4], `${where}[4]`),
    added: integer(item[5], `${where}[5]`),
    motionMs: motion === undefined ? null : positive(list(motion, `${where} motion`)[1], `${where} motion[1]`),
  }
}

function parseItems(raw: unknown, where: string): AlbumItem[] {
  if (raw === null || raw === undefined) return []
  return list(raw, where).map((item, i) => parseItem(item, `${where}[${i}]`))
}

function parsePageToken(raw: unknown, where: string): string | null {
  if (raw === null || raw === undefined || raw === '') return null
  return text(raw, where)
}

const HTML_ENTITIES: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' }

export function decodeHtmlEntities(source: string): string {
  return source.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (whole, body: string) => {
    if (body[0] !== '#') return HTML_ENTITIES[body.toLowerCase()] ?? whole
    const code = body[1]?.toLowerCase() === 'x' ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10)
    return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : whole
  })
}

/** Cuts the JSON between `start…dataMarker` and the last `endMarker` of the enclosing script. */
function scriptJson(html: string, start: string, dataMarker: string, endMarker: string, where: string): unknown {
  const from = html.indexOf(start)
  if (from < 0) malformed(`${where}: not in the page`)
  const scriptEnd = html.indexOf('</script>', from)
  const script = html.slice(from, scriptEnd < 0 ? undefined : scriptEnd)
  const dataFrom = script.indexOf(dataMarker)
  const dataTo = script.lastIndexOf(endMarker)
  if (dataFrom < 0 || dataTo <= dataFrom) malformed(`${where}: unexpected script layout`)
  return json(script.slice(dataFrom + dataMarker.length, dataTo), where)
}

export function parseSharePage(html: string): SharePage {
  const data = list(scriptJson(html, "AF_initDataCallback({key: 'ds:1'", 'data:', ', sideChannel:', 'ds:1'), 'ds:1')
  const album = list(data[3], 'ds:1[3]')
  const globals = scriptJson(html, 'window.WIZ_global_data = ', ' = ', ';', 'WIZ_global_data')
  if (typeof globals !== 'object' || globals === null) malformed('WIZ_global_data: expected a dict')
  const wiz = globals as Record<string, unknown>
  return {
    album: {
      id: text(album[0], 'ds:1[3][0]'),
      title: decodeHtmlEntities(text(album[1], 'ds:1[3][1]')),
      authKey: text(album[19], 'ds:1[3][19]'),
      itemCount: integer(album[21], 'ds:1[3][21]'),
    },
    items: parseItems(data[1], 'ds:1[1]'),
    nextPageToken: parsePageToken(data[2], 'ds:1[2]'),
    session: { sid: text(wiz.FdrFJe, 'WIZ_global_data.FdrFJe'), build: text(wiz.cfb2h, 'WIZ_global_data.cfb2h') },
  }
}

/** Payload of the `snAcKc` paging RPC. */
export function parseItemsPage(payload: unknown): ItemsPage {
  const data = list(payload, 'items page')
  return {
    items: parseItems(data[1], 'items page[1]'),
    nextPageToken: parsePageToken(data[2], 'items page[2]'),
  }
}

/** Payload of the `fDcn4b` details RPC. */
export function parseItemDetails(payload: unknown): ItemDetails {
  const detail = list(list(payload, 'details')[0], 'details[0]')
  const filename = detail[2]
  if (typeof filename !== 'string') malformed('details[0][2]: expected a string')
  return {
    itemId: text(detail[0], 'details[0][0]'),
    filename,
    location: parseLocation(detail[9]),
    place: parsePlace(detail[13]),
  }
}

function parseLocation(raw: unknown): ItemDetails['location'] {
  if (raw === null || raw === undefined) return null
  const point = list(list(raw, 'details[0][9]')[0], 'details[0][9][0]')
  const lat = integer(point[0], 'details[0][9][0][0]') / 1e7
  const lng = integer(point[1], 'details[0][9][0][1]') / 1e7
  if (Math.abs(lat) > 90 || Math.abs(lng) > 180) malformed('details[0][9][0]: coordinates out of range')
  return { lat, lng }
}

/** The name lives at `[13][2][0][1][0][0]`; any missing step means "no place", a wrong type is an error. */
function parsePlace(raw: unknown): string | null {
  let node = raw
  let where = 'details[0][13]'
  for (const index of [2, 0, 1, 0, 0]) {
    if (node === null || node === undefined) return null
    node = list(node, where)[index]
    where += `[${index}]`
  }
  return node === null || node === undefined ? null : text(node, where)
}

/** batchexecute answers in length-prefixed chunks; the ones starting with `[[` carry the RPC envelopes. */
export function parseBatchResponse(body: string): RpcResult[] {
  const results: RpcResult[] = []
  for (const rawLine of body.split('\n')) {
    const line = rawLine.trim()
    if (!line.startsWith('[[')) continue
    for (const raw of list(json(line, 'batch chunk'), 'batch chunk')) {
      const envelope = list(raw, 'batch envelope')
      if (envelope[0] !== 'wrb.fr') continue
      const payload = envelope[2]
      results.push({
        rpcId: text(envelope[1], 'batch envelope[1]'),
        payload: payload === null || payload === undefined ? null : json(text(payload, 'batch envelope[2]'), 'batch payload'),
      })
    }
  }
  return results
}
