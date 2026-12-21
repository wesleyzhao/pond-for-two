import { createHash, randomUUID } from 'node:crypto'
import { afterEach, beforeAll, describe, expect, it } from 'vitest'
import type { Manifest } from '../src/manifest/build.js'
import { ApiError, madePerHour } from '../src/http.js'
import { addressKey, addressNetwork, spaceLimits } from '../src/routes/spaces.js'
import { identityOfInvite } from '../src/spaces.js'
import { type SeenRequest, fakeAlbum, fakePhoto, shareUrl, shortLinkPageHtml } from './support/fake-google.js'
import { ADMIN_TOKEN, type Harness, type TestSpace, createHarness } from './support/harness.js'

let h: Harness

beforeAll(async () => {
  h = await createHarness()
})

async function errorOf(response: Promise<Response>): Promise<[number, string]> {
  const settled = await response
  expect(settled.headers.get('content-type')).toContain('application/json')
  const body = (await settled.json()) as { error: { code: string; message: string } }
  expect(body.error.message).toEqual(expect.any(String))
  return [settled.status, body.error.code]
}

/** What the server tells a developer about a refusal. */
async function messageOf(response: Promise<Response>): Promise<string> {
  return ((await (await response).json()) as { error: { message: string } }).error.message
}

const newSpace = (albumUrls: string[] = []) => ({ name: 'The Ducks', members: [{ name: 'Theo' }, { name: 'Iris' }], albumUrls })

const HOUR = 3_600_000
/** Moves the clock to the start of an hour nothing was counted in yet. */
const startNewHour = () => void (h.clock.now = Math.ceil((h.clock.now + 1) / HOUR) * HOUR)
const UNKNOWN_SHORT_LINK = 'https://photos.app.goo.gl/fakeUnknown'
const isShortLink = (request: SeenRequest) => request.url.hostname === 'photos.app.goo.gl'
/** Has Google answer a short link with its script page however it is asked, as it did for a browser on a Mac. */
function neverRedirect(): void {
  for (let way = 0; way < 3; way++) h.google.interceptNext(isShortLink, ({ url }) => new Response(shortLinkPageHtml(url.origin + url.pathname)))
}
/** Sets what a limit had counted in the current hour. */
const setCount = (bucket: string, count: number) =>
  h.db.query('insert into rate_limits (bucket, window_start, count) values ($1, $2, $3)', [bucket, h.clock.now - (h.clock.now % HOUR), count])

describe('admin routes', () => {
  it.each([
    ['no token', {}],
    ['a wrong token', { authorization: 'Bearer nope' }],
    ['a prefix of the token', { authorization: `Bearer ${ADMIN_TOKEN.slice(0, -1)}` }],
    ['a space invite', { authorization: `Bearer ${randomUUID()}.secretsecretsecretsecret` }],
  ])('refuse %s', async (_, headers) => {
    expect(await errorOf(h.call('POST', '/admin/migrate', { headers }))).toEqual([401, 'unauthorized'])
    expect(await errorOf(h.call('POST', '/admin/spaces', { headers, body: newSpace() }))).toEqual([401, 'unauthorized'])
  })

  it('can run the migration again without losing data', async () => {
    const space = await h.createSpace()
    await space.theo('PUT', '/v1/likes/photo-a')

    const response = await h.admin('/admin/migrate')

    expect(response.status).toBe(200)
    expect(((await response.json()) as { statements: number }).statements).toBeGreaterThan(10)
    const social = (await (await space.theo('GET', '/v1/social')).json()) as { likes: unknown[] }
    expect(social.likes).toHaveLength(1)
  })

  it('rotate an invite: the old one stops working, the new one sees the same space', async () => {
    const space = await h.createSpace()
    await space.theo('PUT', '/v1/likes/photo-a')

    const response = await h.admin(`/admin/spaces/${space.id.toUpperCase()}/invite`)
    const { invite } = (await response.json()) as { invite: string }

    expect(response.status).toBe(200)
    expect(invite).toMatch(new RegExp(`^${space.id}\\.[A-Za-z0-9_-]{43}$`))
    expect(invite).not.toBe(space.invite)
    expect(await errorOf(space.theo('GET', '/v1/social'))).toEqual([401, 'unauthorized'])
    const headers = { authorization: `Bearer ${invite}`, 'x-member': space.memberIds[0]! }
    const social = (await (await h.call('GET', '/v1/social', { headers })).json()) as { likes: unknown[] }
    expect(social.likes).toHaveLength(1)
  })

  it('refuse to rotate the invite of a space that does not exist', async () => {
    expect(await errorOf(h.admin(`/admin/spaces/${randomUUID()}/invite`))).toEqual([404, 'not_found'])
    expect(await errorOf(h.admin('/admin/spaces/nope/invite'))).toEqual([404, 'not_found'])
    const headers = { authorization: 'Bearer nope' }
    expect(await errorOf(h.call('POST', `/admin/spaces/${randomUUID()}/invite`, { headers }))).toEqual([401, 'unauthorized'])
  })

  it('create a space and hand out an invite that works', async () => {
    const album = fakeAlbum('Admin made', 2)
    const response = await h.admin('/admin/spaces', newSpace([h.google.add(album)]))
    const { space, invite } = (await response.json()) as { space: any; invite: string }

    expect(response.status).toBe(201)
    expect(invite).toMatch(new RegExp(`^${space.id}\\.[A-Za-z0-9_-]{43}$`))
    expect(space).toEqual({
      id: expect.stringMatching(/^[0-9a-f-]{36}$/),
      name: 'The Ducks',
      handle: 'the_ducks',
      bio: '',
      avatarKey: null,
      anniversary: null,
      members: [
        { id: expect.any(String), name: 'Theo', handle: 'theo', avatarKey: null },
        { id: expect.any(String), name: 'Iris', handle: 'iris', avatarKey: null },
      ],
    })
    const mine = await h.call('GET', '/v1/space', { headers: { authorization: `Bearer ${invite}` } })
    expect(await mine.json()).toEqual(space)
  })

  it('create a space that answers to a given invite, with the members a preview of it had', async () => {
    const spaceId = randomUUID()
    const invite = `${spaceId}.${'s'.repeat(43)}`
    const body = { ...newSpace(), invite }
    const response = await h.admin('/admin/spaces', body)
    const made = (await response.json()) as { space: any; invite: string }

    expect(response.status).toBe(201)
    expect(made.invite).toBe(invite)
    expect(made.space.id).toBe(spaceId)
    const mine = await h.call('GET', '/v1/space', { headers: { authorization: `Bearer ${invite}` } })
    expect(await mine.json()).toEqual(made.space)
    // The same invite always gives the same member ids, so a phone keeps its person.
    expect(made.space.members.map((member: any) => member.id)).toEqual([0, 1].map((position) => identityOfInvite(invite).memberId(position)))
    expect(new Set(made.space.members.map((member: any) => member.id)).size).toBe(2)

    expect(await errorOf(h.admin('/admin/spaces', body))).toEqual([409, 'conflict'])
    expect(await errorOf(h.admin('/admin/spaces', { ...newSpace(), invite: 'nope' }))).toEqual([400, 'invalid_request'])
    expect(await errorOf(h.admin('/admin/spaces', { ...newSpace(), invite: `not-a-uuid.${'s'.repeat(43)}` }))).toEqual([400, 'invalid_request'])
  })

  it('never store the invite secret itself', async () => {
    const space = await h.createSpace()
    const secret = space.invite.split('.')[1]!
    const [row] = await h.db.query('select * from spaces where id = $1', [space.id])
    expect(JSON.stringify(row)).not.toContain(secret)
    expect(row!.secret_hash).toMatch(/^[0-9a-f]{64}$/)
  })
})

describe('POST /v1/spaces', () => {
  const from = (ip: string, body: unknown) => h.call('POST', '/v1/spaces', { body, headers: { 'x-real-ip': ip } })

  it('is public and returns the space with its invite', async () => {
    const album = fakeAlbum('Public made', 3)
    const response = await from('203.0.113.1', newSpace([h.google.add(album)]))
    const { space, invite } = (await response.json()) as { space: { id: string; members: { id: string }[] }; invite: string }

    expect(response.status).toBe(201)
    const manifest = await h.call('GET', '/v1/manifest', {
      headers: { authorization: `Bearer ${invite}`, 'x-member': space.members[1]!.id },
    })
    expect(((await manifest.json()) as Manifest).albums).toEqual([{ id: album.id, title: 'Public made', count: 3 }])
  })

  it('accepts a short link and stores where it leads', async () => {
    const album = fakeAlbum('Short', 1)
    const response = await from('203.0.113.2', newSpace([h.google.shorten(h.google.add(album))]))
    const { space } = (await response.json()) as { space: { id: string } }

    const [row] = await h.db.query('select share_url from albums where space_id = $1', [space.id])
    expect(row!.share_url).toBe(shareUrl(album))
  })

  it('takes the link out of the sentence a share sheet writes around it', async () => {
    const album = fakeAlbum('Shared', 1)
    const short = h.google.shorten(h.google.add(album))
    const response = await from('203.0.113.2', newSpace([`Shared album: ${short}.\n`]))
    const { space } = (await response.json()) as { space: { id: string } }

    expect(response.status).toBe(201)
    const [row] = await h.db.query('select share_url from albums where space_id = $1', [space.id])
    expect(row!.share_url).toBe(shareUrl(album))
  })

  // The app words `invalid_album_url` as "That link doesn't open a shared Google Photos album.
  // Copy it again from Google Photos", so it is only answered when copying again can help.
  it.each([
    ['a link to another site', 'https://example.com/share/AF1QipFAKE?key=k', /^a link to example\.com, not to Google Photos/],
    ['an album Google does not know', 'https://photos.google.com/share/AF1QipFAKEUNKNOWN?key=k', /^Google does not know this album/],
    ['a short link Google does not know', UNKNOWN_SHORT_LINK, /^Google does not know this short link/],
    ['an album address without its key', 'https://photos.google.com/share/AF1QipFAKE', /^the album address has no key/],
    ['a Google Photos address that is no album link', 'https://photos.google.com/photo/AF1QipFAKEPHOTO', /not the link of a shared album/],
    ['text without a link', 'our summer album', /^no link in the text/],
  ])('rejects %s as a bad link, says why, and creates nothing', async (_, url, why) => {
    const [{ count: before }] = (await h.db.query('select count(*) from spaces')) as [{ count: unknown }]

    expect(await errorOf(from('203.0.113.3', newSpace([url])))).toEqual([400, 'invalid_album_url'])
    expect(await messageOf(from('203.0.113.3', newSpace([url])))).toMatch(why)

    const [{ count: after }] = (await h.db.query('select count(*) from spaces')) as [{ count: unknown }]
    expect(after).toEqual(before)
  })

  it('answers 502 when Google wants a sign-in', async () => {
    const url = h.google.add(fakeAlbum('Walled', 1))
    h.google.interceptNext(
      () => true,
      () => new Response(null, { status: 302, headers: { location: 'https://accounts.google.com/ServiceLogin' } }),
    )
    expect(await errorOf(from('203.0.113.4', newSpace([url])))).toEqual([502, 'google_unavailable'])
  })

  // The app words `google_unavailable` as "We couldn't read that album", which is the truth here:
  // the link is fine. Until 2026-12-20 this was answered as a bad link, for every short link.
  it('answers 502, not "bad link", when Google does not redirect a short link it was asked for in every way', async () => {
    const short = h.google.shorten(h.google.add(fakeAlbum('Not followed', 1)))
    neverRedirect()

    const response = from('203.0.113.4', newSpace([short]))

    expect(await errorOf(response)).toEqual([502, 'google_unavailable'])
    neverRedirect()
    expect(await messageOf(from('203.0.113.4', newSpace([short])))).toMatch(/^short_link_not_followed: Google answered the short link with 200 and no redirect/)
  })

  it.each([
    ['no name', { ...newSpace(), name: ' ' }],
    ['no members', { ...newSpace(), members: [] }],
    ['a member without name', { ...newSpace(), members: [{ name: '' }] }],
    ['too many albums', { ...newSpace(), albumUrls: Array.from({ length: 6 }, () => 'https://photos.google.com/share/x?key=k') }],
    ['album URLs that are not a list', { ...newSpace(), albumUrls: 'https://photos.google.com/share/x?key=k' }],
  ])('rejects a body with %s', async (_, body) => {
    expect(await errorOf(from('203.0.113.5', body))).toEqual([400, 'invalid_request'])
  })

  it('rejects names Postgres cannot store instead of failing on them', async () => {
    const nulInMember = { ...newSpace(), members: [{ name: 'The\u0000o' }] }
    const nulInSpace = { ...newSpace(), name: 'The\u0000Ducks' }
    expect(await errorOf(from('203.0.113.6', nulInMember))).toEqual([400, 'invalid_request'])
    expect(await errorOf(from('203.0.113.6', nulInSpace))).toEqual([400, 'invalid_request'])
  })

  it('allows five new spaces per address per hour', async () => {
    startNewHour()
    const attempt = async (ip: string) => (await from(ip, newSpace())).status

    const statuses = []
    for (let i = 0; i < 6; i++) statuses.push(await attempt('198.51.100.7'))

    expect(statuses).toEqual([201, 201, 201, 201, 201, 429])
    expect(await errorOf(from('198.51.100.7', newSpace()))).toEqual([429, 'rate_limited'])
    expect(await attempt('198.51.100.8')).toBe(201)

    h.clock.now += HOUR - 1
    expect(await attempt('198.51.100.7')).toBe(429)
    h.clock.now += 1
    expect(await attempt('198.51.100.7')).toBe(201)
  })

  // What locked the owner out on 2026-12-20: five tries with a good link that the server could
  // not open were counted as five spaces.
  it('does not count a try that failed on the link or on Google as one of the five', async () => {
    startNewHour()
    const ip = '198.51.100.20'
    const short = h.google.shorten(h.google.add(fakeAlbum('Honest retries', 1)))
    for (let i = 0; i < 6; i++) {
      neverRedirect()
      expect(await errorOf(from(ip, newSpace([short])))).toEqual([502, 'google_unavailable'])
    }
    expect(await errorOf(from(ip, newSpace([UNKNOWN_SHORT_LINK])))).toEqual([400, 'invalid_album_url'])
    expect(await errorOf(from(ip, newSpace(['not a link'])))).toEqual([400, 'invalid_album_url'])

    const statuses = []
    for (let i = 0; i < 5; i++) statuses.push((await from(ip, newSpace([short]))).status)
    expect(statuses).toEqual([201, 201, 201, 201, 201])

    // With five made, the next try is turned away before Google is asked about its link.
    const asked = h.google.requests.length
    expect(await errorOf(from(ip, newSpace([short])))).toEqual([429, 'rate_limited'])
    expect(h.google.requests.length).toBe(asked)
  })

  it('holds one address to thirty tries an hour, failed ones and junk too, so nobody has the server ask Google without end', async () => {
    startNewHour()
    const ip = '198.51.100.9'
    for (let i = 0; i < 15; i++) {
      expect((await from(ip, newSpace([UNKNOWN_SHORT_LINK]))).status).toBe(400)
      expect((await from(ip, { nonsense: true })).status).toBe(400)
    }
    const asked = h.google.requests.length

    expect(await errorOf(from(ip, newSpace([UNKNOWN_SHORT_LINK])))).toEqual([429, 'rate_limited'])
    expect(await errorOf(from(ip, newSpace()))).toEqual([429, 'rate_limited'])
    expect(h.google.requests.length).toBe(asked)

    h.clock.now += HOUR
    expect((await from(ip, newSpace())).status).toBe(201)
  })

  it('lets tries that arrive together make five spaces between them, and counts none of the ones that fail', async () => {
    startNewHour()
    const ip = '198.51.100.21'
    const together = (body: unknown) => Promise.all(Array.from({ length: 8 }, () => from(ip, body)))
    const counted = async () =>
      (await h.db.query('select count from rate_limits where bucket = $1', [`spaces-made:${addressKey(ip, ADMIN_TOKEN)}`]))[0]?.count ?? 0

    const failed = await together(newSpace([UNKNOWN_SHORT_LINK]))
    expect(failed.map((response) => response.status)).toEqual(Array.from({ length: 8 }, () => 400))
    expect(await counted()).toBe(0)

    const made = await together(newSpace())
    expect(made.map((response) => response.status).sort()).toEqual([201, 201, 201, 201, 201, 429, 429, 429])
    expect(await counted()).toBe(5)
  })

  // Until the count was taken at the moment of writing, each try held one of the five while it
  // asked Google: of these twenty, two made a space and fifteen were told "too many spaces",
  // although the next try on its own went through.
  it('turns no try away for what tries beside it may yet make: only a space that was written counts', async () => {
    startNewHour()
    const ip = '198.51.100.23'
    const good = h.google.add(fakeAlbum('Beside failures', 1))

    const responses = await Promise.all(Array.from({ length: 20 }, (_, i) => from(ip, newSpace([i % 2 === 0 ? UNKNOWN_SHORT_LINK : good]))))

    const statuses = responses.map((response) => response.status)
    expect(statuses.filter((_, i) => i % 2 === 0)).toEqual(Array.from({ length: 10 }, () => 400))
    expect(statuses.filter((_, i) => i % 2 === 1).sort()).toEqual([201, 201, 201, 201, 201, 429, 429, 429, 429, 429])
  })

  it('starts counting anew: what the limits it replaces had counted locks nobody out', async () => {
    startNewHour()
    const ip = '198.51.100.22'
    await setCount(`spaces:${createHash('sha256').update(ip).digest('hex')}`, 99)
    await setCount('spaces:everyone', 99)

    expect((await from(ip, newSpace())).status).toBe(201)
  })

  it('allows thirty new spaces an hour over all addresses together', async () => {
    startNewHour()
    const attempt = async (ip: string) => (await from(ip, newSpace())).status

    const statuses = []
    for (let i = 0; i < 31; i++) statuses.push(await attempt(`192.0.2.${i}`))

    expect(statuses).toEqual([...Array.from({ length: 30 }, () => 201), 429])
    // Junk does not use the shared allowance up, and the admin route is not counted at all.
    expect(await errorOf(from('192.0.2.200', { nonsense: true }))).toEqual([400, 'invalid_request'])
    expect((await h.admin('/admin/spaces', newSpace())).status).toBe(201)

    h.clock.now += HOUR
    expect(await attempt('192.0.2.0')).toBe(201)
  })

  it('allows three hundred tries an hour over all addresses together', async () => {
    startNewHour()
    await setCount('space-tries:everyone', 299)

    expect((await from('192.0.2.201', newSpace([UNKNOWN_SHORT_LINK]))).status).toBe(400)
    const asked = h.google.requests.length
    expect(await errorOf(from('192.0.2.202', newSpace([UNKNOWN_SHORT_LINK])))).toEqual([429, 'rate_limited'])
    expect(h.google.requests.length).toBe(asked)
  })
})

describe('POST /v1/spaces, once its source is public', () => {
  // A harness of its own: the ceiling over all spaces counts every space this file made.
  let fresh: Harness
  const original = { ...spaceLimits }
  const DAY = 24 * HOUR
  const from = (ip: string, body: unknown) => fresh.call('POST', '/v1/spaces', { body, headers: { 'x-real-ip': ip } })
  const nextHour = () => void (fresh.clock.now = Math.ceil((fresh.clock.now + 1) / HOUR) * HOUR)

  beforeAll(async () => {
    fresh = await createHarness()
  })
  afterEach(() => {
    Object.assign(spaceLimits, original)
  })

  it('holds one address to twenty new spaces a day, also when they are spread over the hours', async () => {
    nextHour()
    const ip = '198.51.100.40'
    const start = fresh.clock.now
    const statuses = []
    for (let hour = 0; hour < 4; hour++) {
      for (let i = 0; i < 5; i++) statuses.push((await from(ip, newSpace())).status)
      fresh.clock.now += HOUR
    }
    expect(statuses).toEqual(Array.from({ length: 20 }, () => 201))

    // 429, which the shipped app words as too many tries; the code says how long, for later builds.
    expect(await errorOf(from(ip, newSpace()))).toEqual([429, 'daily_limit'])
    expect(await messageOf(from(ip, newSpace()))).toContain('today')
    // A refusal is not counted as a space, and another address is not held back.
    expect((await from('198.51.100.41', newSpace())).status).toBe(201)

    fresh.clock.now = start + DAY - 1
    expect((await from(ip, newSpace())).status).toBe(429)
    fresh.clock.now = start + DAY
    expect((await from(ip, newSpace())).status).toBe(201)
  })

  it('turns a try away at the daily ceiling before Google is asked about its link', async () => {
    nextHour()
    spaceLimits.spacesPerDayPerAddress = 1
    const ip = '198.51.100.42'
    const album = fresh.google.add(fakeAlbum('Daily ceiling', 1))
    expect((await from(ip, newSpace([album]))).status).toBe(201)
    const asked = fresh.google.requests.length
    expect(await errorOf(from(ip, newSpace([album])))).toEqual([429, 'daily_limit'])
    expect(fresh.google.requests.length).toBe(asked)
  })

  it('counts one IPv6 network as one address, so picking another address of it lifts no limit', async () => {
    nextHour()
    spaceLimits.spacesPerDayPerAddress = 2
    expect((await from('2001:db8:a1:b200::1', newSpace())).status).toBe(201)
    expect((await from('2001:db8:a1:b2ff:1234:5678:9abc:def0', newSpace())).status).toBe(201)
    expect(await errorOf(from('2001:0db8:00a1:b2aa:0:0:0:7', newSpace()))).toEqual([429, 'daily_limit'])
    // The next /56 is another subscriber.
    expect((await from('2001:db8:a1:b300::1', newSpace())).status).toBe(201)
  })

  it('stops at a ceiling over all spaces it ever made, which the operator\'s spaces do not count towards', async () => {
    nextHour()
    const made = (await fresh.db.query('select count(*)::int as n from spaces where created_from is not null'))[0]!.n as number
    spaceLimits.spacesMax = made + 2
    expect((await from('192.0.2.50', newSpace())).status).toBe(201)
    expect((await fresh.admin('/admin/spaces', newSpace())).status).toBe(201)
    expect((await from('192.0.2.51', newSpace())).status).toBe(201)

    const asked = fresh.google.requests.length
    // 503: closed by the operator, nothing the person did; the shipped app says "try again later".
    expect(await errorOf(from('192.0.2.52', newSpace([fresh.google.add(fakeAlbum('Too late', 1))])))).toEqual([503, 'spaces_closed'])
    expect(fresh.google.requests.length).toBe(asked)
    // Days later it is still closed: only the operator opens it again, by raising SPACES_MAX.
    fresh.clock.now += 30 * DAY
    expect(await errorOf(from('192.0.2.53', newSpace()))).toEqual([503, 'spaces_closed'])
    expect((await fresh.admin('/admin/spaces', newSpace())).status).toBe(201)
  })

  it('is closed altogether by a ceiling of 0', async () => {
    spaceLimits.spacesMax = 0
    expect(await errorOf(from('192.0.2.60', newSpace()))).toEqual([503, 'spaces_closed'])
  })

  // Thirty addresses at ten tries each used to keep every new couple out for the hour.
  it('lets tries without an album through when the tries of all addresses are used up', async () => {
    nextHour()
    await fresh.db.query('insert into rate_limits (bucket, window_start, count) values ($1, $2, $3)', [
      'space-tries:everyone',
      fresh.clock.now - (fresh.clock.now % HOUR),
      spaceLimits.spaceTriesPerHour,
    ])
    expect((await from('192.0.2.70', newSpace())).status).toBe(201)
    expect(await errorOf(from('192.0.2.71', newSpace([UNKNOWN_SHORT_LINK])))).toEqual([429, 'rate_limited'])
  })

  // Two tries at once both pass the check before Google is asked; the one right before the write
  // is what stops the second of them.
  it('checks the ceilings again right before the write, so a try that waited on Google meanwhile is still held to them', async () => {
    nextHour()
    const made = (await fresh.db.query('select count(*)::int as n from spaces where created_from is not null'))[0]!.n as number
    spaceLimits.spacesMax = made + 1
    const album = fresh.google.add(fakeAlbum('Slow to open', 1))
    const held = fresh.google.holdNext(() => true)
    const slow = from('192.0.2.80', newSpace([album]))
    await held.arrived
    expect((await from('192.0.2.81', newSpace())).status).toBe(201)
    held.release()
    expect(await errorOf(slow)).toEqual([503, 'spaces_closed'])
    // Nothing of the refused try was kept, and the hour's count was given back.
    expect((await fresh.db.query('select count(*)::int as n from spaces where created_from is not null'))[0]!.n).toBe(made + 1)
    expect((await fresh.db.query('select count from rate_limits where bucket = $1', [`spaces-made:${addressKey('192.0.2.80', ADMIN_TOKEN)}`]))[0]?.count ?? 0).toBe(0)
  })

  it('makes every space it makes public, and keeps the operator\'s trusted', async () => {
    nextHour()
    const made = (await (await from('203.0.113.78', newSpace())).json()) as { space: { id: string } }
    const operator = (await (await fresh.admin('/admin/spaces', newSpace())).json()) as { space: { id: string } }
    const kinds = await fresh.db.query('select id, kind from spaces where id = any($1::uuid[])', [[made.space.id, operator.space.id]])
    expect(Object.fromEntries(kinds.map((row) => [row.id, row.kind]))).toEqual({ [made.space.id]: 'public', [operator.space.id]: 'trusted' })
  })

  it('keeps no address in the database, only a keyed hash of its network', async () => {
    nextHour()
    const response = await from('203.0.113.77', newSpace())
    const { space } = (await response.json()) as { space: { id: string } }
    const [row] = await fresh.db.query('select created_from from spaces where id = $1', [space.id])
    expect(row!.created_from).toBe(addressKey('203.0.113.77', ADMIN_TOKEN))
    // HMAC-SHA256 keyed with the admin token: a known vector, and another key gives another value.
    expect(row!.created_from).toBe('0e7deea10e75c1181e02d293ce0d9ae3a5990afede4f947093857f500134764d')
    expect(addressKey('2001:db8:a1:b2c3::1', ADMIN_TOKEN)).toBe('0b9b5666832dfd3d98add44e1c8cd5b90c745f37ad979980bddfe3a8b425b0e2')
    expect(addressKey('203.0.113.77', 'another-admin-token-0123456789')).not.toBe(row!.created_from)
    expect(row!.created_from).not.toBe(createHash('sha256').update('203.0.113.77').digest('hex'))
    expect(JSON.stringify(await fresh.db.query('select * from rate_limits'))).not.toContain('203.0.113.77')
  })
})

describe('addressNetwork', () => {
  it.each([
    ['203.0.113.9', '203.0.113.9'],
    [' 203.0.113.9 ', '203.0.113.9'],
    ['::ffff:203.0.113.9', '203.0.113.9'],
    ['::ffff:cb00:7109', '203.0.113.9'],
    ['2001:db8:a1:b2c3::1', '2001:db8:a1:b200::/56'],
    ['2001:0DB8:00A1:B2FF:ffff:ffff:ffff:ffff', '2001:db8:a1:b200::/56'],
    ['[2001:db8::1]', '2001:db8:0:0::/56'],
    ['fe80::1%en0', 'fe80:0:0:0::/56'],
    ['::1', '0:0:0:0::/56'],
    ['unknown', 'unknown'],
    ['1:2:3', '1:2:3'],
  ])('puts %j in %j', (address, network) => {
    expect(addressNetwork(address)).toBe(network)
  })
})

describe('madePerHour', () => {
  const HOURLY = (bucket: string, max: number) => ({ bucket, max, message: `too many ${bucket}` })
  const counts = async (...buckets: string[]) => {
    const rows = await h.db.query('select bucket, count from rate_limits where bucket like $1', ['made-test:%'])
    return buckets.map((bucket) => rows.find((row) => row.bucket === bucket)?.count ?? 0)
  }
  const made = (limits: { bucket: string; max: number; message: string }[], make: (take: () => Promise<void>) => Promise<unknown>) =>
    madePerHour(h.db, h.clock.now, limits, make)

  it('counts nothing for work that fails before it takes, and puts back what was taken when the write fails', async () => {
    startNewHour()
    const limits = [HOURLY('made-test:a', 2), HOURLY('made-test:b', 2)]

    await expect(made(limits, async () => Promise.reject(new Error('the link did not open')))).rejects.toThrow('the link did not open')
    expect(await counts('made-test:a', 'made-test:b')).toEqual([0, 0])

    const failedWrite = made(limits, async (take) => {
      await take()
      expect(await counts('made-test:a', 'made-test:b')).toEqual([1, 1])
      throw new Error('the write failed')
    })
    await expect(failedWrite).rejects.toThrow('the write failed')
    expect(await counts('made-test:a', 'made-test:b')).toEqual([0, 0])

    await made(limits, (take) => take())
    expect(await counts('made-test:a', 'made-test:b')).toEqual([1, 1])
  })

  it('refuses with the message of the count that is full, before the work when it already is, and keeps nothing of the other count', async () => {
    startNewHour()
    const limits = [HOURLY('made-test:c', 5), HOURLY('made-test:d', 1)]
    let worked = 0
    const work = async (take: () => Promise<void>) => {
      worked += 1
      await take()
    }

    // Both find room when they start; the one that comes second to the write is refused there.
    const together = await Promise.allSettled([made(limits, work), made(limits, work)])
    expect(together.map((result) => result.status).sort()).toEqual(['fulfilled', 'rejected'])
    const refused = together.find((result) => result.status === 'rejected')!.reason as ApiError
    expect([refused.status, refused.code, refused.message]).toEqual([429, 'rate_limited', 'too many made-test:d'])
    expect(worked).toBe(2)
    expect(await counts('made-test:c', 'made-test:d')).toEqual([1, 1])

    await expect(made(limits, work)).rejects.toThrow('too many made-test:d')
    expect(worked).toBe(2)
    expect(await counts('made-test:c', 'made-test:d')).toEqual([1, 1])
  })
})

describe('authentication', () => {
  let space: TestSpace
  let other: TestSpace

  beforeAll(async () => {
    space = await h.createSpace()
    other = await h.createSpace()
  })

  const withAuth = (authorization: string | undefined, member = space.memberIds[0]!) =>
    h.call('GET', '/v1/social', { headers: { ...(authorization !== undefined && { authorization }), 'x-member': member } })

  it('accepts the invite with a member of the space', async () => {
    expect((await withAuth(`Bearer ${space.invite}`)).status).toBe(200)
    expect((await withAuth(`Bearer ${space.invite.toUpperCase().replace(/\..*/, '')}.${space.invite.split('.')[1]}`)).status).toBe(200)
  })

  it.each([
    ['no Authorization header', () => undefined],
    ['another scheme', () => `Basic ${space.invite}`],
    ['the space id alone', () => `Bearer ${space.id}`],
    ['a wrong secret', () => `Bearer ${space.id}.${'A'.repeat(43)}`],
    ['a secret that is one character short', () => `Bearer ${space.invite.slice(0, -1)}`],
    ['the secret of another space', () => `Bearer ${space.id}.${other.invite.split('.')[1]}`],
    ['a space that does not exist', () => `Bearer ${randomUUID()}.${space.invite.split('.')[1]}`],
    ['an id that is not a UUID', () => `Bearer 1 or 1=1.${space.invite.split('.')[1]}`],
    ['an invite with a trailing part', () => `Bearer ${space.invite}.extra`],
  ])('answers 401 for %s', async (_, authorization) => {
    expect(await errorOf(withAuth(authorization()))).toEqual([401, 'unauthorized'])
  })

  it.each([
    ['a member of another space', () => other.memberIds[0]!],
    ['a member that does not exist', () => randomUUID()],
    ['a member id that is not a UUID', () => 'theo'],
  ])('answers 403 for %s', async (_, member) => {
    expect(await errorOf(withAuth(`Bearer ${space.invite}`, member()))).toEqual([403, 'not_member'])
  })

  it('needs X-Member everywhere except when listing the members', async () => {
    const headers = { authorization: `Bearer ${space.invite}` }
    const routes: [string, string][] = [
      ['GET', '/v1/social'],
      ['GET', '/v1/manifest'],
      ['POST', '/v1/manifest/refresh'],
      ['PUT', '/v1/likes/photo-a'],
      ['PUT', '/v1/saves/photo-a'],
      ['PUT', `/v1/comments/${randomUUID()}`],
      ['DELETE', `/v1/comments/${randomUUID()}`],
      ['PUT', `/v1/comments/${randomUUID()}/like`],
      ['PUT', '/v1/captions/photo-a'],
      ['PATCH', '/v1/space'],
      ['PATCH', `/v1/members/${space.memberIds[0]}`],
      ['POST', '/v1/albums'],
      ['DELETE', '/v1/albums/AF1QipFAKE'],
    ]
    for (const [method, path] of routes) {
      const options = method === 'GET' ? { headers } : { headers, body: {} }
      expect(await errorOf(h.call(method, path, options)), `${method} ${path}`).toEqual([403, 'forbidden'])
    }
    expect((await h.call('GET', '/v1/space', { headers })).status).toBe(200)
  })

  it('answers unknown routes with the JSON error shape', async () => {
    expect(await errorOf(h.call('GET', '/nowhere'))).toEqual([404, 'no_route'])
    expect(await errorOf(h.call('GET', '/'))).toEqual([404, 'no_route'])
    expect(await errorOf(space.theo('GET', '/v1/nowhere'))).toEqual([404, 'no_route'])
    expect(await errorOf(space.theo('POST', '/v1/likes/photo-a'))).toEqual([404, 'no_route'])
  })
})

describe('two spaces', () => {
  it('cannot read or write each other', async () => {
    const albumA = fakeAlbum('A only', 2)
    const albumB = fakeAlbum('B only', 3)
    const a = await h.createSpace([albumA])
    const b = await h.createSpace([albumB])
    const commentId = randomUUID()
    await b.theo('PUT', '/v1/likes/shared-key')
    await b.theo('PUT', '/v1/saves/shared-key')
    await b.theo('PUT', `/v1/comments/${commentId}`, { body: { photo: 'shared-key', text: 'B says hi' } })
    await b.theo('PUT', '/v1/captions/shared-key', { body: { text: 'B caption' } })
    await b.theo('PATCH', '/v1/space', { body: { bio: 'B bio' } })
    const bBefore = await (await b.iris('GET', '/v1/social')).json()

    // A's invite with B's member id gets nowhere.
    const mixed = { authorization: `Bearer ${a.invite}`, 'x-member': b.memberIds[0]! }
    expect(await errorOf(h.call('GET', '/v1/social', { headers: mixed }))).toEqual([403, 'not_member'])
    expect(await errorOf(h.call('PUT', '/v1/likes/shared-key', { headers: mixed }))).toEqual([403, 'not_member'])

    // A reads only its own data, also for the same photo key and the same comment id.
    expect(await (await a.theo('GET', '/v1/social')).json()).toEqual({ cursor: 0, likes: [], saves: [], comments: [], commentLikes: [], captions: [] })
    expect(((await (await a.theo('GET', '/v1/space')).json()) as { bio: string }).bio).toBe('')
    expect(((await (await a.theo('GET', '/v1/manifest')).json()) as Manifest).albums.map((album) => album.title)).toEqual(['A only'])

    // A cannot touch B's comment or member; the same comment id is simply free in A.
    expect(await errorOf(a.theo('DELETE', `/v1/comments/${commentId}`))).toEqual([404, 'not_found'])
    expect(await errorOf(a.theo('PUT', `/v1/comments/${commentId}/like`))).toEqual([404, 'not_found'])
    expect(await errorOf(a.theo('PATCH', `/v1/members/${b.memberIds[0]}`, { body: { name: 'Mallory' } }))).toEqual([404, 'not_found'])
    expect((await a.theo('PUT', `/v1/comments/${commentId}`, { body: { photo: 'shared-key', text: 'A says hi' } })).status).toBe(201)
    await a.theo('PUT', '/v1/likes/shared-key')
    await a.theo('PUT', '/v1/captions/shared-key', { body: { text: 'A caption' } })
    await a.theo('POST', '/v1/manifest/refresh')

    // Nothing A did is visible in B.
    expect(await (await b.iris('GET', '/v1/social')).json()).toEqual(bBefore)
    const bSpace = (await (await b.iris('GET', '/v1/space')).json()) as { bio: string; members: { name: string }[] }
    expect([bSpace.bio, bSpace.members[0]!.name]).toEqual(['B bio', 'Theo'])
    expect(((await (await b.theo('GET', '/v1/manifest')).json()) as Manifest).photos).toHaveLength(3)
  })

  it('can hold the same album without sharing its rows', async () => {
    const album = fakeAlbum('Shared album', 2)
    const a = await h.createSpace([album])
    const b = await h.createSpace([album])
    await a.theo('GET', '/v1/manifest')
    album.photos.pop()
    await a.theo('POST', '/v1/manifest/refresh')

    expect(((await (await b.theo('GET', '/v1/manifest')).json()) as Manifest).photos).toHaveLength(1)
    const rows = await h.db.query('select space_id from album_items where album_id = $1', [album.id])
    expect(rows.map((row) => row.space_id).sort()).toEqual([a.id, b.id].sort())
  })
})

describe('space and member profiles', () => {
  it('update the given fields and leave the rest', async () => {
    const space = await h.createSpace()

    const patched = await space.theo('PATCH', '/v1/space', {
      body: { name: ' Theo & Iris ', handle: 'theo.and.iris', bio: 'quack', avatarKey: 'photo-a', anniversary: '2031-03-09' },
    })
    expect(await patched.json()).toMatchObject({ name: 'Theo & Iris', handle: 'theo.and.iris', bio: 'quack', avatarKey: 'photo-a', anniversary: '2031-03-09' })

    const cleared = await space.iris('PATCH', '/v1/space', { body: { avatarKey: null, anniversary: null } })
    expect(await cleared.json()).toMatchObject({ name: 'Theo & Iris', bio: 'quack', avatarKey: null, anniversary: null })

    const member = await space.iris('PATCH', `/v1/members/${space.memberIds[1]!.toUpperCase()}`, { body: { name: 'Iris D.', avatarKey: 'photo-b' } })
    expect(await member.json()).toEqual({ id: space.memberIds[1], name: 'Iris D.', handle: 'iris', avatarKey: 'photo-b' })

    const seen = (await (await space.theo('GET', '/v1/space')).json()) as { members: unknown[] }
    expect(seen.members).toEqual([
      { id: space.memberIds[0], name: 'Theo', handle: 'theo', avatarKey: null },
      { id: space.memberIds[1], name: 'Iris D.', handle: 'iris', avatarKey: 'photo-b' },
    ])
  })

  it('take the anniversary away again when it is sent as null', async () => {
    const space = await h.createSpace()
    await space.theo('PATCH', '/v1/space', { body: { bio: 'since', anniversary: '2031-03-09' } })

    const cleared = await space.theo('PATCH', '/v1/space', { body: { anniversary: null } })

    expect(cleared.status).toBe(200)
    expect(await cleared.json()).toMatchObject({ bio: 'since', anniversary: null })
    expect(await (await space.iris('GET', '/v1/space')).json()).toMatchObject({ bio: 'since', anniversary: null })
  })

  it.each([
    ['an empty patch', {}],
    ['only unknown fields', { secret_hash: 'x' }],
    ['an empty name', { name: '' }],
    ['a handle with spaces', { handle: 'theo and iris' }],
    ['a bio over 150 characters', { bio: 'x'.repeat(151) }],
    ['a name with a NUL character', { name: 'The\u0000o' }],
    ['a bio with half an emoji', { bio: 'quack \ud83e' }],
    ['an anniversary that is not a date', { anniversary: '14 June' }],
    ['an avatar that is not a photo key', { avatarKey: 'a b' }],
  ])('reject %s', async (_, body) => {
    const space = await h.createSpace()
    expect(await errorOf(space.theo('PATCH', '/v1/space', { body }))).toEqual([400, 'invalid_request'])
  })

  it('reject a member patch without fields or with a field members do not have', async () => {
    const space = await h.createSpace()
    const path = `/v1/members/${space.memberIds[0]}`
    expect(await errorOf(space.theo('PATCH', path, { body: {} }))).toEqual([400, 'invalid_request'])
    expect(await errorOf(space.theo('PATCH', path, { body: { bio: 'x' } }))).toEqual([400, 'invalid_request'])
    expect(await errorOf(space.theo('PATCH', '/v1/members/me', { body: { name: 'x' } }))).toEqual([400, 'invalid_request'])
    expect(await errorOf(space.theo('PATCH', path, { body: { name: 'Ir\u0000is' } }))).toEqual([400, 'invalid_request'])
  })

  it('name members that have no Latin letters', async () => {
    const response = await h.admin('/admin/spaces', { name: '鸭子', members: [{ name: '伟' }, { name: 'Élaine B' }], albumUrls: [] })
    const { space } = (await response.json()) as { space: { handle: string; members: { handle: string }[] } }
    expect([space.handle, ...space.members.map((m) => m.handle)]).toEqual(['us', 'member1', 'laine_b'])
  })
})

describe('POST /v1/albums', () => {
  it('adds the album and returns the manifest version that includes it', async () => {
    const first = fakeAlbum('First', 2)
    const second = fakeAlbum('Second', 3)
    const space = await h.createSpace([first])
    await space.theo('GET', '/v1/manifest')

    const response = await space.theo('POST', '/v1/albums', { body: { url: h.google.add(second) } })
    const added = (await response.json()) as { album: unknown; version: string }

    expect(response.status).toBe(200)
    expect(added.album).toEqual({ id: second.id, title: 'Second', count: 3 })
    const manifest = (await (await space.iris('GET', '/v1/manifest')).json()) as Manifest
    expect(manifest.version).toBe(added.version)
    expect(manifest.albums.map((album) => album.title)).toEqual(['First', 'Second'])
    expect(manifest.photos).toHaveLength(5)
  })

  it('can be repeated without duplicating the album', async () => {
    const album = fakeAlbum('Twice', 2)
    const space = await h.createSpace([album])

    const response = await space.theo('POST', '/v1/albums', { body: { url: shareUrl(album) } })

    expect(response.status).toBe(200)
    const manifest = (await (await space.theo('GET', '/v1/manifest')).json()) as Manifest
    expect(manifest.albums).toHaveLength(1)
  })

  it('rejects a link that is not a shared album', async () => {
    const space = await h.createSpace()
    expect(await errorOf(space.theo('POST', '/v1/albums', { body: { url: 'https://example.com/a' } }))).toEqual([400, 'invalid_album_url'])
    expect(await errorOf(space.theo('POST', '/v1/albums', { body: { url: UNKNOWN_SHORT_LINK } }))).toEqual([400, 'invalid_album_url'])
    expect(await errorOf(space.theo('POST', '/v1/albums', { body: {} }))).toEqual([400, 'invalid_request'])
  })

  it('adds an album from the short link the Photos app gives, as a share sheet writes it', async () => {
    const album = fakeAlbum('From the phone', 2)
    const space = await h.createSpace()
    const short = h.google.shorten(h.google.add(album))

    const response = await space.theo('POST', '/v1/albums', { body: { url: `Shared album: ${short}` } })

    expect(response.status).toBe(200)
    expect(await h.db.query('select share_url from albums where space_id = $1', [space.id])).toEqual([{ share_url: shareUrl(album) }])
  })

  it('answers 502, not "bad link", when Google does not redirect the short link', async () => {
    const space = await h.createSpace()
    const short = h.google.shorten(h.google.add(fakeAlbum('Not followed', 2)))
    neverRedirect()

    expect(await errorOf(space.theo('POST', '/v1/albums', { body: { url: short } }))).toEqual([502, 'google_unavailable'])
  })

  // The app would word `invalid_album_url` as "That link doesn't open a shared Google Photos
  // album", about a link that opened one a moment before.
  it('does not blame the new link for another album of the space that is gone, when Google ran out of time on the new one', async () => {
    const dead = fakeAlbum('Unshared', 2)
    const slow = fakeAlbum('Slow', 3)
    const space = await h.createSpace([dead])
    h.google.remove(dead)
    // The link is checked with one look at the album page; the scrape that follows looks again.
    let looks = 0
    h.google.hangNext((request) => request.url.pathname === `/share/${slow.id}` && ++looks === 2)

    const response = space.theo('POST', '/v1/albums', { body: { url: h.google.add(slow) } })

    expect(await errorOf(response)).toEqual([502, 'google_unavailable'])
    expect(await h.db.query('select id from albums where space_id = $1', [space.id])).toEqual([{ id: dead.id }])
  })

  it('takes a new album in although another album of the space no longer works', async () => {
    const dead = fakeAlbum('Unshared', 2)
    const fresh = fakeAlbum('Fresh', 3)
    const space = await h.createSpace([dead])
    await space.theo('GET', '/v1/manifest')
    h.google.remove(dead)

    const response = await space.theo('POST', '/v1/albums', { body: { url: h.google.add(fresh) } })
    const added = (await response.json()) as { version: string }

    expect(response.status).toBe(200)
    const manifest = (await (await space.theo('GET', '/v1/manifest')).json()) as Manifest
    expect(manifest.version).toBe(added.version)
    expect(manifest.albums.map((album) => album.title)).toEqual(['Unshared', 'Fresh'])
    expect(manifest.photos).toHaveLength(5)
  })

  it('does not keep a new album that passes the first look but cannot be scraped', async () => {
    const first = fakeAlbum('Fine', 2)
    const broken = fakeAlbum('Breaks', 3)
    const space = await h.createSpace([first])
    const { version } = (await (await space.theo('GET', '/v1/manifest')).json()) as Manifest
    // The link is checked with one look at the album page; the scrape that follows looks again.
    let looks = 0
    const secondLook = (request: SeenRequest) => request.url.pathname === `/share/${broken.id}` && ++looks === 2
    h.google.interceptNext(secondLook, () => new Response('not found', { status: 404 }))

    const response = space.theo('POST', '/v1/albums', { body: { url: h.google.add(broken) } })

    expect(await errorOf(response)).toEqual([400, 'invalid_album_url'])
    expect(await h.db.query('select id from albums where space_id = $1', [space.id])).toEqual([{ id: first.id }])
    // Nothing is left behind to fail the next refresh, and the album can simply be added again.
    first.photos.push(fakePhoto())
    const refreshed = (await (await space.theo('POST', '/v1/manifest/refresh')).json()) as { version: string; failed: unknown[] }
    expect(refreshed.failed).toEqual([])
    expect(refreshed.version).not.toBe(version)
    expect((await space.theo('POST', '/v1/albums', { body: { url: shareUrl(broken) } })).status).toBe(200)
  })

  it('keeps an album that was already there when adding it again fails', async () => {
    const album = fakeAlbum('Flaky', 2)
    const space = await h.createSpace([album])
    await space.theo('GET', '/v1/manifest')
    let looks = 0
    const secondLook = (request: SeenRequest) => request.url.pathname === `/share/${album.id}` && ++looks === 2
    h.google.interceptNext(secondLook, () => new Response('not found', { status: 404 }))

    expect(await errorOf(space.theo('POST', '/v1/albums', { body: { url: shareUrl(album) } }))).toEqual([400, 'invalid_album_url'])

    expect(((await (await space.theo('GET', '/v1/manifest')).json()) as Manifest).photos).toHaveLength(2)
  })

  it('holds at most five albums per space', async () => {
    const albums = Array.from({ length: 6 }, (_, i) => fakeAlbum(`Album ${i + 1}`, 1))
    const space = await h.createSpace(albums.slice(0, 4))
    const add = (url: string) => space.theo('POST', '/v1/albums', { body: { url } })

    expect((await add(h.google.add(albums[4]!))).status).toBe(200)
    expect(await errorOf(add(h.google.add(albums[5]!)))).toEqual([409, 'conflict'])
    // One that is already in the space can still be sent again.
    expect((await add(shareUrl(albums[0]!))).status).toBe(200)

    const rows = await h.db.query('select id from albums where space_id = $1', [space.id])
    expect(rows).toHaveLength(5)
  })

  it('allows ten album changes an hour per space', async () => {
    startNewHour()
    const album = fakeAlbum('Again and again', 1)
    const space = await h.createSpace([album])
    const add = async () => (await space.theo('POST', '/v1/albums', { body: { url: shareUrl(album) } })).status

    const statuses = []
    for (let i = 0; i < 11; i++) statuses.push(await add())

    expect(statuses).toEqual([...Array.from({ length: 10 }, () => 200), 429])
    const requestsBefore = h.google.requests.length
    expect(await errorOf(space.iris('DELETE', `/v1/albums/${album.id}`))).toEqual([429, 'rate_limited'])
    expect(h.google.requests.length).toBe(requestsBefore)

    h.clock.now += HOUR
    expect(await add()).toBe(200)
  })

  it('does not count a try that failed, or a removal of nothing, as one of the ten', async () => {
    startNewHour()
    const album = fakeAlbum('After some tries', 1)
    const space = await h.createSpace([album])
    const add = (url: string) => space.theo('POST', '/v1/albums', { body: { url } })
    const short = h.google.shorten(shareUrl(album))
    for (let i = 0; i < 6; i++) {
      neverRedirect()
      expect(await errorOf(add(short))).toEqual([502, 'google_unavailable'])
      expect(await errorOf(add(UNKNOWN_SHORT_LINK))).toEqual([400, 'invalid_album_url'])
      expect(await errorOf(space.theo('DELETE', '/v1/albums/AF1QipFAKEUNKNOWN'))).toEqual([404, 'not_found'])
    }

    const statuses = []
    for (let i = 0; i < 11; i++) statuses.push((await add(short)).status)

    expect(statuses).toEqual([...Array.from({ length: 10 }, () => 200), 429])
  })

  it('holds a space to thirty tries at adding an album an hour, so nobody has the server ask Google without end', async () => {
    startNewHour()
    const space = await h.createSpace()
    const add = () => space.theo('POST', '/v1/albums', { body: { url: UNKNOWN_SHORT_LINK } })
    for (let i = 0; i < 30; i++) expect((await add()).status).toBe(400)
    const asked = h.google.requests.length

    expect(await errorOf(add())).toEqual([429, 'rate_limited'])
    expect(h.google.requests.length).toBe(asked)
    // A body that cannot be an album link at all is not a try.
    expect(await errorOf(space.theo('POST', '/v1/albums', { body: {} }))).toEqual([400, 'invalid_request'])

    h.clock.now += HOUR
    expect((await add()).status).toBe(400)
  })

  it('lets changes that arrive together make ten between them', async () => {
    startNewHour()
    const album = fakeAlbum('All at once', 1)
    const space = await h.createSpace([album])

    const responses = await Promise.all(Array.from({ length: 13 }, () => space.theo('POST', '/v1/albums', { body: { url: shareUrl(album) } })))

    expect(responses.map((response) => response.status).sort()).toEqual([...Array.from({ length: 10 }, () => 200), 429, 429, 429])
  })

  // Until the count was taken once the link had opened, twelve links that did not open held
  // the ten while Google was asked, and good links sent at the same moment were turned away.
  it('turns no album away for links beside it that do not open', async () => {
    startNewHour()
    const albums = Array.from({ length: 3 }, (_, i) => fakeAlbum(`Beside bad links ${i}`, 1))
    const space = await h.createSpace()
    const urls = [...Array.from({ length: 12 }, () => UNKNOWN_SHORT_LINK), ...albums.map((album) => h.google.add(album))]

    const responses = await Promise.all(urls.map((url) => space.theo('POST', '/v1/albums', { body: { url } })))

    expect(responses.map((response) => response.status)).toEqual([...Array.from({ length: 12 }, () => 400), 200, 200, 200])
    expect(await h.db.query('select count from rate_limits where bucket = $1', [`albums-changed:${space.id}`])).toEqual([{ count: 3 }])
  })

  it('starts counting anew: what the limit it replaces had counted locks no space out', async () => {
    startNewHour()
    const album = fakeAlbum('Unlocked', 1)
    const space = await h.createSpace([album])
    await setCount(`albums:${space.id}`, 99)

    expect((await space.theo('POST', '/v1/albums', { body: { url: shareUrl(album) } })).status).toBe(200)
  })
})

describe('a space made without an album', () => {
  const from = (ip: string, body: unknown) => h.call('POST', '/v1/spaces', { body, headers: { 'x-real-ip': ip } })

  // A new hour, so that the spaces made here are counted on their own.
  beforeAll(() => {
    const hour = 3_600_000
    h.clock.now = Math.ceil((h.clock.now + 1) / hour) * hour
  })

  /** A couple who start Pond for something other than the photo feed. */
  async function couple(ip: string) {
    const response = await from(ip, newSpace())
    expect(response.status).toBe(201)
    const { space, invite } = (await response.json()) as { space: { id: string; members: { id: string }[] }; invite: string }
    const as = (member: number) => (method: string, path: string, body?: unknown, headers: Record<string, string> = {}) =>
      h.call(method, path, { body, headers: { authorization: `Bearer ${invite}`, 'x-member': space.members[member]!.id, ...headers } })
    return { space, first: as(0), second: as(1) }
  }

  it('is created with both members and nothing to scrape', async () => {
    const requestsBefore = h.google.requests.length
    const { space } = await couple('203.0.113.60')

    expect(space.members).toHaveLength(2)
    expect(await h.db.query('select 1 from albums where space_id = $1', [space.id])).toEqual([])
    expect(h.google.requests.length).toBe(requestsBefore)
  })

  it('has a photo list with no albums and no photos, and Google is never asked for it', async () => {
    const { first, second } = await couple('203.0.113.61')
    const requestsBefore = h.google.requests.length

    const response = await first('GET', '/v1/manifest')
    const manifest = (await response.json()) as Manifest

    expect(response.status).toBe(200)
    expect(manifest.albums).toEqual([])
    expect(manifest.photos).toEqual([])
    // The phone that asks again is told nothing changed, as for any other space.
    const again = await second('GET', '/v1/manifest', undefined, { 'if-none-match': response.headers.get('etag')! })
    expect(again.status).toBe(304)
    // A pull to refresh, and the refresh a stale list starts by itself, find nothing to read.
    expect(await (await first('POST', '/v1/manifest/refresh')).json()).toMatchObject({ version: manifest.version, failed: [] })
    h.clock.now += 16 * 60_000
    expect((await second('GET', '/v1/manifest')).status).toBe(200)
    await h.settle()
    expect(((await (await second('GET', '/v1/manifest')).json()) as Manifest).albums).toEqual([])
    expect(h.google.requests.length).toBe(requestsBefore)
  })

  it('takes its first album later, and the photo list then holds its photos', async () => {
    const { first, second } = await couple('203.0.113.62')
    const empty = (await (await first('GET', '/v1/manifest')).json()) as Manifest
    const album = fakeAlbum('Linked later', 4)

    const response = await first('POST', '/v1/albums', { url: h.google.add(album) })
    const added = (await response.json()) as { album: unknown; version: string }

    expect(response.status).toBe(200)
    expect(added.album).toEqual({ id: album.id, title: 'Linked later', count: 4 })
    expect(added.version).not.toBe(empty.version)
    const manifest = (await (await second('GET', '/v1/manifest')).json()) as Manifest
    expect(manifest.version).toBe(added.version)
    expect(manifest.albums).toEqual([{ id: album.id, title: 'Linked later', count: 4 }])
    expect(manifest.photos.map((p) => p.key)).toEqual(album.photos.map((p) => p.key))
  })

  it('takes its first album before anyone asked for the photo list', async () => {
    const { first } = await couple('203.0.113.63')
    const album = fakeAlbum('Linked first', 2)

    expect((await first('POST', '/v1/albums', { url: h.google.add(album) })).status).toBe(200)

    expect(((await (await first('GET', '/v1/manifest')).json()) as Manifest).photos).toHaveLength(2)
  })

  it('keeps no album and stays usable when the link it is given cannot be read', async () => {
    const { space, first } = await couple('203.0.113.64')
    await first('GET', '/v1/manifest')

    expect(await errorOf(first('POST', '/v1/albums', { url: 'https://example.com/share/AF1QipFAKE?key=k' }))).toEqual([400, 'invalid_album_url'])

    expect(await h.db.query('select 1 from albums where space_id = $1', [space.id])).toEqual([])
    expect(((await (await first('GET', '/v1/manifest')).json()) as Manifest).albums).toEqual([])
  })

  it('is back to an empty photo list when its only album is taken out', async () => {
    const { first } = await couple('203.0.113.65')
    const album = fakeAlbum('Only one', 3)
    await first('POST', '/v1/albums', { url: h.google.add(album) })

    expect((await first('DELETE', `/v1/albums/${album.id}`)).status).toBe(200)

    const manifest = (await (await first('GET', '/v1/manifest')).json()) as Manifest
    expect(manifest.albums).toEqual([])
    expect(manifest.photos).toEqual([])
  })
})

describe('DELETE /v1/albums/:id', () => {
  it('takes the album and its photos out of the feed without asking Google', async () => {
    const kept = fakeAlbum('Kept', 3)
    const dead = fakeAlbum('Unshared', 2)
    const space = await h.createSpace([kept, dead])
    const before = (await (await space.theo('GET', '/v1/manifest')).json()) as Manifest
    await space.theo('PUT', `/v1/likes/${dead.photos[0]!.key}`)
    h.google.remove(dead)
    const requestsBefore = h.google.requests.length

    const response = await space.iris('DELETE', `/v1/albums/${dead.id}`)
    const removed = (await response.json()) as { version: string }

    expect(response.status).toBe(200)
    expect(h.google.requests.length).toBe(requestsBefore)
    const manifest = (await (await space.theo('GET', '/v1/manifest')).json()) as Manifest
    expect(manifest.version).toBe(removed.version)
    expect(manifest.version).not.toBe(before.version)
    expect(manifest.generatedAt).toBe(before.generatedAt)
    expect(manifest.albums).toEqual([{ id: kept.id, title: 'Kept', count: 3 }])
    expect(manifest.photos.map((p) => p.key)).toEqual(kept.photos.map((p) => p.key))
    expect(await h.db.query('select 1 from album_items where space_id = $1 and album_id = $2', [space.id, dead.id])).toEqual([])
    // Likes stay with the photo key, in case the photo comes back in another album.
    expect(((await (await space.theo('GET', '/v1/social')).json()) as { likes: unknown[] }).likes).toHaveLength(1)
    // With the dead album gone, checking for new photos is clean again.
    expect(await (await space.theo('POST', '/v1/manifest/refresh')).json()).toMatchObject({ failed: [] })
  })

  it('works before the first manifest was built', async () => {
    const one = fakeAlbum('One', 1)
    const two = fakeAlbum('Two', 2)
    const space = await h.createSpace([one, two])

    const response = await space.theo('DELETE', `/v1/albums/${one.id}`)

    expect([response.status, await response.json()]).toEqual([200, { version: null }])
    expect(((await (await space.theo('GET', '/v1/manifest')).json()) as Manifest).albums.map((album) => album.title)).toEqual(['Two'])
  })

  it('answers 404 for an album the space does not have', async () => {
    const mine = fakeAlbum('Mine', 1)
    const theirs = fakeAlbum('Theirs', 1)
    const space = await h.createSpace([mine])
    const other = await h.createSpace([theirs])

    expect(await errorOf(space.theo('DELETE', `/v1/albums/${theirs.id}`))).toEqual([404, 'not_found'])
    expect(await errorOf(space.theo('DELETE', '/v1/albums/AF1QipFAKEUNKNOWN'))).toEqual([404, 'not_found'])
    expect(await errorOf(space.theo('DELETE', '/v1/albums/not%20an%20id'))).toEqual([400, 'invalid_request'])
    expect(((await (await other.theo('GET', '/v1/manifest')).json()) as Manifest).photos).toHaveLength(1)
  })
})
