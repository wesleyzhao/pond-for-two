import { randomBytes, randomUUID } from 'node:crypto'
import { PGlite } from '@electric-sql/pglite'
import { inviteFor } from '../../src/auth.js'
import { buildApp } from '../../src/app.js'
import type { Db } from '../../src/db/db.js'
import { applySchema } from '../../src/db/migrate.js'
import { pgliteDb } from '../../src/db/pglite.js'
import type { Deps } from '../../src/deps.js'
import { FakeClock } from './fake-clock.js'
import { type FakeAlbum, FakeGoogle } from './fake-google.js'

export const ADMIN_TOKEN = 'test-admin-token-0123456789abcdef'

export interface CallOptions {
  body?: unknown
  headers?: Record<string, string>
}

/** Sends a request as one member of one space. */
export type MemberCall = (method: string, path: string, options?: CallOptions) => Promise<Response>

export interface TestSpace {
  id: string
  invite: string
  memberIds: string[]
  /** The first and second member. */
  theo: MemberCall
  iris: MemberCall
}

export interface Harness {
  db: Db
  google: FakeGoogle
  /** The app's clock, which Google's answers and every timeout run on too; tests move it by assigning. */
  clock: FakeClock
  call(method: string, path: string, options?: CallOptions): Promise<Response>
  /** A request exactly as given, for bodies that are not JSON. */
  request(path: string, init: RequestInit): Promise<Response>
  admin(path: string, body?: unknown): Promise<Response>
  createSpace(albums?: FakeAlbum[]): Promise<TestSpace>
  /** A space as code from before kinds of space wrote it: only the columns that code knew. */
  oldSpace(): Promise<TestSpace>
  /** Waits until everything handed to the background hook has finished. */
  settle(): Promise<void>
  backgroundTasks(): number
}

export interface HarnessSettings extends Pick<Deps, 'minBuild' | 'recordsNeedDevice'> {
  /** Starts from this schema text instead of migrating to the current one. */
  schema?: string
  /** Puts something between the app and its database, to count or to disturb what it sends. */
  wrapDb?: (db: Db) => Db
}

/** The whole app on an in-memory Postgres and a synthetic Google, already migrated. */
export async function createHarness({ schema, wrapDb, ...settings }: HarnessSettings = {}): Promise<Harness> {
  const db = pgliteDb(new PGlite())
  const clock = new FakeClock(Date.UTC(2033, 0, 1))
  const google = new FakeGoogle(clock)
  const background: Promise<unknown>[] = []
  const app = buildApp({
    db: wrapDb?.(db) ?? db,
    fetch: google.fetch,
    now: () => clock.now,
    timeout: clock.timeout,
    background: (task) => void background.push(task),
    adminToken: ADMIN_TOKEN,
    ...settings,
  })

  const call: Harness['call'] = async (method, path, options = {}) =>
    app.request(path, {
      method,
      headers: { ...(options.body !== undefined && { 'content-type': 'application/json' }), ...options.headers },
      ...(options.body !== undefined && { body: JSON.stringify(options.body) }),
    })

  const admin: Harness['admin'] = (path, body) =>
    call('POST', path, { body, headers: { authorization: `Bearer ${ADMIN_TOKEN}` } })

  if (schema !== undefined) {
    await applySchema(db, schema)
  } else {
    const migrated = await admin('/admin/migrate')
    if (migrated.status !== 200) throw new Error(`migration failed: ${await migrated.text()}`)
  }

  return {
    db,
    google,
    clock,
    call,
    request: async (path, init) => app.request(path, init),
    admin,
    backgroundTasks: () => background.length,
    settle: async () => {
      while (background.length > 0) await background.shift()
    },
    createSpace: async (albums = []) => {
      const response = await admin('/admin/spaces', {
        name: 'Test Ducks',
        members: [{ name: 'Theo' }, { name: 'Iris' }],
        albumUrls: albums.map((album) => google.add(album)),
      })
      if (response.status !== 201) throw new Error(`space creation failed: ${await response.text()}`)
      const { space, invite } = (await response.json()) as { space: { id: string; members: { id: string }[] }; invite: string }
      const memberIds = space.members.map((member) => member.id)
      const as =
        (memberId: string): MemberCall =>
        (method, path, options = {}) =>
          call(method, path, {
            ...options,
            headers: { authorization: `Bearer ${invite}`, 'x-member': memberId, ...options.headers },
          })
      return { id: space.id, invite, memberIds, theo: as(memberIds[0]!), iris: as(memberIds[1]!) }
    },
    oldSpace: async () => {
      const id = randomUUID()
      const { invite, secretHash } = inviteFor(id, randomBytes(32).toString('base64url'))
      const memberIds = [randomUUID(), randomUUID()]
      await db.query('insert into spaces (id, name, handle, secret_hash, created_at) values ($1, $2, $3, $4, $5)', [id, 'Old Ducks', 'old', secretHash, clock.now])
      for (const [position, memberId] of memberIds.entries()) {
        await db.query('insert into members (id, space_id, name, handle, position, created_at) values ($1, $2, $3, $3, $4, $5)', [
          memberId,
          id,
          position === 0 ? 'Theo' : 'Iris',
          position,
          clock.now,
        ])
      }
      const as =
        (memberId: string): MemberCall =>
        (method, path, options = {}) =>
          call(method, path, { ...options, headers: { authorization: `Bearer ${invite}`, 'x-member': memberId, ...options.headers } })
      return { id, invite, memberIds, theo: as(memberIds[0]!), iris: as(memberIds[1]!) }
    },
  }
}
