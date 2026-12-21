import { randomUUID } from 'node:crypto'
import { afterEach, beforeAll, beforeEach, describe, expect, it } from 'vitest'
import { limits } from '../src/records/rules.js'
import { ADMIN_TOKEN, type CallOptions, type Harness, type TestSpace, createHarness } from './support/harness.js'

/**
 * Devices and the two credential forms, where the conformance scenarios cannot reach: the
 * twenty-first device, the enrollment budget, the photo routes, and what a clock hour does.
 */

interface Device {
  id: string
  member: string
  name: string
  platform: string
  build: number
  createdAt: number
  seenAt: number
  current: boolean
}

let h: Harness
let space: TestSpace
let theo: string
let iris: string

const original = { ...limits }
const HOUR = 60 * 60 * 1000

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

async function errorOf(response: Promise<Response>): Promise<[number, string]> {
  const settled = await response
  const body = (await settled.json()) as { error: { code: string; message: string } }
  expect(body.error.message).toEqual(expect.any(String))
  return [settled.status, body.error.code]
}

const invite = (as: TestSpace = space) => ({ authorization: `Bearer ${as.invite}` })
const bearer = (token: string) => ({ authorization: `Bearer ${token}` })
const withToken = (token: string, method: string, path: string, options: CallOptions = {}) =>
  h.call(method, path, { ...options, headers: { ...bearer(token), ...options.headers } })

async function enroll(member: string, body: object = {}, as: TestSpace = space): Promise<{ device: Device; token: string }> {
  const response = await h.call('POST', '/v1/devices', { headers: invite(as), body: { member, name: 'A phone', platform: 'ios', ...body } })
  expect(response.status, await response.clone().text()).toBe(201)
  return (await response.json()) as { device: Device; token: string }
}

async function listed(token: string): Promise<Device[]> {
  const response = await withToken(token, 'GET', '/v1/devices')
  expect(response.status).toBe(200)
  return ((await response.json()) as { devices: Device[] }).devices
}

describe('POST /v1/devices', () => {
  it('makes a device and a token that is shown once and stored only as a digest', async () => {
    const response = await h.call('POST', '/v1/devices', {
      headers: invite(),
      body: { member: theo.toUpperCase(), name: "  Theo's iPhone \n", platform: 'ios', build: 202612200512, secret: 'ignored' },
    })
    expect(response.status).toBe(201)
    expect(response.headers.get('cache-control')).toBe('no-store')
    const { device, token } = (await response.json()) as { device: Device; token: string }
    expect(device).toEqual({
      id: expect.stringMatching(/^[0-9a-f-]{36}$/),
      member: theo,
      // Trimmed, and stored trimmed.
      name: "Theo's iPhone",
      platform: 'ios',
      build: 202612200512,
      createdAt: h.clock.now,
      seenAt: h.clock.now,
      current: true,
    })
    const [spaceId, deviceId, secret] = token.split('.')
    expect([spaceId, deviceId]).toEqual([space.id, device.id])
    expect(secret).toMatch(/^[A-Za-z0-9_-]{43}$/)
    const [row] = await h.db.query('select secret_hash, name, push_token from devices where id = $1', [device.id])
    expect(row).toMatchObject({ name: "Theo's iPhone", push_token: null, secret_hash: expect.stringMatching(/^[0-9a-f]{64}$/) })
    expect(JSON.stringify(row)).not.toContain(secret)
  })

  it('makes a new device every time, and build defaults to 0', async () => {
    const first = await enroll(iris)
    const second = await enroll(iris)
    expect(second.device.id).not.toBe(first.device.id)
    expect(second.token).not.toBe(first.token)
    expect(second.device.build).toBe(0)
    expect(await listed(first.token)).toHaveLength(2)
  })

  it('names the first field that is wrong, in the order member, name, platform, build', async () => {
    const send = async (body: unknown) => {
      const response = await h.call('POST', '/v1/devices', { headers: invite(), body })
      expect(response.status).toBe(400)
      return ((await response.json()) as { error: { message: string } }).error.message
    }
    expect(await send([])).toContain('body')
    expect(await send({ member: 'x', name: '', platform: 'iOS', build: -1 })).toContain('body.member')
    expect(await send({ member: theo, name: '   ', platform: 'iOS', build: -1 })).toContain('body.name')
    expect(await send({ member: theo, name: 'n'.repeat(61), platform: 'ios' })).toContain('body.name')
    expect(await send({ member: theo, name: 'half \ud83e', platform: 'ios' })).toContain('body.name')
    expect(await send({ member: theo, name: 'ok', platform: 'iOS', build: -1 })).toContain('body.platform')
    expect(await send({ member: theo, name: 'ok', platform: 'a'.repeat(21) })).toContain('body.platform')
    expect(await send({ member: theo, name: 'ok', platform: 'ios', build: 1.5 })).toContain('body.build')
    expect(await send({ member: theo, name: 'ok', platform: 'ios', build: null })).toContain('body.build')
    expect(await send({ member: theo, name: 'ok', platform: 'ios', build: '7' })).toContain('body.build')
    // Sixty characters after trimming is still a name.
    expect((await enroll(theo, { name: ` ${'n'.repeat(60)} ` })).device.name).toHaveLength(60)
  })

  it('allows twenty enrollments a clock hour; a wrong body costs none, a member the space does not have costs one', async () => {
    for (let attempt = 0; attempt < 25; attempt++) {
      expect(await errorOf(h.call('POST', '/v1/devices', { headers: invite(), body: { member: theo } }))).toEqual([400, 'invalid_request'])
    }
    for (let count = 0; count < 19; count++) await enroll(count % 2 === 0 ? theo : iris)
    const stranger = { member: randomUUID(), name: 'A phone', platform: 'ios' }
    expect(await errorOf(h.call('POST', '/v1/devices', { headers: invite(), body: stranger }))).toEqual([403, 'not_member'])
    // That was the twentieth. The next one is refused before the member is even looked at.
    expect(await errorOf(h.call('POST', '/v1/devices', { headers: invite(), body: stranger }))).toEqual([429, 'rate_limited'])
    expect(await errorOf(h.call('POST', '/v1/devices', { headers: invite(), body: { ...stranger, member: theo } }))).toEqual([429, 'rate_limited'])
    // Another space is not held back, and neither is the next clock hour.
    const other = await h.createSpace()
    await enroll(other.memberIds[0]!, {}, other)
    h.clock.now += HOUR
    await enroll(theo)
  })

  it('does not take a member of another space', async () => {
    const other = await h.createSpace()
    expect(await errorOf(h.call('POST', '/v1/devices', { headers: invite(), body: { member: other.memberIds[0], name: 'x', platform: 'ios' } }))).toEqual([403, 'not_member'])
    expect(await h.db.query('select 1 from devices where space_id = $1', [space.id])).toEqual([])
  })
})

describe('at most twenty devices in a space', () => {
  beforeEach(() => {
    limits.devicesPerSpace = 3
    limits.enrollmentsPerHour = 1000
  })

  it('removes the least recently seen when one more is enrolled, never the new one', async () => {
    const oldest = await enroll(theo, { name: 'oldest' })
    h.clock.now += 10
    const middle = await enroll(iris, { name: 'middle' })
    h.clock.now += 10
    const newest = await enroll(theo, { name: 'newest' })
    // The oldest is used two hours later, which makes it the most recently seen.
    h.clock.now += 2 * HOUR
    expect(await listed(oldest.token)).toHaveLength(3)

    h.clock.now += 10
    const fourth = await enroll(iris, { name: 'fourth' })
    expect((await listed(fourth.token)).map((device) => device.name)).toEqual(['oldest', 'newest', 'fourth'])
    // The one that fell off is signed out, like a token that never was.
    expect(await errorOf(withToken(middle.token, 'GET', '/v1/devices'))).toEqual([401, 'unauthorized'])
    expect((await withToken(newest.token, 'GET', '/v1/devices')).status).toBe(200)
  })

  it('among devices seen at the same moment removes the one enrolled first, then the higher id', async () => {
    const all = []
    for (let count = 0; count < 3; count++) {
      all.push(await enroll(theo, { name: `phone ${count}` }))
      h.clock.now += 1
    }
    // All three are seen in one request each at the same moment.
    h.clock.now += 2 * HOUR
    for (const { token } of all) await listed(token)
    await enroll(iris, { name: 'one more' })
    expect((await listed(all[2]!.token)).map((device) => device.name)).toEqual(['phone 1', 'phone 2', 'one more'])

    // Same seen_at and same created_at: the lower id stays.
    await h.db.query('update devices set seen_at = 5, created_at = 5 where space_id = $1', [space.id])
    const before = (await h.db.query('select id from devices where space_id = $1 order by id', [space.id])).map((row) => row.id as string)
    const added = await enroll(theo, { name: 'the last' })
    const after = (await listed(added.token)).map((device) => device.id).sort()
    expect(after).toEqual([before[0], before[1], added.device.id].sort())
  })

  it('never refuses the enrollment itself, and leaves other spaces alone', async () => {
    const other = await h.createSpace()
    const theirs = await enroll(other.memberIds[0]!, {}, other)
    for (let count = 0; count < 6; count++) await enroll(theo)
    expect(await h.db.query('select count(*)::int as n from devices where space_id = $1', [space.id])).toEqual([{ n: 3 }])
    expect(await listed(theirs.token)).toHaveLength(1)
  })
})

describe('a device token', () => {
  it('is the member it was enrolled for on every route, and X-Member is not read', async () => {
    const { token } = await enroll(iris)
    for (const member of [theo, 'not-a-uuid', randomUUID()]) {
      const liked = await withToken(token, 'PUT', '/v1/likes/photo-a', { headers: { 'x-member': member } })
      expect(liked.status).toBe(200)
      expect(await liked.json()).toMatchObject({ photo: 'photo-a', member: iris })
    }
    // The photo routes that need a member have one, and the space lists itself.
    expect((await withToken(token, 'GET', '/v1/social?since=0')).status).toBe(200)
    expect((await withToken(token, 'PATCH', '/v1/space', { body: { bio: 'quack' } })).status).toBe(200)
    expect((await withToken(token, 'GET', '/v1/space')).status).toBe(200)
    const synced = await withToken(token, 'POST', '/v1/records/sync', {
      body: { since: 0, mutations: [{ id: 'm1', op: 'put', collection: 'lift.days', key: 'w0d1', own: true, value: { v: 1 } }] },
    })
    expect(await synced.json()).toMatchObject({ results: [{ status: 'applied', record: { owner: iris, by: iris } }] })
    expect(await h.db.query('select edited_by, edited_device from records where space_id = $1', [space.id])).toEqual([
      { edited_by: iris, edited_device: token.split('.')[1] },
    ])
  })

  it('is accepted with its ids in any letter case, and only whole', async () => {
    const { token, device } = await enroll(theo)
    const [spaceId, deviceId, secret] = token.split('.') as [string, string, string]
    const other = await h.createSpace()
    const theirs = await enroll(other.memberIds[0]!, {}, other)
    expect((await withToken(`${spaceId.toUpperCase()}.${deviceId.toUpperCase()}.${secret}`, 'GET', '/v1/devices')).status).toBe(200)
    for (const wrong of [
      `${spaceId}.${deviceId}.${secret.slice(0, -1)}`,
      `${spaceId}.${deviceId}.${secret.toLowerCase()}x`,
      `${spaceId}.${deviceId}.`,
      `${spaceId}.${deviceId}`,
      `${spaceId}.${deviceId}.${secret}.more`,
      `${spaceId}.not-a-uuid.${secret}`,
      // Another space's id with this device, and this space's id with another space's device.
      `${other.id}.${deviceId}.${secret}`,
      `${spaceId}.${theirs.device.id}.${theirs.token.split('.')[2]}`,
      // The invite's secret is not a device's secret.
      `${spaceId}.${deviceId}.${space.invite.split('.')[1]}`,
    ]) {
      expect(await errorOf(withToken(wrong, 'GET', '/v1/devices')), wrong.replace(secret, '<secret>')).toEqual([401, 'unauthorized'])
    }
    expect(device.current).toBe(true)
  })

  it('cannot enroll another device, with or without X-Member', async () => {
    const { token } = await enroll(theo)
    const body = { member: theo, name: 'x', platform: 'ios' }
    expect(await errorOf(withToken(token, 'POST', '/v1/devices', { body }))).toEqual([403, 'forbidden'])
    expect(await errorOf(withToken(token, 'POST', '/v1/devices', { body: {}, headers: { 'x-member': 'nobody' } }))).toEqual([403, 'forbidden'])
  })

  it('keeps working when the invite is rotated, and stops when its member is removed', async () => {
    const { token } = await enroll(iris)
    const rotated = await h.admin(`/admin/spaces/${space.id}/invite`)
    expect(rotated.status).toBe(200)
    expect(await errorOf(space.iris('GET', '/v1/social?since=0'))).toEqual([401, 'unauthorized'])
    expect((await withToken(token, 'GET', '/v1/social?since=0')).status).toBe(200)

    await h.db.query('delete from members where id = $1', [iris])
    expect(await errorOf(withToken(token, 'GET', '/v1/social?since=0'))).toEqual([401, 'unauthorized'])
  })

  it('has its seen time refreshed by use, at most once an hour', async () => {
    const { token, device } = await enroll(theo)
    const seen = async () => (await listed(token)).find((listedDevice) => listedDevice.id === device.id)!.seenAt
    const enrolledAt = h.clock.now
    h.clock.now += HOUR
    // Exactly an hour old is not yet older than an hour.
    expect(await seen()).toBe(enrolledAt)
    h.clock.now += 1
    expect(await seen()).toBe(enrolledAt + HOUR + 1)
    h.clock.now += HOUR - 1
    expect((await withToken(token, 'PUT', '/v1/likes/photo-a')).status).toBe(200)
    expect(await seen()).toBe(enrolledAt + HOUR + 1)
    // Any route refreshes it, not only the device routes; a wrong secret does not.
    h.clock.now += 2
    const [spaceId, deviceId] = token.split('.')
    await withToken(`${spaceId}.${deviceId}.${'x'.repeat(43)}`, 'GET', '/v1/social?since=0')
    expect((await h.db.query('select seen_at from devices where id = $1', [device.id]))[0]?.seen_at).toBe(enrolledAt + HOUR + 1)
    expect((await withToken(token, 'GET', '/v1/social?since=0')).status).toBe(200)
    expect((await h.db.query('select seen_at from devices where id = $1', [device.id]))[0]?.seen_at).toBe(enrolledAt + 2 * HOUR + 2)
  })
})

describe('GET, PATCH and DELETE on devices', () => {
  it('lists both members\' devices by when they were enrolled, and marks the caller\'s own', async () => {
    const first = await enroll(iris, { name: 'first' })
    h.clock.now += 5
    const second = await enroll(theo, { name: 'second' })
    const third = await enroll(theo, { name: 'third' })
    const response = await withToken(second.token, 'GET', '/v1/devices')
    expect(response.headers.get('cache-control')).toBe('no-store')
    const { devices } = (await response.json()) as { devices: Device[] }
    // The two enrolled in the same millisecond are ordered by id.
    const sameMoment = [second, third].sort((a, b) => (a.device.id < b.device.id ? -1 : 1))
    expect(devices.map((device) => device.id)).toEqual([first.device.id, ...sameMoment.map((enrolled) => enrolled.device.id)])
    expect(devices.map((device) => device.current)).toEqual(devices.map((device) => device.id === second.device.id))
    for (const device of devices) {
      expect(Object.keys(device).sort()).toEqual(['build', 'createdAt', 'current', 'id', 'member', 'name', 'platform', 'seenAt'])
    }
  })

  it('changes only the caller\'s device and only the fields sent, and marks it as seen', async () => {
    const mine = await enroll(theo, { name: 'mine', build: 7 })
    // A later enrollment, so the list has one order: two made in the same millisecond fall back to their ids.
    h.clock.now += 1000
    const other = await enroll(iris, { name: 'other', build: 7 })
    h.clock.now += 1000
    const patched = await withToken(mine.token, 'PATCH', '/v1/devices/me', { body: { pushToken: 'apns:abc/DEF+123=' } })
    expect(patched.status).toBe(200)
    expect(patched.headers.get('cache-control')).toBe('no-store')
    expect(await patched.json()).toEqual({ device: { ...mine.device, seenAt: h.clock.now } })
    const row = async () => (await h.db.query('select name, build, push_token from devices where id = $1', [mine.device.id]))[0]
    expect(await row()).toMatchObject({ name: 'mine', push_token: 'apns:abc/DEF+123=' })

    // Leaving pushToken out keeps it; null takes it away.
    await withToken(mine.token, 'PATCH', '/v1/devices/me', { body: { name: ' renamed ', build: 8 } })
    expect(await row()).toMatchObject({ name: 'renamed', push_token: 'apns:abc/DEF+123=' })
    await withToken(mine.token, 'PATCH', '/v1/devices/me', { body: { pushToken: null } })
    expect(await row()).toMatchObject({ name: 'renamed', push_token: null })
    expect((await listed(other.token)).map((device) => [device.name, device.build])).toEqual([['renamed', 8], ['other', 7]])
  })

  it.each([
    ['nothing to change', {}],
    ['only fields it does not know', { platform: 'android' }],
    ['a name of spaces', { name: '  ' }],
    ['a name null', { name: null }],
    ['a build that is text', { build: '8' }],
    ['a push token with a space', { pushToken: 'a b' }],
    ['a push token of 201 characters', { pushToken: 'p'.repeat(201) }],
    ['a push token that is not ASCII', { pushToken: 'tokén' }],
    ['a push token that is a number', { pushToken: 5 }],
    ['a list', []],
  ])('refuses a PATCH with %s', async (_, body) => {
    const { token } = await enroll(theo)
    expect(await errorOf(withToken(token, 'PATCH', '/v1/devices/me', { body }))).toEqual([400, 'invalid_request'])
  })

  it('lets either member remove any device of the space, and only of the space', async () => {
    const mine = await enroll(theo)
    const partners = await enroll(iris)
    const other = await h.createSpace()
    const theirs = await enroll(other.memberIds[0]!, {}, other)

    // Another space's device, a device that is not there, and an id in capitals: all 204.
    for (const id of [theirs.device.id, randomUUID(), partners.device.id.toUpperCase()]) {
      const removed = await withToken(mine.token, 'DELETE', `/v1/devices/${id}`)
      expect(removed.status).toBe(204)
      expect(await removed.text()).toBe('')
      expect(removed.headers.get('cache-control')).toBe('no-store')
    }
    expect(await listed(theirs.token)).toHaveLength(1)
    expect(await errorOf(withToken(partners.token, 'GET', '/v1/devices'))).toEqual([401, 'unauthorized'])
    expect(await errorOf(withToken(mine.token, 'DELETE', '/v1/devices/me'))).toEqual([400, 'invalid_request'])

    // Its own as well, after which it is signed out. What it wrote stays.
    await withToken(mine.token, 'POST', '/v1/records/sync', { body: { since: 0, mutations: [{ id: 'm1', op: 'put', collection: 'lift.days', key: 'k', value: { v: 1 } }] } })
    expect((await withToken(mine.token, 'DELETE', `/v1/devices/${mine.device.id}`)).status).toBe(204)
    expect(await errorOf(withToken(mine.token, 'GET', '/v1/devices'))).toEqual([401, 'unauthorized'])
    expect(await h.db.query('select count(*)::int as n from records where space_id = $1', [space.id])).toEqual([{ n: 1 }])
  })
})

describe('which credential opens what', () => {
  const sync = { body: { since: 0 } }

  it('while records still take the invite: a member is needed, and a stranger is told so first', async () => {
    const id = randomUUID()
    const routes: [string, string][] = [
      ['POST', '/v1/records/sync'],
      ['PUT', `/v1/media/${id}?collection=daily.posts&key=k`],
      ['GET', `/v1/media/${id}`],
      ['DELETE', `/v1/media/${id}`],
    ]
    for (const [method, path] of routes) {
      const options = method === 'POST' ? sync : {}
      expect(await errorOf(h.call(method, path, options)), `${method} ${path}`).toEqual([401, 'unauthorized'])
      expect(await errorOf(h.call(method, path, { ...options, headers: invite() })), `${method} ${path}`).toEqual([403, 'forbidden'])
      expect(await errorOf(h.call(method, path, { ...options, headers: { ...invite(), 'x-member': randomUUID() } })), `${method} ${path}`).toEqual([403, 'not_member'])
    }
    expect((await space.theo('POST', '/v1/records/sync', sync)).status).toBe(200)
  })

  it('once records need a device: the invite is refused there with or without X-Member, and nowhere else', async () => {
    const strict = await createHarness({ recordsNeedDevice: true })
    const couple = await strict.createSpace()
    const headers = { authorization: `Bearer ${couple.invite}` }
    const id = randomUUID()
    const routes: [string, string][] = [
      ['POST', '/v1/records/sync'],
      ['PUT', `/v1/media/${id}?collection=daily.posts&key=k`],
      ['GET', `/v1/media/${id}`],
      ['DELETE', `/v1/media/${id}`],
    ]
    for (const [method, path] of routes) {
      const options = method === 'POST' ? sync : {}
      expect(await errorOf(strict.call(method, path, { ...options, headers })), `${method} ${path}`).toEqual([403, 'device_required'])
      expect(await errorOf(couple.theo(method, path, options)), `${method} ${path}`).toEqual([403, 'device_required'])
      // The order of checks: a stranger in X-Member is still found first, and a wrong secret before that.
      expect(await errorOf(strict.call(method, path, { ...options, headers: { ...headers, 'x-member': randomUUID() } })), `${method} ${path}`).toEqual([403, 'not_member'])
      expect(await errorOf(strict.call(method, path, { ...options, headers: { authorization: `Bearer ${couple.id}.wrong` } })), `${method} ${path}`).toEqual([401, 'unauthorized'])
    }
    // The form is checked before the request: a body that would be refused is not even read.
    expect(await errorOf(couple.theo('POST', '/v1/records/sync', { body: 'not an envelope' }))).toEqual([403, 'device_required'])

    // The photo routes keep taking the invite for good, and the invite still enrolls.
    expect((await couple.theo('PUT', '/v1/likes/photo-a')).status).toBe(200)
    expect((await couple.theo('GET', '/v1/social?since=0')).status).toBe(200)
    const enrolled = await strict.call('POST', '/v1/devices', { headers, body: { member: couple.memberIds[0], name: 'A phone', platform: 'ios' } })
    const { token } = (await enrolled.json()) as { token: string }
    expect((await strict.call('POST', '/v1/records/sync', { ...sync, headers: bearer(token) })).status).toBe(200)
  })

  it('the device routes other than enrolling refuse the invite, with or without X-Member', async () => {
    const { device } = await enroll(theo)
    const routes: [string, string, CallOptions][] = [
      ['GET', '/v1/devices', {}],
      ['PATCH', '/v1/devices/me', { body: { build: 9 } }],
      ['DELETE', `/v1/devices/${device.id}`, {}],
      // Before the id is looked at.
      ['DELETE', '/v1/devices/not-a-uuid', {}],
    ]
    for (const [method, path, options] of routes) {
      expect(await errorOf(h.call(method, path, { ...options, headers: invite() })), `${method} ${path}`).toEqual([403, 'device_required'])
      expect(await errorOf(space.theo(method, path, options)), `${method} ${path}`).toEqual([403, 'device_required'])
      expect(await errorOf(h.call(method, path, { ...options, headers: { ...invite(), 'x-member': 'nobody' } })), `${method} ${path}`).toEqual([403, 'not_member'])
      expect(await errorOf(h.call(method, path, options)), `${method} ${path}`).toEqual([401, 'unauthorized'])
    }
    expect(await h.db.query('select build from devices where id = $1', [device.id])).toMatchObject([{ build: 0 }])
  })

  it('a path that is not the API\'s is behind the credential like every other, and is no_route to whoever holds one', async () => {
    const { token } = await enroll(theo)
    const nowhere: [string, string][] = [
      ['GET', '/v1/nowhere'],
      ['GET', '/v1/records/sync'],
      ['POST', '/v1/records'],
      ['POST', '/v1/media'],
      ['POST', `/v1/media/${randomUUID()}`],
      ['PUT', '/v1/devices'],
      ['GET', '/v1/devices/me'],
    ]
    const answers: [Record<string, string>, [number, string]][] = [
      [{}, [401, 'unauthorized']],
      [{ authorization: 'Bearer nonsense' }, [401, 'unauthorized']],
      [{ ...invite(), 'x-member': 'nobody' }, [403, 'not_member']],
      // The route comes before the credential form a route would need: no device_required, no forbidden.
      [invite(), [404, 'no_route']],
      [{ ...invite(), 'x-member': theo }, [404, 'no_route']],
      [bearer(token), [404, 'no_route']],
    ]
    for (const [method, path] of nowhere) {
      for (const [headers, answer] of answers) {
        const response = await h.call(method, path, { headers })
        expect([response.status, ((await response.json()) as { error: { code: string } }).error.code], `${method} ${path}`).toEqual(answer)
        expect(response.headers.get('cache-control')).toBe('no-store')
      }
    }
    // The same with device tokens only: a path that is not there is not a record route.
    const strict = await createHarness({ recordsNeedDevice: true })
    const other = await strict.createSpace()
    expect(await errorOf(other.theo('GET', '/v1/records/sync'))).toEqual([404, 'no_route'])
    expect(await errorOf(other.theo('POST', '/v1/records/sync', { body: { since: 0 } }))).toEqual([403, 'device_required'])
    // Outside /v1 nothing is asked for, and creating a space needs no credential.
    expect(await errorOf(h.call('GET', '/nowhere'))).toEqual([404, 'no_route'])
    expect(await errorOf(h.call('POST', '/v1/spaces', { body: {} }))).toEqual([400, 'invalid_request'])
  })

  it('admin routes take neither', async () => {
    const { token } = await enroll(theo)
    for (const headers of [invite(), bearer(token), {}]) {
      expect(await errorOf(h.call('GET', '/admin/stats', { headers }))).toEqual([401, 'unauthorized'])
    }
    expect((await h.call('GET', '/admin/stats', { headers: bearer(ADMIN_TOKEN) })).status).toBe(200)
  })
})
