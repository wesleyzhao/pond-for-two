import { createHash, randomUUID } from 'node:crypto'
import { afterEach, beforeAll, beforeEach, describe, expect, it } from 'vitest'
import { limits } from '../src/records/rules.js'
import { loadMedia, storeMedia } from '../src/routes/media.js'
import { type Harness, type TestSpace, createHarness } from './support/harness.js'

/**
 * /v1/media where the conformance scenarios cannot reach: the quotas (they need a number
 * lowered), what an upload costs, and the details of the bytes on their way in and out.
 */

let h: Harness
let space: TestSpace
let theo: string
let iris: string

const original = { ...limits }
const DAY = 24 * 60 * 60 * 1000
const WEEK = 7 * DAY

beforeAll(async () => {
  h = await createHarness()
})

beforeEach(async () => {
  // Media of earlier tests is in other spaces, but the quota over all spaces counts it.
  await h.db.query('delete from media')
  space = await h.createSpace()
  ;[theo, iris] = space.memberIds as [string, string]
})

afterEach(() => {
  Object.assign(limits, original)
})

const bytes = (size: number, fill = 7) => new Uint8Array(size).fill(fill)

interface Upload {
  as?: TestSpace
  member?: string
  id?: string
  query?: string
  type?: string | null
  body?: Uint8Array<ArrayBuffer>
  headers?: Record<string, string>
}

function upload({ as = space, member = as.memberIds[0]!, id = randomUUID(), query = 'collection=daily.posts&key=2026-12-20', type = 'image/jpeg', body = bytes(10), headers = {} }: Upload = {}) {
  return h.request(`/v1/media/${id}?${query}`, {
    method: 'PUT',
    headers: { authorization: `Bearer ${as.invite}`, 'x-member': member, ...(type !== null && { 'content-type': type }), ...headers },
    body,
  })
}

/** Makes a space public, as POST /v1/spaces makes every space it makes, through the operator's route. */
async function makePublic(made: TestSpace): Promise<void> {
  const response = await h.admin(`/admin/spaces/${made.id}/kind`, { kind: 'public' })
  expect(response.status, await response.clone().text()).toBe(200)
}

async function errorOf(response: Promise<Response>): Promise<[number, string]> {
  const settled = await response
  const body = (await settled.json()) as { error: { code: string; message: string } }
  expect(body.error.message).toEqual(expect.any(String))
  return [settled.status, body.error.code]
}

const put = (key: string, extra: object = {}) => ({ id: `m-${key}`, op: 'put', collection: 'daily.posts', key, value: { v: 1 }, ...extra })
const spent = async (bucket: string) => Number((await h.db.query('select coalesce(sum(count), 0) as n from rate_limits where bucket = $1', [bucket]))[0]?.n)
const stored = async () => (await h.db.query('select id from media where space_id = $1 order by created_at, id', [space.id])).map((row) => row.id)

describe('PUT /v1/media/:id', () => {
  it('stores the bytes with their address, their uploader, their size and their digest', async () => {
    const id = randomUUID()
    const response = await upload({ id: id.toUpperCase(), query: 'collection=daily.posts&key=2026-12-20&gate=2026-12-20&later=1', type: 'image/heic', body: bytes(1000, 255) })
    expect(response.status).toBe(201)
    expect(response.headers.get('cache-control')).toBe('no-store')
    // The id is answered in lower case, however it was sent.
    expect(await response.json()).toEqual({ id, size: 1000 })
    expect(await h.db.query('select owner, collection, key, gate, content_type, size, sha256, octet_length(body) as length, created_at from media where id = $1', [id])).toMatchObject([
      {
        owner: theo,
        collection: 'daily.posts',
        key: '2026-12-20',
        gate: '2026-12-20',
        content_type: 'image/heic',
        size: 1000,
        sha256: createHash('sha256').update(bytes(1000, 255)).digest('hex'),
        length: 1000,
      },
    ])
  })

  it('accepts the two image types in any letter case, and nothing with parameters', async () => {
    expect((await upload({ type: 'IMAGE/JPEG' })).status).toBe(201)
    expect((await upload({ type: 'Image/Heic' })).status).toBe(201)
    for (const type of ['image/jpeg; q=1', 'image/jpeg;charset=utf-8', 'image/jpg', 'image/png', 'image/*', 'text/plain', null]) {
      expect(await errorOf(upload({ type })), String(type)).toEqual([415, 'unsupported_type'])
    }
    expect(await h.db.query('select distinct content_type from media order by 1')).toEqual([{ content_type: 'image/heic' }, { content_type: 'image/jpeg' }])
  })

  it('takes exactly 600,000 bytes, refuses one more, and refuses a declared length without reading', async () => {
    expect((await upload({ body: bytes(600_000) })).status).toBe(201)
    expect(await errorOf(upload({ body: bytes(600_001) }))).toEqual([413, 'too_large'])
    expect(await errorOf(upload({ body: bytes(10), headers: { 'content-length': '600001' } }))).toEqual([413, 'too_large'])
    expect(await stored()).toHaveLength(1)
  })

  it('refuses an address that is missing or wrong before anything else of the upload is looked at', async () => {
    for (const query of ['', 'collection=daily.posts', 'key=k', 'collection=Daily.posts&key=k', 'collection=daily.posts&key=', 'collection=daily.posts&key=k&gate=', 'collection=daily.posts&key=k&gate=no%20good']) {
      // Also with a type and a body that would be refused: the address comes first.
      expect(await errorOf(upload({ query, type: 'image/png', body: bytes(0) })), query).toEqual([400, 'invalid_request'])
    }
    expect(await spent(`media:${space.id}`)).toBe(0)
  })

  it('spends an upload from the budget for every request that got as far as the address, whatever happens next', async () => {
    limits.mediaUploadsPerHour = 4
    const bucket = `media:${space.id}`
    expect(await errorOf(upload({ type: 'image/png' }))).toEqual([415, 'unsupported_type'])
    expect(await errorOf(upload({ body: bytes(0) }))).toEqual([400, 'invalid_request'])
    expect(await errorOf(upload({ body: bytes(600_001) }))).toEqual([413, 'too_large'])
    expect(await spent(bucket)).toBe(3)
    expect((await upload()).status).toBe(201)
    // The fifth of the hour is refused before its type is looked at, for either member.
    expect(await errorOf(upload({ member: iris, type: 'image/png' }))).toEqual([429, 'rate_limited'])
    expect(await spent(bucket)).toBe(5)
    // Reading is free, and another space has its own budget.
    const other = await h.createSpace()
    expect((await upload({ as: other })).status).toBe(201)
    h.clock.now += 60 * 60 * 1000
    expect((await upload({ member: iris })).status).toBe(201)
  })

  it('answers 200 for the same bytes again and changes nothing, whoever sends them and whatever they say', async () => {
    const id = randomUUID()
    expect((await upload({ id, body: bytes(50, 1) })).status).toBe(201)
    const before = await h.db.query('select owner, collection, key, gate, content_type, created_at from media where id = $1', [id])
    h.clock.now += 1000
    const again = await upload({ id, member: iris, query: 'collection=other.things&key=k2&gate=g', type: 'image/heic', body: bytes(50, 1) })
    expect(again.status).toBe(200)
    expect(await again.json()).toEqual({ id, size: 50 })
    expect(await h.db.query('select owner, collection, key, gate, content_type, created_at from media where id = $1', [id])).toEqual(before)
    // Iris did not become its uploader: she still cannot delete it.
    expect(await errorOf(space.iris('DELETE', `/v1/media/${id}`))).toEqual([403, 'forbidden'])

    // Other bytes under the id are refused, also bytes of the same length.
    expect(await errorOf(upload({ id, body: bytes(50, 2) }))).toEqual([409, 'conflict'])
    expect(await errorOf(upload({ id, member: iris, body: bytes(51, 1) }))).toEqual([409, 'conflict'])
  })

  it('keeps no memory of a deleted id: it can be uploaded again, with other bytes', async () => {
    const id = randomUUID()
    expect((await upload({ id, body: bytes(10, 1) })).status).toBe(201)
    expect(await errorOf(upload({ id, body: bytes(12, 2) }))).toEqual([409, 'conflict'])
    expect((await space.theo('DELETE', `/v1/media/${id}`)).status).toBe(204)
    expect(await errorOf(space.theo('GET', `/v1/media/${id}`))).toEqual([404, 'not_found'])
    // Iris takes the id now. That is why a phone never uploads under an id it has used before.
    const again = await upload({ id, member: iris, body: bytes(12, 2) })
    expect([again.status, await again.json()]).toEqual([201, { id, size: 12 }])
    expect(new Uint8Array(await (await space.theo('GET', `/v1/media/${id}`)).arrayBuffer())).toEqual(bytes(12, 2))
    expect(await h.db.query('select owner, size from media where id = $1', [id])).toEqual([{ owner: iris, size: 12 }])
  })

  it('keeps ids apart between spaces', async () => {
    const other = await h.createSpace()
    const id = randomUUID()
    expect((await upload({ id, body: bytes(10, 1) })).status).toBe(201)
    // The same id in another space is another object, and neither space reads the other's.
    expect((await upload({ as: other, id, body: bytes(20, 2) })).status).toBe(201)
    expect((await (await space.theo('GET', `/v1/media/${id}`)).arrayBuffer()).byteLength).toBe(10)
    expect((await (await other.theo('GET', `/v1/media/${id}`)).arrayBuffer()).byteLength).toBe(20)
    const lonely = randomUUID()
    expect((await upload({ id: lonely })).status).toBe(201)
    expect(await errorOf(other.theo('GET', `/v1/media/${lonely}`))).toEqual([404, 'not_found'])
    expect((await other.theo('DELETE', `/v1/media/${lonely}`)).status).toBe(204)
    expect((await space.theo('GET', `/v1/media/${lonely}`)).status).toBe(200)
  })
})

describe('the media quotas', () => {
  it('refuses an upload that would take the space over its quota, and takes one that fits exactly', async () => {
    limits.mediaBytesPerSpace = 100
    const first = randomUUID()
    expect((await upload({ id: first, body: bytes(60) })).status).toBe(201)
    expect(await errorOf(upload({ member: iris, body: bytes(41) }))).toEqual([409, 'quota'])
    expect((await upload({ member: iris, body: bytes(40) })).status).toBe(201)
    expect(await errorOf(upload({ body: bytes(1) }))).toEqual([409, 'quota'])
    // Sending bytes that are already there again is still answered 200: nothing new is stored.
    expect((await upload({ id: first, body: bytes(60) })).status).toBe(200)
    // Another space has its own 100 bytes.
    const other = await h.createSpace()
    expect((await upload({ as: other, body: bytes(100) })).status).toBe(201)
    // Deleting makes room.
    expect((await space.theo('DELETE', `/v1/media/${first}`)).status).toBe(204)
    expect((await upload({ body: bytes(60) })).status).toBe(201)
  })

  it('refuses an upload that would take all spaces together over theirs', async () => {
    limits.mediaBytesTotal = 100
    limits.mediaBytesReserved = 0
    const other = await h.createSpace()
    expect((await upload({ body: bytes(60) })).status).toBe(201)
    expect(await errorOf(upload({ as: other, body: bytes(41) }))).toEqual([409, 'quota'])
    expect((await upload({ as: other, body: bytes(40) })).status).toBe(201)
    expect(await errorOf(upload({ body: bytes(1) }))).toEqual([409, 'quota'])
  })

  // The source is public: a stranger can make a space and upload. What strangers upload may not
  // take the room of the couples who were here first, however long they wait.
  it('lets public spaces together fill the room over all spaces only up to the reserve, and each only its own smaller quota', async () => {
    limits.mediaBytesTotal = 100
    limits.mediaBytesReserved = 40
    limits.publicMediaBytesPerSpace = 50
    limits.mediaBytesPerSpace = 100
    const trusted = space
    const first = await h.createSpace()
    const second = await h.createSpace()
    await makePublic(first)
    await makePublic(second)

    expect((await upload({ as: first, body: bytes(50) })).status).toBe(201)
    expect(await errorOf(upload({ as: first, member: first.memberIds[1], body: bytes(1) }))).toEqual([409, 'quota'])
    expect((await upload({ as: second, body: bytes(10) })).status).toBe(201)
    // Sixty bytes of public spaces is all they may hold between them.
    expect(await errorOf(upload({ as: second, body: bytes(1) }))).toEqual([409, 'quota'])
    // The trusted couple has the reserve, past what one public space may hold, to the last byte.
    expect((await upload({ as: trusted, body: bytes(39) })).status).toBe(201)
    expect((await upload({ as: trusted, member: iris, body: bytes(1) })).status).toBe(201)
    expect(await errorOf(upload({ as: trusted, body: bytes(1) }))).toEqual([409, 'quota'])
  })

  // What the first version did wrong: a stranger's space stopped being new after 14 days.
  it('keeps the reserve from a public space for good', async () => {
    limits.mediaBytesTotal = 100
    limits.mediaBytesReserved = 40
    // So that the weekly sweep does not take the stranger's bytes away while the year passes.
    limits.mediaUnnamedMs = 10 * 365 * DAY
    const stranger = await h.createSpace()
    await makePublic(stranger)
    limits.publicMediaBytesPerSpace = 100
    expect((await upload({ as: stranger, body: bytes(60) })).status).toBe(201)
    h.clock.now += 365 * DAY
    expect(await errorOf(upload({ as: stranger, body: bytes(1) }))).toEqual([409, 'quota'])
    expect((await upload({ as: space, body: bytes(40) })).status).toBe(201)
  })

  it('gives a space the reserve and the larger quota once the operator marks it trusted, and takes them back', async () => {
    limits.mediaBytesTotal = 100
    limits.mediaBytesReserved = 40
    limits.publicMediaBytesPerSpace = 30
    await makePublic(space)
    expect((await upload({ body: bytes(30) })).status).toBe(201)
    expect(await errorOf(upload({ body: bytes(1) }))).toEqual([409, 'quota'])

    expect((await h.admin(`/admin/spaces/${space.id}/kind`, { kind: 'trusted' })).status).toBe(200)
    expect((await upload({ body: bytes(70) })).status).toBe(201)

    await makePublic(space)
    expect(await errorOf(upload({ body: bytes(1) }))).toEqual([409, 'quota'])
  })

  it('counts the room that the weekly sweep frees for the upload that triggers it', async () => {
    limits.mediaBytesPerSpace = 100
    const orphan = randomUUID()
    expect((await upload({ id: orphan, body: bytes(100) })).status).toBe(201)
    h.clock.now += WEEK
    expect(await errorOf(upload({ body: bytes(1) }))).toEqual([409, 'quota'])
    h.clock.now += 1
    const next = randomUUID()
    expect((await upload({ id: next, body: bytes(100) })).status).toBe(201)
    expect(await stored()).toEqual([next])
  })
})

describe('the sweep of media no record names', () => {
  it('runs over every space on any upload, and keeps what a live record of the space or of the uploader names', async () => {
    const other = await h.createSpace()
    const sync = (as: TestSpace['theo'], mutations: unknown[]) => as('POST', '/v1/records/sync', { body: { since: 0, mutations } })
    // Four records: the space's, Theo's own, Iris's own, and one of Theo's that is deleted again.
    await sync(space.theo, [put('shared'), put('own', { own: true }), put('tombstone', { own: true })])
    await sync(space.theo, [{ id: 'd', op: 'delete', collection: 'daily.posts', key: 'tombstone', own: true }])
    await sync(space.iris, [put('partners', { own: true })])
    // Theo uploads for each of their keys, and for a key no record has.
    const ids = { orphan: randomUUID(), shared: randomUUID(), own: randomUUID(), partners: randomUUID(), tombstone: randomUUID() }
    for (const [key, id] of Object.entries(ids)) expect((await upload({ id, query: `collection=daily.posts&key=${key}` })).status).toBe(201)

    // Exactly a week later everything is still there.
    h.clock.now += WEEK
    expect((await upload({ as: other })).status).toBe(201)
    expect(await stored()).toHaveLength(5)
    // One millisecond more, and an upload in another space sweeps this one: what stays is what
    // the space's record or the uploader's own live record names. The other member's record at
    // the same key does not name it, and neither does a tombstone.
    h.clock.now += 1
    expect((await upload({ as: other })).status).toBe(201)
    expect((await stored()).sort()).toEqual([ids.shared, ids.own].sort())
  })

  it('does not run when the upload is refused before it reaches the database', async () => {
    const orphan = randomUUID()
    expect((await upload({ id: orphan })).status).toBe(201)
    h.clock.now += WEEK + 1
    expect(await errorOf(upload({ type: 'image/png' }))).toEqual([415, 'unsupported_type'])
    expect(await stored()).toEqual([orphan])
    // A repeat of bytes that are there does reach it.
    expect((await upload({ id: orphan })).status).toBe(201)
  })
})

describe('GET and DELETE /v1/media/:id', () => {
  it('always answers with the whole body, and has no ETag to compare', async () => {
    const id = randomUUID()
    await upload({ id, type: 'image/heic', body: bytes(300, 9) })
    const response = await space.iris('GET', `/v1/media/${id.toUpperCase()}`, { headers: { range: 'bytes=0-9', 'if-none-match': '*' } })
    expect(response.status).toBe(200)
    expect(Object.fromEntries(response.headers)).toEqual({
      'cache-control': 'private, max-age=31536000, immutable',
      'content-length': '300',
      'content-type': 'image/heic',
    })
    expect(new Uint8Array(await response.arrayBuffer())).toEqual(bytes(300, 9))
  })

  it('returns bytes exactly, every byte value included', async () => {
    const id = randomUUID()
    const body = Uint8Array.from({ length: 1024 }, (_, i) => i % 256)
    await upload({ id, body })
    expect(new Uint8Array(await (await space.theo('GET', `/v1/media/${id}`)).arrayBuffer())).toEqual(body)
  })

  it('charges a delete one unit of the write budget, also when there was nothing to delete', async () => {
    limits.writeUnitsPerHour = 2
    const id = randomUUID()
    await upload({ id })
    const first = await space.theo('DELETE', `/v1/media/${id}`)
    expect(first.status).toBe(204)
    expect(await first.text()).toBe('')
    expect(first.headers.get('cache-control')).toBe('no-store')
    expect((await space.theo('DELETE', `/v1/media/${id}`)).status).toBe(204)
    expect(await spent(`writes:${space.id}`)).toBe(2)
    expect(await errorOf(space.theo('DELETE', `/v1/media/${id}`))).toEqual([429, 'rate_limited'])
    // An id that is not one is refused before it costs anything.
    expect(await errorOf(space.theo('DELETE', '/v1/media/not-a-uuid'))).toEqual([400, 'invalid_request'])
    expect(await spent(`writes:${space.id}`)).toBe(3)
  })

  it('goes with its uploader and with its space', async () => {
    const id = randomUUID()
    await upload({ id, member: iris })
    await h.db.query('delete from members where id = $1', [iris])
    expect(await stored()).toEqual([])
    await upload({ id })
    await h.db.query('delete from spaces where id = $1', [space.id])
    expect(await h.db.query('select 1 from media where id = $1', [id])).toEqual([])
  })
})

describe('storeMedia and loadMedia, the only two functions that touch the bytes', () => {
  const deps = () => ({ db: h.db, now: () => h.clock.now, fetch: h.google.fetch, background: () => {}, adminToken: 'unused' })
  const row = (id: string, gate: string | null = null) => ({ spaceId: space.id, id, owner: theo, collection: 'daily.posts', key: 'k', gate, contentType: 'image/jpeg' })

  it('store, and say what happened', async () => {
    limits.mediaBytesPerSpace = 30
    const id = randomUUID()
    expect(await storeMedia(deps(), row(id), bytes(20, 1))).toEqual({ status: 'stored', size: 20 })
    expect(await storeMedia(deps(), row(id), bytes(20, 1))).toEqual({ status: 'same', size: 20 })
    expect(await storeMedia(deps(), row(id), bytes(20, 2))).toEqual({ status: 'conflict' })
    expect(await storeMedia(deps(), row(randomUUID()), bytes(11))).toEqual({ status: 'quota' })
  })

  it('load what the member may see', async () => {
    const [open, gated] = [randomUUID(), randomUUID()]
    await storeMedia(deps(), row(open), bytes(5, 1))
    await storeMedia(deps(), row(gated, 'g'), bytes(5, 2))
    expect(await loadMedia(deps(), space.id, open, iris)).toEqual({ contentType: 'image/jpeg', bytes: bytes(5, 1) })
    expect(await loadMedia(deps(), space.id, gated, theo)).toEqual({ contentType: 'image/jpeg', bytes: bytes(5, 2) })
    expect(await loadMedia(deps(), space.id, gated, iris)).toBe('sealed')
    expect(await loadMedia(deps(), space.id, randomUUID(), iris)).toBeNull()
  })

  it('are the only place in src/ that reads or writes media.body', async () => {
    const { readdirSync, readFileSync } = await import('node:fs')
    const src = new URL('../src/', import.meta.url)
    const files = readdirSync(src, { recursive: true, encoding: 'utf8' }).filter((file) => file.endsWith('.ts'))
    // The column is written through decode(…, 'base64') and read through encode(body, 'base64').
    const touching = files.filter((file) => /'base64'\)|m\.body/.test(readFileSync(new URL(file, src), 'utf8')))
    expect(touching).toEqual(['routes/media.ts'])
  })
})
