import { randomUUID } from 'node:crypto'
import { afterEach, beforeAll, describe, expect, it } from 'vitest'
import type { Statement } from '../src/db/db.js'
import { limits } from '../src/records/rules.js'
import { RECOUNT_LOCK_SQL, RECOUNT_SQL } from '../src/routes/admin-spaces.js'
import { ADMIN_TOKEN, type Harness, type TestSpace, createHarness } from './support/harness.js'

/**
 * The operator's routes for the kinds of space: the list with what each holds, the switch between
 * trusted and public, and the recount of record bytes after a rollback.
 */

let h: Harness
const transactions: Statement[][] = []
const original = { ...limits }

beforeAll(async () => {
  h = await createHarness({
    wrapDb: (db) => ({
      query: db.query,
      transaction: async (statements) => {
        transactions.push([...statements])
        return db.transaction(statements)
      },
    }),
  })
})

afterEach(() => {
  Object.assign(limits, original)
})

const admin = { authorization: `Bearer ${ADMIN_TOKEN}` }
const list = async () => {
  const response = await h.call('GET', '/admin/spaces', { headers: admin })
  expect(response.status).toBe(200)
  expect(response.headers.get('cache-control')).toBe('no-store')
  return response.json() as Promise<{
    pools: Record<'all' | 'public', Record<string, number>>
    spaces: { id: string; kind: string; origin: string; madePublicly: boolean; recordBytes: number; mediaBytes: number; quota: Record<string, number> }[]
  }>
}
const entry = async (space: TestSpace) => (await list()).spaces.find((listed) => listed.id === space.id)!
const errorOf = async (response: Promise<Response>) => {
  const settled = await response
  return [settled.status, ((await settled.json()) as { error: { code: string } }).error.code]
}
const value = (bytes: number) => ({ s: 'x'.repeat(bytes - 9) })
const put = (space: TestSpace, key: string, bytes: number) =>
  space.theo('POST', '/v1/records/sync', {
    body: { since: 0, mutations: [{ id: 'm1', op: 'put', collection: 'grocery.items', key, value: value(bytes) }] },
  })

describe('the operator routes for kinds of space', () => {
  it.each([
    ['GET', '/admin/spaces'],
    ['POST', `/admin/spaces/${randomUUID()}/kind`],
    ['POST', '/admin/recount'],
  ])('refuse %s %s without the admin token', async (method, path) => {
    const body = method === 'GET' ? {} : { body: { kind: 'trusted' } }
    expect(await errorOf(h.call(method, path, body))).toEqual([401, 'unauthorized'])
    expect(await errorOf(h.call(method, path, { ...body, headers: { authorization: 'Bearer nope' } }))).toEqual([401, 'unauthorized'])
  })

  it('list every space with its kind, what it holds against its quota, and the pool the public spaces share, and nothing secret', async () => {
    const trusted = await h.createSpace()
    const made = await h.call('POST', '/v1/spaces', {
      body: { name: 'Strangers', members: [{ name: 'Theo' }], albumUrls: [] },
      headers: { 'x-real-ip': '198.51.100.90' },
    })
    const { space: stranger, invite } = (await made.json()) as { space: { id: string }; invite: string }
    const response = await h.call('GET', '/admin/spaces', { headers: admin })
    const text = await response.clone().text()
    const { pools, spaces } = (await response.json()) as Awaited<ReturnType<typeof list>>

    expect(spaces.find((space) => space.id === trusted.id)).toMatchObject({
      kind: 'trusted',
      origin: 'operator',
      madePublicly: false,
      recordBytes: 0,
      mediaBytes: 0,
      quota: { recordBytes: limits.recordBytesPerSpace, mediaBytes: limits.mediaBytesPerSpace },
    })
    expect(spaces.find((space) => space.id === stranger.id)).toMatchObject({
      kind: 'public',
      origin: 'app',
      madePublicly: true,
      quota: { recordBytes: limits.publicRecordBytesPerSpace, mediaBytes: limits.publicMediaBytesPerSpace },
    })
    expect(pools.public).toMatchObject({
      spaces: 1,
      recordBytesQuota: limits.recordBytesTotal - limits.recordBytesReserved,
      mediaBytesQuota: limits.mediaBytesTotal - limits.mediaBytesReserved,
    })
    expect(pools.all).toMatchObject({ recordBytesQuota: limits.recordBytesTotal, mediaBytesQuota: limits.mediaBytesTotal })
    for (const secret of [invite.split('.')[1]!, trusted.invite.split('.')[1]!, 'secret_hash', 'created_from']) {
      expect(text).not.toContain(secret)
    }
    const [row] = await h.db.query('select created_from, secret_hash from spaces where id = $1', [stranger.id])
    expect(text).not.toContain(String(row!.created_from))
    expect(text).not.toContain(String(row!.secret_hash))
  })

  it('mark a space trusted or public again, and refuse a kind or a space that does not exist', async () => {
    const space = await h.createSpace()
    const mark = (kind: unknown, id = space.id) => h.admin(`/admin/spaces/${id}/kind`, { kind })

    const marked = await mark('public')
    expect(marked.status).toBe(200)
    expect(await marked.json()).toMatchObject({ space: { id: space.id, kind: 'public', quota: { recordBytes: limits.publicRecordBytesPerSpace } } })
    expect((await entry(space)).kind).toBe('public')
    expect((await mark('trusted')).status).toBe(200)
    expect((await entry(space)).kind).toBe('trusted')

    expect(await errorOf(mark('owner'))).toEqual([400, 'invalid_request'])
    // The column takes no other kind either, whoever writes it.
    await expect(h.db.query(`update spaces set kind = 'owner' where id = $1`, [space.id])).rejects.toThrow(/spaces_kind_check/)
    expect(await errorOf(mark('public', randomUUID()))).toEqual([404, 'not_found'])
    expect(await errorOf(mark('public', 'not-a-uuid'))).toEqual([400, 'invalid_request'])
  })

  // A rollback to code from before the count runs deletes that do not take their bytes off, so
  // the count can stay too high and refuse a couple for room they have.
  it('count record bytes again from the records themselves, for one space or for all', async () => {
    const one = await h.createSpace()
    const two = await h.createSpace()
    expect((await put(one, 'a', 30)).status).toBe(200)
    expect((await put(two, 'a', 40)).status).toBe(200)
    await h.db.query('update spaces set record_bytes = 999 where id = any($1::uuid[])', [[one.id, two.id]])

    const single = await h.admin('/admin/recount', { space: one.id })
    expect(single.status).toBe(200)
    expect(await single.json()).toEqual({ spaces: [{ id: one.id, before: 999, counted: 30, after: 30 }] })
    expect((await entry(two)).recordBytes).toBe(999)

    const all = (await (await h.admin('/admin/recount')).json()) as { spaces: { id: string; before: number; counted: number; after: number }[] }
    expect(all.spaces.find((space) => space.id === two.id)).toEqual({ id: two.id, before: 999, counted: 40, after: 40 })
    expect(all.spaces.find((space) => space.id === one.id)).toEqual({ id: one.id, before: 30, counted: 30, after: 30 })
    expect((await entry(two)).recordBytes).toBe(40)

    expect(await errorOf(h.admin('/admin/recount', { space: randomUUID() }))).toEqual([404, 'not_found'])
    expect(await errorOf(h.admin('/admin/recount', { space: 'nope' }))).toEqual([400, 'invalid_request'])
    expect(await errorOf(h.admin('/admin/recount', { exact: 'yes' }))).toEqual([400, 'invalid_request'])
  })

  // Records written before the counter existed are not in it. Counting them in would take room
  // the couple has been writing into, so the plain recount only ever lowers the counter.
  it('never raises a count that is too low unless asked to, so a couple who could write still can', async () => {
    limits.recordBytesPerSpace = 100
    const space = await h.createSpace()
    expect((await put(space, 'a', 80)).status).toBe(200)
    await h.db.query('update spaces set record_bytes = 0 where id = $1', [space.id])

    expect(await (await h.admin('/admin/recount', { space: space.id })).json()).toEqual({
      spaces: [{ id: space.id, before: 0, counted: 80, after: 0 }],
    })
    const still = (await (await put(space, 'b', 50)).json()) as { results: { status: string }[] }
    expect(still.results[0]?.status).toBe('applied')

    expect(await (await h.admin('/admin/recount', { space: space.id, exact: true })).json()).toEqual({
      spaces: [{ id: space.id, before: 50, counted: 130, after: 130 }],
    })
  })

  // The constraint allows only the two kinds; this is the case where some other way got round it.
  it('treat a kind it does not know as public, in the list and in the quotas, and still list every space', async () => {
    limits.publicRecordBytesPerSpace = 100
    const space = await h.createSpace()
    await h.db.query('alter table spaces drop constraint spaces_kind_check')
    try {
      await h.db.query(`update spaces set kind = 'weird' where id = $1`, [space.id])
      expect(await entry(space)).toMatchObject({ kind: 'public', quota: { recordBytes: 100 } })
      const refused = (await (await put(space, 'a', 150)).json()) as { results: { status: string; code?: string }[] }
      expect(refused.results[0]).toMatchObject({ status: 'rejected', code: 'quota' })
    } finally {
      await h.db.query(`update spaces set kind = 'public' where kind not in ('trusted', 'public')`)
      await h.db.query(`alter table spaces add constraint spaces_kind_check check (kind in ('trusted', 'public'))`)
    }
  })

  it('lets a couple write again once the recount gives back the room a drifted count took', async () => {
    limits.recordBytesPerSpace = 100
    const space = await h.createSpace()
    await h.db.query('update spaces set record_bytes = 100 where id = $1', [space.id])
    const refused = (await (await put(space, 'a', 50)).json()) as { results: { status: string; code?: string }[] }
    expect(refused.results[0]).toMatchObject({ status: 'rejected', code: 'quota' })
    await h.admin('/admin/recount', { space: space.id })
    const taken = (await (await put(space, 'a', 50)).json()) as { results: { status: string }[] }
    expect(taken.results[0]?.status).toBe('applied')
  })

  // A sync with mutations takes this lock before it writes, so no record of a locked space changes
  // while the count runs, and the count, a later statement, sees every write committed before it.
  it('take the sync lock of the spaces in a statement of its own before counting', async () => {
    const space = await h.createSpace()
    transactions.length = 0
    await h.admin('/admin/recount', { space: space.id })
    expect(transactions).toEqual([
      [
        { sql: RECOUNT_LOCK_SQL, params: [space.id] },
        { sql: RECOUNT_SQL, params: [space.id, false] },
      ],
    ])
    expect(RECOUNT_LOCK_SQL).toContain('for no key update')
  })
})
