import { execFile } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import { LOCK_TIMEOUT_SQL, ONE_TIME_STEPS, objectOf, statementsOf } from '../src/db/migrate.js'
import type { Statement } from '../src/db/db.js'
import { ADMIN_TOKEN, createHarness } from './support/harness.js'

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8')

/** schema.sql as it is now, and as it was on the day before records were added. */
const current = read('../src/db/schema.sql')
const frozen = read('./fixtures/schema-2026-12-20.sql')

const withoutComments = (sql: string) =>
  sql
    .split('\n')
    .filter((line) => !line.trimStart().startsWith('--'))
    .join('\n')
const statements = (sql: string) => statementsOf(withoutComments(sql)).map((statement) => statement.replace(/\s+/g, ' '))

describe('schema.sql keeps its rules', () => {
  // The file is run again on every deploy, against a database that already holds data. So a
  // statement may only add what is not there yet.
  const ALLOWED = [
    /^create table if not exists [a-z_]+ \(/,
    /^create (unique )?index if not exists [a-z_]+ on [a-z_]+ /,
    /^create sequence if not exists [a-z_]+$/,
    /^alter table [a-z_]+ add column if not exists [a-z_]+ /,
  ]

  it('holds only "create … if not exists" and "alter table … add column if not exists"', () => {
    const all = statements(current)
    expect(all.length).toBeGreaterThan(20)
    for (const statement of all) {
      expect(ALLOWED.some((allowed) => allowed.test(statement)), statement).toBe(true)
    }
  })

  it('has no procedural blocks and nothing that removes or rewrites', () => {
    const code = withoutComments(current).toLowerCase()
    for (const forbidden of ['$$', 'do $', 'begin', 'language', 'function', 'procedure', 'trigger', 'drop ', 'truncate', 'delete from', 'update ', 'rename', 'alter column', 'drop column']) {
      expect(code.includes(forbidden), `schema.sql contains "${forbidden}"`).toBe(false)
    }
  })

  it('ends every statement with a semicolon at the end of a line, and no other line with one', () => {
    // The migration splits there and nowhere else, comments included.
    const lines = current.split('\n')
    const ends = lines.filter((line) => /;\s*$/.test(line))
    expect(ends.length).toBe(statements(current).length)
    for (const line of ends) expect(line.trimStart().startsWith('--'), line).toBe(false)
    // A semicolon anywhere else in a statement would be a second statement the splitter misses.
    for (const statement of statements(current)) expect(statement.includes(';'), statement).toBe(false)
    expect(current.trimEnd().endsWith(';')).toBe(true)
  })

  it('only ever grows at the end: the statements of 2026-12-20 are still its first ones, unchanged', () => {
    const before = statements(frozen)
    expect(before.length).toBeGreaterThan(10)
    expect(statements(current).slice(0, before.length)).toEqual(before)
    expect(statements(current).length).toBeGreaterThan(before.length)
  })
})

describe('a migration that finds its schema in place', () => {
  it('names what each statement of schema.sql makes, so each can be left out once it is there', () => {
    const made = statementsOf(current).map(objectOf)
    expect(made.filter((name) => name === null)).toEqual([])
    expect(new Set(made).size).toBe(made.length)
    expect(objectOf('-- a comment\nalter table spaces add column if not exists kind text')).toBe('column spaces.kind')
  })

  // `alter table` waits for the whole table even when its column is there, and live requests
  // queue behind it; with nothing to add, a deploy now takes no lock, and with something to add
  // the wait is cut short.
  it('runs nothing when everything is there, and otherwise only what is missing, under a short lock timeout', async () => {
    const sent: Statement[][] = []
    const h = await createHarness({
      schema: frozen,
      wrapDb: (db) => ({ query: db.query, transaction: (statements) => (sent.push([...statements]), db.transaction(statements)) }),
    })
    sent.length = 0
    await h.admin('/admin/migrate')
    expect(sent).toHaveLength(1)
    expect(sent[0]![0]).toEqual({ sql: LOCK_TIMEOUT_SQL })
    expect(sent[0]!.slice(1, -1).map((statement) => statement.sql)).toEqual(statementsOf(current).slice(statementsOf(frozen).length))

    expect(sent[0]!.at(-1)!.sql).toBe(ONE_TIME_STEPS[0]!.sql)
    sent.length = 0
    expect(await (await h.admin('/admin/migrate')).json()).toEqual({ statements: statementsOf(current).length, ran: 0, steps: [] })
    expect(sent).toEqual([])
  })
})

describe('migrating a database that already holds data', () => {
  it('keeps what was there, and the old and the new routes work, after the current file ran twice', async () => {
    // A database as production had it before this change, with one couple's data in it.
    const h = await createHarness({ schema: frozen })
    const space = await h.oldSpace()
    const [theo, iris] = space.memberIds as [string, string]
    const comment = randomUUID()
    expect((await space.theo('PUT', '/v1/likes/photo-a')).status).toBe(200)
    expect((await space.iris('PUT', `/v1/comments/${comment}`, { body: { photo: 'photo-a', text: 'so fluffy' } })).status).toBe(201)
    expect((await space.iris('PUT', '/v1/captions/photo-a', { body: { text: 'Sunday' } })).status).toBe(200)
    // The new tables are not there yet.
    await expect(h.db.query('select 1 from records')).rejects.toThrow()

    const first = await h.admin('/admin/migrate')
    const second = await h.admin('/admin/migrate')
    expect(first.status).toBe(200)
    expect(second.status).toBe(200)
    const count = statementsOf(current).length
    // Only what the frozen schema did not have runs; the second time, nothing at all.
    expect(await first.json()).toEqual({ statements: count, ran: count - statementsOf(frozen).length, steps: ['spaces-before-kinds-are-trusted'] })
    expect(await second.json()).toEqual({ statements: count, ran: 0, steps: [] })

    // The couple who were there are trusted. A space older code makes from now on is public, and
    // migrating again does not make it trusted: the step ran once.
    expect(await h.db.query('select kind, origin from spaces where id = $1', [space.id])).toEqual([{ kind: 'trusted', origin: 'before_kinds' }])
    const later = await h.oldSpace()
    expect(await h.db.query('select kind, origin from spaces where id = $1', [later.id])).toEqual([{ kind: 'public', origin: 'older_code' }])
    expect((await h.admin('/admin/migrate')).status).toBe(200)
    expect(await h.db.query('select kind from spaces where id = $1', [later.id])).toEqual([{ kind: 'public' }])

    // Old data, through the old routes.
    const social = (await (await space.theo('GET', '/v1/social?since=0')).json()) as {
      likes: { photo: string; member: string; on: boolean }[]
      comments: { id: string; text: string; member: string }[]
      captions: { photo: string; text: string }[]
    }
    expect(social.likes).toMatchObject([{ photo: 'photo-a', member: theo, on: true }])
    expect(social.comments).toMatchObject([{ id: comment, text: 'so fluffy', member: iris }])
    expect(social.captions).toMatchObject([{ photo: 'photo-a', text: 'Sunday' }])
    expect((await space.iris('PUT', '/v1/likes/photo-b')).status).toBe(200)
    const seen = (await (await h.call('GET', '/v1/space', { headers: { authorization: `Bearer ${space.invite}` } })).json()) as {
      members: { id: string }[]
    }
    expect(seen.members.map((member) => member.id)).toEqual([theo, iris])

    // The space that existed before has a counter now, starting at 0, and takes records.
    expect(await h.db.query('select seq from spaces where id = $1', [space.id])).toMatchObject([{ seq: expect.anything() }])
    const sync = await space.theo('POST', '/v1/records/sync', {
      body: { since: 0, mutations: [{ id: 'm1', op: 'put', collection: 'lift.days', key: 'w0d1', own: true, value: { v: 1 } }] },
    })
    expect(sync.status).toBe(200)
    expect(await sync.json()).toMatchObject({ cursor: 1, results: [{ id: 'm1', status: 'applied', record: { seq: 1, by: theo } }] })

    // Devices and media as well.
    const enrolled = await h.call('POST', '/v1/devices', {
      headers: { authorization: `Bearer ${space.invite}` },
      body: { member: iris, name: "Iris's iPhone", platform: 'ios' },
    })
    expect(enrolled.status).toBe(201)
    const { token } = (await enrolled.json()) as { token: string }
    const device = { authorization: `Bearer ${token}` }
    expect((await h.call('GET', '/v1/social?since=0', { headers: device })).status).toBe(200)
    const media = randomUUID()
    const upload = await h.request(`/v1/media/${media}?collection=daily.posts&key=2026-12-20`, {
      method: 'PUT',
      headers: { ...device, 'content-type': 'image/jpeg' },
      body: new Uint8Array(32).fill(9),
    })
    expect(upload.status).toBe(201)
    expect((await space.theo('GET', `/v1/media/${media}`)).status).toBe(200)

    const stats = await h.call('GET', '/admin/stats', { headers: { authorization: `Bearer ${ADMIN_TOKEN}` } })
    expect(await stats.json()).toMatchObject({ total: { spaces: 2, records: 1, liveRecords: 1, media: 1, mediaBytes: 32, devices: 1 } })
  })
})

describe('the build command', () => {
  const backend = fileURLToPath(new URL('..', import.meta.url))
  const { buildCommand, outputDirectory, functions } = JSON.parse(read('../vercel.json')) as {
    buildCommand: string
    outputDirectory: string
    functions: Record<string, { includeFiles: string }>
  }

  /** Runs vercel.json's build command the way Vercel does: through a shell, in backend/. */
  function build(env: Record<string, string>): Promise<{ code: number; output: string }> {
    const { VERCEL_ENV: _, DATABASE_URL: __, ...inherited } = process.env
    return new Promise((resolve) => {
      execFile('sh', ['-c', buildCommand], { cwd: backend, env: { ...inherited, ...env } }, (error, stdout, stderr) => {
        resolve({ code: error === null ? 0 : typeof error.code === 'number' ? error.code : 1, output: stdout + stderr })
      })
    })
  }

  // A database nothing listens on: a build that tried to reach it would fail.
  const UNREACHABLE = 'postgresql://user:not-a-real-password@127.0.0.1:1/pond'

  it.each([
    ['a preview build', { VERCEL_ENV: 'preview', DATABASE_URL: UNREACHABLE }],
    ['a development build', { VERCEL_ENV: 'development', DATABASE_URL: UNREACHABLE }],
    ['a build outside Vercel', { DATABASE_URL: UNREACHABLE }],
    ['a preview build without a database', { VERCEL_ENV: 'preview' }],
  ])('does nothing, successfully, in %s', async (_, env) => {
    const { code, output } = await build(env)
    expect(code).toBe(0)
    expect(output).toContain('not a production build')
    expect(output).not.toContain('migrate:')
  })

  it('fails a production build that has no DATABASE_URL', async () => {
    const { code, output } = await build({ VERCEL_ENV: 'production' })
    expect(code).not.toBe(0)
    expect(output).toContain('DATABASE_URL is not set')
  })

  it('runs the migration in a production build, fails the build when it fails, and keeps the password out of the log', async () => {
    const { code, output } = await build({ VERCEL_ENV: 'production', DATABASE_URL: UNREACHABLE })
    expect(code).not.toBe(0)
    expect(output).toContain('migrate: failed')
    expect(output).not.toContain('not-a-real-password')
  })

  it('still serves public/ and ships the schema with the function', () => {
    expect(outputDirectory).toBe('public')
    expect(read('../public/robots.txt')).not.toBe('')
    expect(functions['api/index.ts']?.includeFiles).toContain('src/db/schema.sql')
  })
})
