import { randomUUID } from 'node:crypto'
import { describe, expect, it, vi } from 'vitest'
import { buildApp } from '../src/app.js'
import { previewDb } from '../src/preview.js'
import { FakeGoogle, fakeAlbum } from './support/fake-google.js'
import { ADMIN_TOKEN } from './support/harness.js'

/** How many Postgres instances have been booted in this file. */
const booted = vi.hoisted(() => ({ count: 0 }))

vi.mock('@electric-sql/pglite', async (importOriginal) => {
  const actual = await importOriginal<typeof import('@electric-sql/pglite')>()
  class CountedPGlite extends actual.PGlite {
    constructor(...args: ConstructorParameters<typeof actual.PGlite>) {
      super(...args)
      booted.count++
    }
  }
  return { ...actual, PGlite: CountedPGlite }
})

const SECRET = 'preview-secret-0123456789abcdefghijklmnop'
const clock = { now: Date.UTC(2033, 0, 1) }

/** One start of the function: a fresh memory, the same seed. */
function coldStart(google: FakeGoogle, seed: unknown) {
  const outside = { fetch: google.fetch, now: () => clock.now, background: () => {}, adminToken: ADMIN_TOKEN }
  const app = buildApp({ ...outside, db: previewDb(JSON.stringify(seed), outside), preview: true })
  return (method: string, path: string, headers: Record<string, string> = {}) => app.request(path, { method, headers })
}

/** A seed for a space without albums, under an invite of its own. */
function seedOfTwo() {
  return { invite: `${randomUUID()}.${SECRET}`, space: { name: 'The Ducks', members: [{ name: 'Theo' }, { name: 'Iris' }], albumUrls: [] } }
}

// Every cold start boots a Postgres, which takes a second or more on a busy machine.
describe('a preview without a database', { timeout: 30_000 }, () => {
  it('comes back as the same space, with the same people, after every restart', async () => {
    const google = new FakeGoogle()
    const invite = `${randomUUID().toUpperCase()}.${SECRET}`
    const seed = {
      invite,
      space: { name: 'The Ducks', members: [{ name: 'Theo' }, { name: 'Iris' }], albumUrls: [google.add(fakeAlbum('Preview', 3))] },
    }
    const authorization = `Bearer ${invite}`

    const first = coldStart(google, seed)
    const space = (await (await first('GET', '/v1/space', { authorization })).json()) as { id: string; members: { id: string; name: string }[] }
    const theo = { authorization, 'x-member': space.members[0]!.id }
    const manifest = (await (await first('GET', '/v1/manifest', theo)).json()) as { photos: unknown[] }
    expect((await first('PUT', '/v1/likes/photo-a', theo)).status).toBe(200)

    expect(space.id).toBe(invite.split('.')[0]!.toLowerCase())
    expect(space.members.map((member) => member.name)).toEqual(['Theo', 'Iris'])
    expect(manifest.photos).toHaveLength(3)

    const second = coldStart(google, seed)
    const again = (await (await second('GET', '/v1/space', { authorization })).json()) as typeof space
    const social = (await (await second('GET', '/v1/social', theo)).json()) as { likes: unknown[] }

    expect(again).toEqual(space)
    // What a preview gives up: nothing written survives a restart.
    expect(social.likes).toEqual([])
  })

  it('refuses any other invite', async () => {
    const google = new FakeGoogle()
    const spaceId = randomUUID()
    const call = coldStart(google, { invite: `${spaceId}.${SECRET}`, space: { name: 'The Ducks', members: [{ name: 'Theo' }], albumUrls: [] } })

    expect((await call('GET', '/v1/space', { authorization: `Bearer ${spaceId}.${SECRET}x` })).status).toBe(401)
    expect((await call('GET', '/v1/space', { authorization: `Bearer ${randomUUID()}.${SECRET}` })).status).toBe(401)
  })

  it('rejects a malformed seed before serving anything', () => {
    const google = new FakeGoogle()
    const space = { name: 'The Ducks', members: [{ name: 'Theo' }], albumUrls: [] }
    expect(() => coldStart(google, { invite: `${randomUUID()}.short`, space })).toThrow()
    expect(() => coldStart(google, { invite: `not-a-uuid.${SECRET}`, space })).toThrow()
    expect(() => coldStart(google, { invite: `${randomUUID()}.${SECRET}`, space: { ...space, members: [] } })).toThrow()
  })

  it('tries again after a start that failed, without booting Postgres again', async () => {
    const google = new FakeGoogle()
    const album = fakeAlbum('Late', 2)
    const url = google.add(album)
    const invite = `${randomUUID()}.${SECRET}`
    let failing = true
    const flaky = new FakeGoogle()
    const outside = {
      fetch: ((input, init) => (failing ? Promise.reject(new Error('offline')) : google.fetch(input, init))) as typeof flaky.fetch,
      now: () => Date.UTC(2033, 0, 1),
      background: () => {},
      adminToken: ADMIN_TOKEN,
    }
    const seed = { invite, space: { name: 'The Ducks', members: [{ name: 'Theo' }], albumUrls: [url] } }
    const app = buildApp({ ...outside, db: previewDb(JSON.stringify(seed), outside) })
    const headers = { authorization: `Bearer ${invite}` }
    const bootedBefore = booted.count

    // Anyone can cause a start: a made-up invite is enough to reach the database.
    const stranger = { authorization: `Bearer ${randomUUID()}.${SECRET}` }
    for (let i = 0; i < 3; i++) expect((await app.request('/v1/space', { headers: stranger })).status).toBeGreaterThanOrEqual(500)
    expect((await app.request('/v1/space', { headers })).status).toBeGreaterThanOrEqual(500)
    failing = false
    expect((await app.request('/v1/space', { headers })).status).toBe(200)
    expect((await app.request('/v1/space', { headers: stranger })).status).toBe(401)

    expect(booted.count - bootedBefore).toBe(1)
  })

  it('keeps handing out later places in the stream of changes after a restart', async () => {
    const google = new FakeGoogle()
    const seed = seedOfTwo()
    const authorization = `Bearer ${seed.invite}`
    const pull = async (call: ReturnType<typeof coldStart>, member: string, since: number) =>
      (await (await call('GET', `/v1/social?since=${since}`, { authorization, 'x-member': member })).json()) as { cursor: number; likes: { photo: string }[] }

    const first = coldStart(google, seed)
    const space = (await (await first('GET', '/v1/space', { authorization })).json()) as { members: { id: string }[] }
    const [theo, iris] = space.members.map((member) => member.id) as [string, string]
    for (const photo of ['a', 'b', 'c']) await first('PUT', `/v1/likes/photo-${photo}`, { authorization, 'x-member': iris })
    const held = (await pull(first, theo, 0)).cursor

    // The function restarts a minute later; Theo's phone still holds its place.
    clock.now += 60_000
    const second = coldStart(google, seed)
    expect((await second('PUT', '/v1/likes/photo-d', { authorization, 'x-member': iris })).status).toBe(200)

    const news = await pull(second, theo, held)
    expect(news.likes.map((like) => like.photo)).toEqual(['photo-d'])
    expect(news.cursor).toBeGreaterThan(held)
    expect(Number.isSafeInteger(news.cursor) && String(news.cursor).length <= 15).toBe(true)
  })

  it('does not rotate its invite, which the seed would bring back at the next restart', async () => {
    const google = new FakeGoogle()
    const seed = seedOfTwo()
    const call = coldStart(google, seed)
    const spaceId = seed.invite.split('.')[0]!
    const admin = { authorization: `Bearer ${ADMIN_TOKEN}` }

    const response = await call('POST', `/admin/spaces/${spaceId}/invite`, admin)

    expect(response.status).toBe(409)
    expect(await response.json()).toMatchObject({ error: { code: 'conflict', message: expect.stringContaining('PREVIEW_SEED') } })
    expect((await call('GET', '/v1/space', { authorization: `Bearer ${seed.invite}` })).status).toBe(200)
    expect((await call('POST', `/admin/spaces/${spaceId}/invite`)).status).toBe(401)
  })
})
