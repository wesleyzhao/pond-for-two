import { describe, expect, it } from 'vitest'
import { GoogleScrapeError } from '../src/google/errors.js'
import { parseBatchResponse, parseItemDetails, parseItemsPage, parseSharePage } from '../src/google/parser.js'
import { batchResponseText, fakeAlbum, fakePhoto, rawDetails, rawItem, sharePageHtml } from './support/fake-google.js'

function malformed(run: () => unknown): string {
  try {
    run()
  } catch (error) {
    if (error instanceof GoogleScrapeError && error.kind === 'malformed_response') return error.message
    throw error
  }
  throw new Error('expected a malformed_response error')
}

describe('parseSharePage', () => {
  const album = fakeAlbum('Ducks &amp; Geese &#39;31', 4)
  album.photos[1]!.motionMs = 2400
  const html = sharePageHtml(album, album.photos.map(rawItem), 'next-token', '-42')

  it('reads the album, its first items, the paging token and the RPC session', () => {
    const page = parseSharePage(html)

    expect(page.album).toEqual({ id: album.id, title: "Ducks & Geese '31", authKey: album.key, itemCount: 4 })
    expect(page.nextPageToken).toBe('next-token')
    expect(page.session).toEqual({ sid: '-42', build: 'boq_photosuiserver_20310101.00_p0' })
    const first = album.photos[0]!
    expect(page.items[0]).toEqual({
      id: first.id,
      key: first.key,
      url: first.url,
      w: 4032,
      h: 3024,
      taken: first.taken,
      tz: -28_800_000,
      added: first.added,
      motionMs: null,
    })
    expect(page.items.map((item) => item.motionMs)).toEqual([null, 2400, null, null])
  })

  it('treats an empty token as the last page', () => {
    expect(parseSharePage(sharePageHtml(album, [], '', '-1')).nextPageToken).toBeNull()
  })

  it('rejects a page without album data', () => {
    expect(malformed(() => parseSharePage('<html><body>Something went wrong</body></html>'))).toContain('ds:1')
  })

  it('rejects a page without the RPC session values', () => {
    expect(malformed(() => parseSharePage(html.replace('"FdrFJe"', '"renamed"')))).toContain('FdrFJe')
  })

  it.each([
    ['a width that is not a number', (item: any[]) => (item[1][1] = '4032'), '[1][1]'],
    ['a zero height', (item: any[]) => (item[1][2] = 0), '[1][2]'],
    ['a URL on a foreign host', (item: any[]) => (item[1][0] = 'https://example.com/pw/x'), '[1][0]'],
    ['a missing dedup key', (item: any[]) => (item[3] = null), '[3]'],
    ['a dedup key that could not be used in a URL', (item: any[]) => (item[3] = 'a/b c'), '[3]'],
    ['a fractional timestamp', (item: any[]) => (item[2] = 1.5), '[2]'],
    ['no trailing dict', (item: any[]) => item.pop(), 'dict'],
    ['a malformed motion entry', (item: any[]) => (item[9]['146008172'] = [null, 'long']), 'motion'],
  ])('rejects an item with %s and says where', (_, corrupt, where) => {
    const items = album.photos.map(rawItem)
    corrupt(items[2] as any[])
    const message = malformed(() => parseSharePage(sharePageHtml(album, items, '', '-1')))
    expect(message).toContain('ds:1[1][2]')
    expect(message).toContain(where)
  })
})

describe('parseItemsPage', () => {
  it('reads items and the next token', () => {
    const photos = [fakePhoto(), fakePhoto({ motionMs: 900 })]
    const page = parseItemsPage([null, photos.map(rawItem), 'more'])
    expect(page.items.map((item) => [item.id, item.motionMs])).toEqual([
      [photos[0]!.id, null],
      [photos[1]!.id, 900],
    ])
    expect(page.nextPageToken).toBe('more')
  })

  it('accepts an empty last page', () => {
    expect(parseItemsPage([null, null, null])).toEqual({ items: [], nextPageToken: null })
  })

  it('rejects a payload that is not a list', () => {
    expect(malformed(() => parseItemsPage({ items: [] }))).toContain('items page')
  })
})

describe('parseItemDetails', () => {
  it('reads filename, coordinates and place name', () => {
    const photo = fakePhoto({ location: { lat: 12.3456789, lng: -98.7654321, place: 'Duckburg, CA' } })
    expect(parseItemDetails(rawDetails(photo))).toEqual({
      itemId: photo.id,
      filename: photo.filename,
      location: { lat: 12.3456789, lng: -98.7654321 },
      place: 'Duckburg, CA',
    })
  })

  it('reads a photo without location', () => {
    const photo = fakePhoto()
    expect(parseItemDetails(rawDetails(photo))).toMatchObject({ itemId: photo.id, location: null, place: null })
  })

  it('accepts coordinates whose place name is missing', () => {
    const raw = rawDetails(fakePhoto({ location: { lat: 1, lng: 2, place: 'x' } })) as any
    raw[0][13] = [null, null, null]
    expect(parseItemDetails(raw)).toMatchObject({ location: { lat: 1, lng: 2 }, place: null })
  })

  it.each([
    ['coordinates out of range', (d: any[]) => (d[9][0] = [910_000_000, 0]), '[9]'],
    ['coordinates that are not numbers', (d: any[]) => (d[9][0] = ['1', '2']), '[9]'],
    ['a place that is not a string', (d: any[]) => (d[13][2][0][1][0][0] = 7), '[13]'],
    ['a place path of the wrong shape', (d: any[]) => (d[13][2] = 'Duckburg'), '[13]'],
    ['no item id', (d: any[]) => (d[0] = null), '[0][0]'],
  ])('rejects %s', (_, corrupt, where) => {
    const raw = rawDetails(fakePhoto({ location: { lat: 1, lng: 2, place: 'Duckburg, CA' } })) as any[][]
    corrupt(raw[0]!)
    expect(malformed(() => parseItemDetails(raw))).toContain(where)
  })
})

describe('parseBatchResponse', () => {
  it('collects the RPC results from the chunked framing and skips bookkeeping chunks', () => {
    const text = batchResponseText([
      { rpcId: 'fDcn4b', payload: [['a']], label: '1' },
      { rpcId: 'fDcn4b', payload: null, label: '2' },
      { rpcId: 'snAcKc', payload: [null, null, ''], label: '3' },
    ])
    expect(parseBatchResponse(text)).toEqual([
      { rpcId: 'fDcn4b', payload: [['a']] },
      { rpcId: 'fDcn4b', payload: null },
      { rpcId: 'snAcKc', payload: [null, null, ''] },
    ])
  })

  it('returns nothing for a response without results', () => {
    expect(parseBatchResponse(")]}'\n\n25\n[[\"e\",4,null,null,1]]\n")).toEqual([])
  })

  it('rejects a truncated chunk', () => {
    const text = batchResponseText([{ rpcId: 'fDcn4b', payload: [['a']], label: 'generic' }])
    expect(malformed(() => parseBatchResponse(text.slice(0, 60)))).toContain('batch chunk')
  })

  it('rejects a result whose payload is not JSON', () => {
    const text = `)]}'\n\n1\n${JSON.stringify([['wrb.fr', 'fDcn4b', '[oops', null, null, null, 'generic']])}\n`
    expect(malformed(() => parseBatchResponse(text))).toContain('batch payload')
  })
})
