import { afterEach, beforeAll, beforeEach, describe, expect, it } from 'vitest'
import type { Db, Statement } from '../src/db/db.js'
import { PUBLIC_MEDIA_LOCK, PUBLIC_RECORDS_LOCK, type WireRecord, limits, publicGrowthLockSql } from '../src/records/rules.js'
import { type Harness, type MemberCall, type TestSpace, createHarness } from './support/harness.js'

/**
 * POST /v1/records/sync where the conformance scenarios cannot reach: limits that need a number
 * lowered, the size of a body and of a page, what goes to the database, and two requests at once.
 * The rules themselves are in test/records-conformance.test.ts and test/records-rules.test.ts.
 */

interface Result {
  id: string
  status: 'applied' | 'unchanged' | 'conflict' | 'rejected'
  code?: string
  message?: string
  record?: WireRecord
}

interface Reply {
  cursor: number
  more: boolean
  reset: boolean
  minBuild: number
  now: number
  results: Result[]
  records: WireRecord[]
}

let h: Harness
let space: TestSpace
let theo: string
let iris: string

const original = { ...limits }

beforeAll(async () => {
  h = await createHarness()
})

beforeEach(async () => {
  space = await h.createSpace()
  ;[theo, iris] = space.memberIds as [string, string]
})

afterEach(() => {
  Object.assign(limits, original)
})

async function sync(as: MemberCall, body: unknown): Promise<Reply> {
  const response = await as('POST', '/v1/records/sync', { body })
  expect(response.status, await response.clone().text()).toBe(200)
  return (await response.json()) as Reply
}

async function errorOf(response: Promise<Response>): Promise<[number, string]> {
  const settled = await response
  const body = (await settled.json()) as { error: { code: string; message: string } }
  expect(body.error.message).toEqual(expect.any(String))
  return [settled.status, body.error.code]
}

/** A put of the space's record unless `extra` says otherwise. */
const put = (id: string, key: string, value: object, extra: object = {}) => ({ id, op: 'put', collection: 'grocery.items', key, value, ...extra })
const remove = (id: string, key: string, extra: object = {}) => ({ id, op: 'delete', collection: 'grocery.items', key, ...extra })

/** Pulls everything from 0, following `more`. */
async function everything(as: MemberCall, limit?: number): Promise<WireRecord[]> {
  const records: WireRecord[] = []
  let since = 0
  for (;;) {
    const page = await sync(as, { since, ...(limit !== undefined && { limit }) })
    records.push(...page.records)
    since = page.cursor
    if (!page.more) return records
  }
}

const counter = async () => Number((await h.db.query('select seq from spaces where id = $1', [space.id]))[0]?.seq)
const spent = async (bucket: string) => Number((await h.db.query('select coalesce(sum(count), 0) as n from rate_limits where bucket = $1', [bucket]))[0]?.n)

describe('the request as a whole', () => {
  it('answers a pull of a new space with every field, and is never cached', async () => {
    const response = await space.theo('POST', '/v1/records/sync', { body: { since: 0 } })
    expect(response.status).toBe(200)
    expect(response.headers.get('cache-control')).toBe('no-store')
    expect(await response.json()).toEqual({ cursor: 0, more: false, reset: false, minBuild: 0, now: h.clock.now, results: [], records: [] })
  })

  it('does not let a refusal be cached either', async () => {
    const refused = [
      await h.call('POST', '/v1/records/sync', { body: { since: 0 } }),
      await h.call('POST', '/v1/records/sync', { headers: { authorization: `Bearer ${space.invite}` }, body: { since: 0 } }),
      await space.theo('POST', '/v1/records/sync', { body: {} }),
    ]
    expect(refused.map((response) => response.status)).toEqual([401, 403, 400])
    for (const response of refused) expect(response.headers.get('cache-control')).toBe('no-store')
  })

  it('reads the body as JSON whatever its Content-Type says', async () => {
    const response = await space.theo('POST', '/v1/records/sync', {
      headers: { 'content-type': 'text/plain' },
      body: { since: 0, mutations: [put('m1', 'k1', { v: 1 })] },
    })
    expect(response.status).toBe(200)
    expect(((await response.json()) as Reply).results).toMatchObject([{ id: 'm1', status: 'applied' }])
  })

  it('refuses a body that is not JSON, or empty', async () => {
    const send = (body?: string) =>
      h.request('/v1/records/sync', {
        method: 'POST',
        headers: { authorization: `Bearer ${space.invite}`, 'x-member': theo, 'content-type': 'application/json' },
        ...(body !== undefined && { body }),
      })
    expect(await errorOf(send('{"since":0'))).toEqual([400, 'invalid_request'])
    expect(await errorOf(send(''))).toEqual([400, 'invalid_request'])
    expect(await errorOf(send())).toEqual([400, 'invalid_request'])
    expect(await errorOf(send('null'))).toEqual([400, 'invalid_request'])
  })

  it('reads a whole number spelled with a fraction or an exponent as that integer', async () => {
    const response = await h.request('/v1/records/sync', {
      method: 'POST',
      headers: { authorization: `Bearer ${space.invite}`, 'x-member': theo },
      body: '{"since":0.0,"limit":5e1}',
    })
    expect(response.status).toBe(200)
  })

  it('takes a body of exactly 4,000,000 bytes and refuses one byte more', async () => {
    const send = (bytes: number, headers: Record<string, string> = {}) => {
      const json = '{"since":0}'
      return h.request('/v1/records/sync', {
        method: 'POST',
        headers: { authorization: `Bearer ${space.invite}`, 'x-member': theo, ...headers },
        // White space after the object is still JSON.
        body: json + ' '.repeat(bytes - json.length),
      })
    }
    expect((await send(4_000_000)).status).toBe(200)
    expect(await errorOf(send(4_000_001))).toEqual([413, 'too_large'])
    // A length the client declares is enough to refuse it.
    expect(await errorOf(send(11, { 'content-length': '4000001' }))).toEqual([413, 'too_large'])
  })

  it('checks the size before the envelope, and the envelope before the budget', async () => {
    limits.syncBodyBytes = 300
    limits.writeUnitsPerHour = 2
    const long = { since: 'not a cursor', padding: 'x'.repeat(300) }
    expect(await errorOf(space.theo('POST', '/v1/records/sync', { body: long }))).toEqual([413, 'too_large'])
    // A request refused for its envelope costs nothing, however many mutations it lists.
    const twice = { since: 0, mutations: [put('m1', 'a', {}), put('m1', 'b', {})] }
    for (let attempt = 0; attempt < 3; attempt++) {
      expect(await errorOf(space.theo('POST', '/v1/records/sync', { body: twice }))).toEqual([400, 'invalid_request'])
    }
    expect(await spent(`writes:${space.id}`)).toBe(0)
    expect((await sync(space.theo, { since: 0, mutations: [put('m1', 'a', {})] })).results[0]?.status).toBe('applied')
  })

  it('sends minBuild from its settings with every reply', async () => {
    const strict = await createHarness({ minBuild: 202612200512 })
    const couple = await strict.createSpace()
    const response = await couple.theo('POST', '/v1/records/sync', { body: { since: 0 } })
    expect(await response.json()).toMatchObject({ minBuild: 202612200512 })
  })

  it('never puts null in a reply, except inside a value, where it is kept', async () => {
    const value = { v: 1, nothing: null, list: [null, { deep: null }] }
    await sync(space.theo, {
      since: 0,
      mutations: [
        // Something before the cursor, so that the pull below is not one from 0 (which leaves tombstones out).
        put('m0', 'before', { v: 1 }),
        put('m1', 'plain', value),
        put('m2', 'gone', { v: 1 }),
        remove('m3', 'gone'),
        put('m4', 'sealed', { v: 1 }, { own: true, gate: 'g', notify: { title: 't', body: 'b', link: 'l' } }),
      ],
    })
    const since = 1
    for (const reply of [await sync(space.theo, { since }), await sync(space.iris, { since })]) {
      expect(reply.records).toHaveLength(3)
      for (const record of reply.records) {
        const { value: kept, ...rest } = record
        expect(JSON.stringify(rest)).not.toContain('null')
        if (record.key === 'plain') expect(kept).toEqual(value)
      }
    }
    const [, tombstone, sealed] = (await sync(space.iris, { since })).records
    expect(Object.keys(tombstone!).sort()).toEqual(['at', 'by', 'collection', 'deleted', 'key', 'once', 'owner', 'sealed', 'seq'])
    expect(Object.keys(sealed!).sort()).toEqual(['at', 'by', 'collection', 'deleted', 'gate', 'key', 'notify', 'once', 'owner', 'sealed', 'seq'])
  })
})

describe('the write budget', () => {
  it('charges two units for every mutation of the list, also the ones that change nothing', async () => {
    const bucket = `writes:${space.id}`
    await sync(space.theo, { since: 0 })
    expect(await spent(bucket)).toBe(0)
    await sync(space.theo, { since: 0, mutations: [put('m1', 'k1', { v: 1 })] })
    expect(await spent(bucket)).toBe(2)
    const reply = await sync(space.iris, {
      since: 0,
      mutations: [put('m1', 'k1', { v: 1 }), remove('m2', 'never-there'), { id: 'm3', op: 'nonsense' }, put('m4', 'k2', { v: 1 }, { age: -1 }), { id: 'm5' }],
    })
    // The last one has no op at all: it is still one of the list, and still costs two.
    expect(reply.results.map((result) => result.status)).toEqual(['unchanged', 'unchanged', 'rejected', 'rejected', 'rejected'])
    expect(await spent(bucket)).toBe(12)
  })

  it('refuses the whole request once the budget is spent, applies none of it, and keeps the units', async () => {
    limits.writeUnitsPerHour = 10
    const bucket = `writes:${space.id}`
    const five = (prefix: string) => Array.from({ length: 5 }, (_, i) => put(`m${i}`, `${prefix}${i}`, { v: 1 }))
    expect((await sync(space.theo, { since: 0, mutations: five('a') })).results.every((result) => result.status === 'applied')).toBe(true)
    expect(await spent(bucket)).toBe(10)

    // Three mutations would take it to 16: none of them is applied, not even the first.
    expect(await errorOf(space.iris('POST', '/v1/records/sync', { body: { since: 0, mutations: five('b').slice(0, 3) } }))).toEqual([429, 'rate_limited'])
    expect(await spent(bucket)).toBe(16)
    expect(await counter()).toBe(5)
    expect((await everything(space.iris)).map((record) => record.key)).toEqual(['a0', 'a1', 'a2', 'a3', 'a4'])

    // A pull costs nothing and is never refused; the next clock hour starts a new budget.
    expect((await sync(space.iris, { since: 5 })).records).toEqual([])
    h.clock.now += 60 * 60 * 1000
    expect((await sync(space.iris, { since: 5, mutations: five('b').slice(0, 1) })).results[0]?.status).toBe('applied')
  })

  it('is one budget with the photo feed: a like spends from it too', async () => {
    limits.writeUnitsPerHour = 3
    expect((await space.theo('PUT', '/v1/likes/photo-a')).status).toBe(200)
    expect((await sync(space.theo, { since: 0, mutations: [put('m1', 'k1', { v: 1 })] })).results[0]?.status).toBe('applied')
    expect(await spent(`writes:${space.id}`)).toBe(3)
    expect(await errorOf(space.theo('POST', '/v1/records/sync', { body: { since: 0, mutations: [put('m1', 'k2', { v: 1 })] } }))).toEqual([429, 'rate_limited'])
  })

  it('is counted per space', async () => {
    limits.writeUnitsPerHour = 2
    const other = await h.createSpace()
    await sync(space.theo, { since: 0, mutations: [put('m1', 'k1', { v: 1 })] })
    expect((await sync(other.theo, { since: 0, mutations: [put('m1', 'k1', { v: 1 })] })).results[0]?.status).toBe('applied')
  })
})

describe('the quotas of record bytes', () => {
  const statuses = (reply: Reply) => reply.results.map((result) => (result.status === 'rejected' ? `${result.status}:${result.code}` : result.status))
  /** A value whose stored text, `{"s": "xx…"}`, is `bytes` long. */
  const sized = (bytes: number) => ({ s: 'x'.repeat(bytes - 9) })
  const held = async (id = space.id) => Number((await h.db.query('select record_bytes from spaces where id = $1', [id]))[0]?.record_bytes)
  /** What the live records of the space really take, measured the way the counter measures. */
  const measured = async (id = space.id) =>
    Number(
      (
        await h.db.query(
          `select coalesce(sum(octet_length(value::text) + coalesce(octet_length(notify::text), 0)), 0) as n
           from records where space_id = $1 and not deleted`,
          [id],
        )
      )[0]?.n,
    )

  beforeEach(async () => {
    // The quota over all spaces counts every space of this file.
    await h.db.query('update spaces set record_bytes = 0')
  })

  it('rejects the put that would take the space over its bytes, and still takes one that shrinks', async () => {
    limits.recordBytesPerSpace = 100
    expect(statuses(await sync(space.theo, { since: 0, mutations: [put('m1', 'a', sized(60)), put('m2', 'b', sized(41)), put('m3', 'b', sized(40))] }))).toEqual([
      'applied',
      'rejected:quota',
      'applied',
    ])
    expect(await held()).toBe(100)
    // Growing a record that is there counts only what it grows by; shrinking is always taken.
    const grown = await sync(space.iris, { since: 0, mutations: [put('m1', 'a', sized(61)), put('m2', 'a', sized(50)), put('m3', 'c', sized(10))] })
    expect(statuses(grown)).toEqual(['rejected:quota', 'applied', 'applied'])
    expect(grown.results[0]).toEqual({ id: 'm1', status: 'rejected', code: 'quota', message: expect.any(String) })
    expect(await held()).toBe(100)
    // A delete gives its bytes back, and sending what is there again costs nothing.
    expect(statuses(await sync(space.theo, { since: 0, mutations: [remove('m1', 'b'), put('m2', 'c', sized(10)), put('m3', 'd', sized(40))] }))).toEqual([
      'applied',
      'unchanged',
      'applied',
    ])
    expect(await held()).toBe(100)
    expect(await measured()).toBe(100)
  })

  it('counts a notify, and a record brought back from a tombstone, with the rest', async () => {
    limits.recordBytesPerSpace = 1000
    const notify = { title: 'Daily', body: 'Iris posted', link: 'pond://daily' }
    await sync(space.theo, { since: 0, mutations: [put('m1', 'a', sized(30), { notify }), put('m2', 'b', sized(20)), remove('m3', 'b')] })
    await sync(space.theo, { since: 0, mutations: [put('m1', 'b', sized(25)), put('m2', 'a', sized(30))] })
    expect(await held()).toBe(await measured())
    expect(await held()).toBeGreaterThan(55)
  })

  // The source is public: a stranger can make a space and fill it. What strangers write may not
  // take the room of the couples who were here first, however long they wait.
  it('lets public spaces together fill the room over all spaces only up to the reserve, for good, and each only its own smaller quota', async () => {
    limits.recordBytesTotal = 100
    limits.recordBytesReserved = 40
    limits.publicRecordBytesPerSpace = 50
    limits.recordBytesPerSpace = 100
    const trusted = space
    const first = await h.createSpace()
    const second = await h.createSpace()
    await h.db.query("update spaces set kind = 'public' where id = any($1::uuid[])", [[first.id, second.id]])

    expect(statuses(await sync(first.theo, { since: 0, mutations: [put('m1', 'a', sized(50)), put('m2', 'b', sized(10))] }))).toEqual([
      'applied',
      'rejected:quota',
    ])
    expect(statuses(await sync(second.theo, { since: 0, mutations: [put('m1', 'a', sized(10)), put('m2', 'b', sized(10))] }))).toEqual([
      'applied',
      'rejected:quota',
    ])
    h.clock.now += 365 * 24 * 60 * 60 * 1000
    expect(statuses(await sync(second.theo, { since: 0, mutations: [put('m1', 'b', sized(10))] }))).toEqual(['rejected:quota'])
    // The trusted couple has the reserve, past what one public space may hold.
    expect(statuses(await sync(trusted.theo, { since: 0, mutations: [put('m1', 'a', sized(40)), put('m2', 'b', sized(10))] }))).toEqual([
      'applied',
      'rejected:quota',
    ])
    // Room a stranger gives back is room for everyone.
    expect(statuses(await sync(first.theo, { since: 0, mutations: [remove('m1', 'a')] }))).toEqual(['applied'])
    expect(statuses(await sync(trusted.theo, { since: 0, mutations: [put('m1', 'b', sized(10))] }))).toEqual(['applied'])
  })

  // The column came after the first records: what they hold was never counted, and taking them
  // away must not make room that a space never had, nor fail.
  it('never counts below nothing for records written before the count began', async () => {
    limits.recordBytesPerSpace = 100
    await h.db.query(
      `insert into records (space_id, collection, owner, key, value, edited_at, edited_by, seq)
       values ($1, 'grocery.items', '', 'old', $2::jsonb, 0, $3, 0)`,
      [space.id, JSON.stringify(sized(500)), theo],
    )
    expect(statuses(await sync(space.theo, { since: 0, mutations: [put('m1', 'old', sized(20))] }))).toEqual(['applied'])
    expect(await held()).toBe(0)
    expect(statuses(await sync(space.theo, { since: 0, mutations: [remove('m1', 'old'), put('m2', 'new', sized(100))] }))).toEqual(['applied', 'applied'])
    expect(await held()).toBe(100)
  })
})

describe('the quota of live records', () => {
  beforeEach(() => {
    limits.liveRecords = 3
  })

  const statuses = (reply: Reply) => reply.results.map((result) => (result.status === 'rejected' ? `${result.status}:${result.code}` : result.status))

  it('rejects the record that would be one too many, and only that', async () => {
    const reply = await sync(space.theo, {
      since: 0,
      mutations: [put('m1', 'a', { v: 1 }), put('m2', 'b', { v: 1 }, { own: true }), put('m3', 'c', { v: 1 }), put('m4', 'd', { v: 1 }), put('m5', 'a', { v: 2 })],
    })
    expect(statuses(reply)).toEqual(['applied', 'applied', 'applied', 'rejected:quota', 'applied'])
    expect(reply.results[3]).toEqual({ id: 'm4', status: 'rejected', code: 'quota', message: expect.any(String) })
    // The counter moved once per applied mutation and not for the rejected one.
    expect(reply.cursor).toBe(4)
    // The other member's writes count against the same space.
    expect(statuses(await sync(space.iris, { since: 0, mutations: [put('m1', 'e', { v: 1 }, { own: true })] }))).toEqual(['rejected:quota'])
  })

  it('does not count tombstones, and lets a delete make room', async () => {
    await sync(space.theo, { since: 0, mutations: [put('m1', 'a', { v: 1 }), put('m2', 'b', { v: 1 }), put('m3', 'c', { v: 1 })] })
    const reply = await sync(space.theo, { since: 0, mutations: [put('m1', 'd', { v: 1 }), remove('m2', 'a'), put('m3', 'd', { v: 1 })] })
    expect(statuses(reply)).toEqual(['rejected:quota', 'applied', 'applied'])
  })

  it('rejects bringing a deleted record back when the space is full, and allows it when it is not', async () => {
    await sync(space.theo, { since: 0, mutations: [put('m1', 'a', { v: 1 }), remove('m2', 'a'), put('m3', 'b', { v: 1 }), put('m4', 'c', { v: 1 }), put('m5', 'd', { v: 1 })] })
    expect(statuses(await sync(space.theo, { since: 0, mutations: [put('m1', 'a', { v: 2 })] }))).toEqual(['rejected:quota'])
    expect(statuses(await sync(space.theo, { since: 0, mutations: [remove('m1', 'b'), put('m2', 'a', { v: 2 })] }))).toEqual(['applied', 'applied'])
  })

  it('still takes a repeat, a conflict and a delete when the space is full', async () => {
    await sync(space.theo, { since: 0, mutations: [put('m1', 'a', { v: 1 }), put('m2', 'b', { v: 1 }, { once: true }), put('m3', 'c', { v: 1 })] })
    const reply = await sync(space.iris, { since: 0, mutations: [put('m1', 'a', { v: 1 }), put('m2', 'b', { v: 2 }, { once: true }), put('m3', 'c', { v: 3 }), remove('m4', 'c')] })
    expect(statuses(reply)).toEqual(['unchanged', 'conflict', 'applied', 'applied'])
  })
})

describe('a page of the delta', () => {
  it('stops before the values pass 1,000,000 bytes, and the next pages bring the rest', async () => {
    // Twenty values of about 60 KB: 1.2 MB in all.
    const text = 'a'.repeat(60_000)
    for (let batch = 0; batch < 2; batch++) {
      await sync(space.theo, { since: 0, limit: 1, mutations: Array.from({ length: 10 }, (_, i) => put(`m${i}`, `k${batch}${i}`, { text })) })
    }
    const response = await space.iris('POST', '/v1/records/sync', { body: { since: 0 } })
    const first = (await response.clone().json()) as Reply
    // Sixteen values are under the budget, so the seventeenth is still sent; the eighteenth is not.
    expect(first.records).toHaveLength(17)
    expect(first.more).toBe(true)
    expect(first.cursor).toBe(17)
    // Far below what the host allows a reply to be.
    expect((await response.arrayBuffer()).byteLength).toBeLessThan(1_100_000)

    const second = await sync(space.iris, { since: first.cursor })
    expect(second.records.map((record) => record.seq)).toEqual([18, 19, 20])
    expect(second).toMatchObject({ more: false, cursor: 20 })
  })

  it('always sends the first record, counts a value as Postgres prints it, and counts nothing for sealed records and tombstones', async () => {
    limits.pageBytes = 100
    // As Postgres prints it, {"t": "aaa…"} with 40 letters is 49 bytes.
    const value = { t: 'a'.repeat(40) }
    await sync(space.theo, {
      since: 0,
      mutations: [
        put('m1', 'huge', { t: 'a'.repeat(5000) }),
        put('m2', 'sealed', { t: 'a'.repeat(5000) }, { own: true, gate: 'g' }),
        put('m3', 'gone', { v: 1 }),
        remove('m4', 'gone'),
        put('m5', 'a', value),
        put('m6', 'b', value),
        put('m7', 'c', value),
        put('m8', 'd', value),
      ],
    })
    // From 0: the first record alone is over the budget, and is sent alone.
    const first = await sync(space.iris, { since: 0 })
    expect(first.records.map((record) => record.key)).toEqual(['huge'])
    expect(first).toMatchObject({ more: true, cursor: 1 })
    // Then: the sealed record and the tombstone weigh nothing, 49 + 49 is still under 100, so the
    // third value is sent as well, and the fourth is not.
    const second = await sync(space.iris, { since: 1 })
    expect(second.records.map((record) => record.key)).toEqual(['sealed', 'gone', 'a', 'b', 'c'])
    expect(second).toMatchObject({ more: true, cursor: 7 })
    const third = await sync(space.iris, { since: 7 })
    expect(third.records.map((record) => record.key)).toEqual(['d'])
    expect(third).toMatchObject({ more: false, cursor: 8 })
    // For its owner the gated record is not sealed: its 5 KB are sent, and they close the page.
    expect((await sync(space.theo, { since: 1 })).records.map((record) => record.key)).toEqual(['sealed'])
  })

  it('orders records of one seq by collection, owner and key as bytes, not as a dictionary would', async () => {
    // Capitals sort before an underscore and small letters in bytes; a dictionary says otherwise.
    const keys = ['a', 'B', '_', '0', 'b', 'A']
    await sync(space.theo, {
      since: 0,
      mutations: keys.map((key, i) => ({ id: `m${i}`, op: 'put', collection: 'questions.answers', key, own: true, gate: 'g', value: { v: 1 } })),
    })
    // Iris's post under the gate sends all of Theo's again with one seq.
    const reply = await sync(space.iris, {
      since: 6,
      limit: 1,
      mutations: [{ id: 'm1', op: 'put', collection: 'questions.answers', key: 'mine', own: true, gate: 'g', value: { v: 1 } }],
    })
    const [first, second] = [theo, iris].sort()
    const expected = [...['0', 'A', 'B', '_', 'a', 'b'].map((key) => [theo, key]), [iris, 'mine']].sort((x, y) =>
      x[0] === y[0] ? 0 : x[0] === first ? -1 : 1,
    )
    expect(second).not.toBe(first)
    expect(reply.records.map((record) => [record.owner, record.key])).toEqual(expected)
    expect(new Set(reply.records.map((record) => record.seq))).toEqual(new Set([7]))
    // One seq is never split, whatever the limit says.
    expect(reply).toMatchObject({ more: false, cursor: 7 })
  })
})

describe('the turn public spaces take at their pool', () => {
  /**
   * A harness that also reads, at the end of every transaction (so while its locks are still
   * held), which advisory locks the transaction holds.
   */
  async function probed() {
    const held: number[][] = []
    const sent: Statement[][] = []
    const probe = await createHarness({
      wrapDb: (db) => ({
        query: db.query,
        transaction: async (statements) => {
          sent.push([...statements])
          const rows = await db.transaction([
            ...statements,
            { sql: "select objid::int as key from pg_locks where locktype = 'advisory' and pid = pg_backend_pid() order by objid" },
          ])
          held.push((rows.pop() ?? []).map((row) => Number(row.key)))
          return rows
        },
      }),
    })
    return { probe, held, sent }
  }

  // Two public spaces growing at once each read the pool from their own snapshot, saw room, and
  // filled the reserve between them. The lock, taken by a statement before the ones that read the
  // pool, makes the second wait until the first has committed; then it reads what the first wrote.
  it('holds a public space growing to one writer at a time, and never makes a trusted couple wait', async () => {
    const { probe, held, sent } = await probed()
    const stranger = await probe.createSpace()
    const couple = await probe.createSpace()
    await probe.db.query("update spaces set kind = 'public' where id = $1", [stranger.id])
    const body = { since: 0, mutations: [put('m1', 'k1', { v: 1 })] }

    held.length = 0
    expect((await stranger.theo('POST', '/v1/records/sync', { body })).status).toBe(200)
    expect(held.at(-1)).toEqual([PUBLIC_RECORDS_LOCK])
    held.length = 0
    expect((await couple.theo('POST', '/v1/records/sync', { body })).status).toBe(200)
    expect(held.at(-1)).toEqual([])
    // A request that cannot grow the space (no put) takes no turn either.
    held.length = 0
    expect((await stranger.theo('POST', '/v1/records/sync', { body: { since: 0, mutations: [remove('m1', 'k1')] } })).status).toBe(200)
    expect(held.at(-1)).toEqual([])

    const upload = (as: TestSpace) =>
      probe.request(`/v1/media/${crypto.randomUUID()}?collection=daily.posts&key=k`, {
        method: 'PUT',
        headers: { authorization: `Bearer ${as.invite}`, 'x-member': as.memberIds[0]!, 'content-type': 'image/jpeg' },
        body: new Uint8Array(10),
      })
    held.length = 0
    expect((await upload(stranger)).status).toBe(201)
    expect(held.at(-1)).toEqual([PUBLIC_MEDIA_LOCK])
    // The turn comes first, before the statement that reads the pool and stores.
    const stored = sent.at(-1)!
    expect(stored.slice(0, 2)).toEqual(publicGrowthLockSql(PUBLIC_MEDIA_LOCK).map((sql) => ({ sql, params: [stranger.id] })))
    expect(stored.findIndex((statement) => statement.sql.includes('insert into media'))).toBeGreaterThan(1)
    held.length = 0
    expect((await upload(couple)).status).toBe(201)
    expect(held.at(-1)).toEqual([])
  })

  it('takes the turn in statements of their own, after the space\'s own lock and before anything reads the pool', () => {
    const [wait, lock] = publicGrowthLockSql(PUBLIC_RECORDS_LOCK) as [string, string]
    expect(wait).toContain("set_config('lock_timeout'")
    expect(lock).toContain(`pg_advisory_xact_lock(${PUBLIC_RECORDS_LOCK})`)
    for (const sql of [wait, lock]) expect(sql).not.toContain('record_bytes')
    expect(publicGrowthLockSql(PUBLIC_MEDIA_LOCK)[1]).toContain(`pg_advisory_xact_lock(${PUBLIC_MEDIA_LOCK})`)
    expect(PUBLIC_MEDIA_LOCK).not.toBe(PUBLIC_RECORDS_LOCK)
  })
})

describe('what goes to the database', () => {
  interface Sent {
    queries: string[]
    transactions: Statement[][]
  }

  /** The harness with a tap between the app and Postgres. */
  async function tapped(disturb?: (statements: readonly Statement[], db: Db) => Promise<readonly Statement[]>) {
    const sent: Sent = { queries: [], transactions: [] }
    const tap = await createHarness({
      wrapDb: (db) => ({
        query: (sql, params) => {
          sent.queries.push(sql)
          return db.query(sql, params)
        },
        transaction: async (statements) => {
          sent.transactions.push([...statements])
          return db.transaction(disturb ? await disturb(statements, db) : statements)
        },
      }),
    })
    const couple = await tap.createSpace()
    sent.queries.length = 0
    sent.transactions.length = 0
    return { tap, couple, sent }
  }

  const isSync = (statements: readonly Statement[]) => statements.at(-1)?.sql.includes('json_agg') === true

  it('answers a plain pull with one statement, and takes no lock', async () => {
    const { couple, sent } = await tapped()
    const response = await couple.theo('POST', '/v1/records/sync', { body: { since: 0 } })
    expect(response.status).toBe(200)
    // Besides the credential check, the whole request is the delta.
    expect(sent.queries).toHaveLength(1)
    expect(sent.transactions).toHaveLength(1)
    expect(sent.transactions[0]).toHaveLength(1)
    expect(sent.transactions[0]![0]!.sql).not.toContain('for no key update')
  })

  it('applies a request with mutations in one transaction: the lock, each mutation in order, the delta', async () => {
    const { couple, sent } = await tapped()
    const response = await couple.theo('POST', '/v1/records/sync', {
      body: { since: 0, mutations: [put('m1', 'k1', { v: 1 }), { id: 'm2', op: 'nonsense' }, remove('m3', 'k1'), put('m4', 'k2', { v: 1 })] },
    })
    expect(response.status).toBe(200)
    // The credential, then the budget, then one round trip for everything else.
    expect(sent.queries).toHaveLength(1)
    expect(sent.transactions).toHaveLength(2)
    const [budget, work] = sent.transactions as [Statement[], Statement[]]
    expect(budget[0]!.sql).toContain('rate_limits')
    // The mutation that failed its own checks never reaches the database.
    expect(work).toHaveLength(7)
    expect(work[0]!.sql).toContain('for no key update')
    // A request with a put waits its turn at the public pool when its space is public.
    expect(work.slice(1, 3)).toEqual(publicGrowthLockSql(PUBLIC_RECORDS_LOCK).map((sql) => ({ sql, params: [couple.id] })))
    expect(work.slice(3, 6).map((statement) => (statement.sql.includes('insert into records') ? 'put' : 'delete'))).toEqual(['put', 'delete', 'put'])
    expect(work.slice(3, 6).map((statement) => statement.params?.[3])).toEqual(['k1', 'k1', 'k2'])
    expect(isSync(work)).toBe(true)
  })

  it('takes the lock even when every mutation failed its own checks, so the reset is still decided before', async () => {
    const { couple, sent } = await tapped()
    const response = await couple.theo('POST', '/v1/records/sync', { body: { since: 5, mutations: [{ id: 'm1', op: 'nonsense' }] } })
    expect(await response.json()).toMatchObject({ reset: true, cursor: 0, results: [{ id: 'm1', status: 'rejected', code: 'invalid' }] })
    expect(sent.transactions.at(-1)?.map((statement) => statement.sql.includes('for no key update'))).toEqual([true, false])
  })

  it('applies all of a request or none of it', async () => {
    let fail = true
    const { couple } = await tapped(async (statements) =>
      // The last mutation of the request fails in the database, after two others were applied.
      isSync(statements) && fail ? [...statements.slice(0, -1), { sql: 'select 1 / 0' }, ...statements.slice(-1)] : statements,
    )
    const body = { since: 0, mutations: [put('m1', 'k1', { v: 1 }), put('m2', 'k2', { v: 1 })] }
    const failed = await couple.theo('POST', '/v1/records/sync', { body })
    expect(failed.status).toBe(500)
    expect(await failed.json()).toMatchObject({ error: { code: 'internal' } })

    fail = false
    const pulled = (await (await couple.iris('POST', '/v1/records/sync', { body: { since: 0 } })).json()) as Reply
    expect(pulled).toMatchObject({ cursor: 0, records: [] })
    // The phone sends the same request again, and now all of it is applied.
    const again = (await (await couple.theo('POST', '/v1/records/sync', { body })).json()) as Reply
    expect(again.results.map((result) => [result.status, result.record?.seq])).toEqual([['applied', 1], ['applied', 2]])
  })

  it('answers 401 when the space was deleted after the credential was checked', async () => {
    const { couple } = await tapped(async (statements, db) => {
      if (isSync(statements)) await db.query('delete from spaces where id = $1', [couple.id])
      return statements
    })
    for (const body of [{ since: 0 }, { since: 0, mutations: [put('m1', 'k1', { v: 1 })] }]) {
      const response = await couple.theo('POST', '/v1/records/sync', { body })
      // The first request deletes the space under itself; the second finds no credential at all.
      expect(response.status).toBe(401)
      expect(await response.json()).toMatchObject({ error: { code: 'unauthorized' } })
    }
  })
})

/**
 * Two phones sending at the same moment. PGlite has one connection, so the two transactions run
 * one after the other in the order they reach it: that is the same order the lock on the space
 * row gives on a real Postgres, where they would otherwise overlap. What cannot be shown here is
 * the lock itself doing the waiting.
 */
describe('two requests at once', () => {
  /** Both members send at once; `first` says whose request is started first. */
  async function together(first: 'theo' | 'iris', bodies: { theo: unknown; iris: unknown }) {
    const send = (who: 'theo' | 'iris') => sync(space[who], bodies[who])
    const second = first === 'theo' ? 'iris' : 'theo'
    const [a, b] = await Promise.all([send(first), send(second)])
    return { [first]: a, [second]: b } as Record<'theo' | 'iris', Reply>
  }

  describe.each(['theo', 'iris'] as const)('when %s is first to arrive', (first) => {
    const second = first === 'theo' ? 'iris' : 'theo'

    it('two members writing the same shared key both land, one after the other, and the later one stays', async () => {
      const replies = await together(first, {
        theo: { since: 0, mutations: [put('m1', 'milk', { v: 1, by: 'theo' })] },
        iris: { since: 0, mutations: [put('m1', 'milk', { v: 1, by: 'iris' })] },
      })
      // The same millisecond is a tie, and a tie goes to the later arrival: both are applied.
      expect(replies[first].results[0]).toMatchObject({ status: 'applied', record: { seq: 1, value: { by: first } } })
      expect(replies[second].results[0]).toMatchObject({ status: 'applied', record: { seq: 2, value: { by: second } } })
      expect(await counter()).toBe(2)
      // Whatever each saw in its own reply, both phones end with the same record.
      for (const as of [space.theo, space.iris]) {
        expect(await everything(as)).toMatchObject([{ key: 'milk', owner: '', seq: 2, value: { by: second }, by: second === 'theo' ? theo : iris }])
      }
    })

    it('the edit made earlier loses whichever request arrives first', async () => {
      // Theo typed his a minute ago; Iris typed hers just now.
      const replies = await together(first, {
        theo: { since: 0, mutations: [put('m1', 'milk', { v: 1, by: 'theo' }, { age: 60_000 })] },
        iris: { since: 0, mutations: [put('m1', 'milk', { v: 1, by: 'iris' })] },
      })
      expect(replies.iris.results[0]?.status).toBe('applied')
      // Arriving second, Theo's older edit is refused; arriving first, it is applied and then replaced.
      expect(replies.theo.results[0]?.status).toBe(first === 'theo' ? 'applied' : 'conflict')
      for (const as of [space.theo, space.iris]) {
        expect(await everything(as)).toMatchObject([{ key: 'milk', value: { by: 'iris' }, by: iris, at: h.clock.now }])
      }
      // A refused write takes no seq.
      expect(await counter()).toBe(first === 'theo' ? 2 : 1)
    })

    it('two members picking the day\'s question: one is stored, and both are told which', async () => {
      const day = (question: string) => ({ id: 'm1', op: 'put', collection: 'questions.days', key: '2026-12-20', once: true, value: { v: 1, question } })
      const replies = await together(first, {
        theo: { since: 0, mutations: [day('theo')] },
        iris: { since: 0, mutations: [day('iris')] },
      })
      expect(replies[first].results[0]).toMatchObject({ status: 'applied', record: { value: { question: first } } })
      expect(replies[second].results[0]).toMatchObject({ status: 'conflict', record: { value: { question: first }, seq: 1 } })
      expect(await counter()).toBe(1)
    })

    it('both posting a sealed pair: nobody reads the other before their own is in, and both end with both', async () => {
      const answer = (text: string) => ({ id: 'm1', op: 'put', collection: 'questions.answers', key: '2026-12-20', own: true, gate: '2026-12-20', value: { v: 1, text } })
      const replies = await together(first, {
        theo: { since: 0, mutations: [answer('theo')] },
        iris: { since: 0, mutations: [answer('iris')] },
      })
      const ids = { theo, iris }
      // Whoever arrived first saw only their own record: the other's did not exist yet.
      expect(replies[first].results[0]).toMatchObject({ status: 'applied', record: { seq: 1 } })
      expect(replies[first].records).toMatchObject([{ owner: ids[first], sealed: false, value: { text: first }, seq: 1 }])
      // The second post opened the gate: its own reply carries both in full, with one seq.
      expect(replies[second].results[0]).toMatchObject({ status: 'applied', record: { seq: 2 } })
      const both = [
        { owner: theo, sealed: false, value: { text: 'theo' }, seq: 2 },
        { owner: iris, sealed: false, value: { text: 'iris' }, seq: 2 },
      ].sort((x, y) => (x.owner < y.owner ? -1 : 1))
      expect(replies[second].records).toMatchObject(both)
      // The first phone's next pull, from the cursor its reply gave, brings both as well.
      expect(replies[first].cursor).toBe(1)
      expect((await sync(space[first], { since: 1 })).records).toMatchObject(both)
      expect(await counter()).toBe(2)
    })
  })

  it('many requests at once still hand out one seq each, with no gap and none twice', async () => {
    const replies = await Promise.all(
      Array.from({ length: 12 }, (_, i) =>
        sync(i % 2 === 0 ? space.theo : space.iris, { since: 0, mutations: [put('m1', `k${i}`, { v: i }), put('m2', 'shared', { v: i })] }),
      ),
    )
    const seqs = replies.flatMap((reply) => reply.results.map((result) => result.record!.seq)).sort((a, b) => a - b)
    expect(seqs).toEqual(Array.from({ length: 24 }, (_, i) => i + 1))
    expect(await counter()).toBe(24)
    // A cursor never skips a row: reading on from each reply's cursor reaches the same end.
    for (const reply of replies) {
      const rest = await sync(space.theo, { since: reply.cursor })
      expect(rest.cursor).toBe(24)
      for (const record of rest.records) expect(record.seq).toBeGreaterThan(reply.cursor)
    }
    expect((await everything(space.iris, 5)).map((record) => record.seq)).toEqual([...new Set(seqs)].filter((seq) => seq % 2 === 1 || seq === 24))
  })
})
