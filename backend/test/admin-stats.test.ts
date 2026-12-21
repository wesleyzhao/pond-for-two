import { randomUUID } from 'node:crypto'
import { describe, expect, it } from 'vitest'
import { ADMIN_TOKEN, type TestSpace, createHarness } from './support/harness.js'

describe('GET /admin/stats', () => {
  it('says how full the database is, per space and in total', async () => {
    const h = await createHarness()
    const stats = async () => {
      const response = await h.call('GET', '/admin/stats', { headers: { authorization: `Bearer ${ADMIN_TOKEN}` } })
      expect(response.status).toBe(200)
      expect(response.headers.get('cache-control')).toBe('no-store')
      return response.json()
    }
    const limits = {
      liveRecords: 50000,
      mediaBytesPerSpace: 200000000,
      mediaBytesTotal: 350000000,
      publicMediaBytesPerSpace: 25000000,
      mediaBytesReserved: 150000000,
      recordBytesPerSpace: 20000000,
      publicRecordBytesPerSpace: 5000000,
      recordBytesTotal: 100000000,
      recordBytesReserved: 40000000,
    }
    const nothing = { records: 0, liveRecords: 0, recordBytes: 0, media: 0, mediaBytes: 0, devices: 0 }
    expect(await stats()).toEqual({ now: h.clock.now, limits, total: { spaces: 0, ...nothing }, spaces: [] })

    const first = await h.createSpace()
    h.clock.now += 1000
    const second = await h.createSpace()
    h.clock.now += 1000
    const empty = await h.createSpace()

    const sync = (space: TestSpace, mutations: unknown[]) => space.theo('POST', '/v1/records/sync', { body: { since: 0, mutations } })
    const upload = (space: TestSpace, size: number) =>
      h.request(`/v1/media/${randomUUID()}?collection=daily.posts&key=k`, {
        method: 'PUT',
        headers: { authorization: `Bearer ${space.invite}`, 'x-member': space.memberIds[1]!, 'content-type': 'image/jpeg' },
        body: new Uint8Array(size),
      })
    const enroll = (space: TestSpace) =>
      h.call('POST', '/v1/devices', { headers: { authorization: `Bearer ${space.invite}` }, body: { member: space.memberIds[0], name: 'A phone', platform: 'ios' } })

    // As Postgres prints them: {"v": 1} is 8 bytes, {"t": "aaaaaaaaaa"} is 19, a tombstone's {} is 2,
    // and the notify {"body": "b", "link": "l", "title": "t"} is 40.
    await sync(first, [
      { id: 'm1', op: 'put', collection: 'lift.days', key: 'a', value: { v: 1 } },
      { id: 'm2', op: 'put', collection: 'lift.days', key: 'b', own: true, value: { t: 'a'.repeat(10) }, notify: { title: 't', body: 'b', link: 'l' } },
      { id: 'm3', op: 'put', collection: 'lift.days', key: 'c', value: { v: 1 } },
      { id: 'm4', op: 'delete', collection: 'lift.days', key: 'c' },
      { id: 'm5', op: 'delete', collection: 'lift.days', key: 'never-there' },
    ])
    await sync(second, [{ id: 'm1', op: 'put', collection: 'lift.days', key: 'a', value: { v: 1 } }])
    expect((await upload(first, 100)).status).toBe(201)
    expect((await upload(first, 250)).status).toBe(201)
    expect((await upload(second, 7)).status).toBe(201)
    for (const space of [first, first, second]) expect((await enroll(space)).status).toBe(201)

    expect(await stats()).toEqual({
      now: h.clock.now,
      limits,
      total: { spaces: 3, records: 4, liveRecords: 3, recordBytes: 8 + 19 + 40 + 2 + 8, media: 3, mediaBytes: 357, devices: 3 },
      // Oldest first, and a space that holds nothing is listed too.
      spaces: [
        { id: first.id, name: 'Test Ducks', seq: 4, records: 3, liveRecords: 2, recordBytes: 8 + 19 + 40 + 2, media: 2, mediaBytes: 350, devices: 2 },
        { id: second.id, name: 'Test Ducks', seq: 1, records: 1, liveRecords: 1, recordBytes: 8, media: 1, mediaBytes: 7, devices: 1 },
        { id: empty.id, name: 'Test Ducks', seq: 0, ...nothing },
      ],
    })
  })

  it('is behind the admin token, and only answers GET', async () => {
    const h = await createHarness()
    const wrong: Record<string, string>[] = [{}, { authorization: 'Bearer wrong-admin-token-0123456789abcdef' }]
    for (const headers of wrong) {
      const response = await h.call('GET', '/admin/stats', { headers })
      expect(response.status).toBe(401)
      expect(await response.json()).toMatchObject({ error: { code: 'unauthorized' } })
    }
    expect((await h.admin('/admin/stats')).status).toBe(404)
  })
})
