import { readFileSync } from 'node:fs'
import { beforeAll, describe, expect, it } from 'vitest'
import { inviteFor } from '../src/auth.js'
import { DELETE_SQL, LOCK_SQL, PUBLIC_MEDIA_LOCK, PUBLIC_RECORDS_LOCK, deltaSql, publicGrowthLockSql, putSql } from '../src/records/rules.js'
import { STATS_SQL } from '../src/records/stats.js'
import { DEVICE_ENROLL_SQL, deviceEvictSql } from '../src/routes/devices.js'
import { MEDIA_CHECK_SQL, MEDIA_DELETE_SQL, MEDIA_READ_SQL, MEDIA_SWEEP_SQL, mediaInsertSql } from '../src/routes/media.js'
import { type Harness, createHarness } from './support/harness.js'

/**
 * docs/RECORDS.md is what the Swift client is built from, by people who never see this code. So
 * the page's own SQL and its worked examples are held against the server here: if either side
 * is edited alone, this file fails.
 */
const contract = readFileSync(new URL('../../docs/RECORDS.md', import.meta.url), 'utf8')

/** The first fenced block of the given language after `marker`. */
function blockAfter(marker: string, language: string, from = 0): string {
  const at = contract.indexOf(marker, from)
  if (at < 0) throw new Error(`the contract has no "${marker}"`)
  const open = contract.indexOf('```' + language + '\n', at)
  const close = contract.indexOf('\n```', open)
  return contract.slice(open + language.length + 4, close)
}

const spaceless = (sql: string) => sql.replace(/\s+/g, ' ').trim()

describe('the SQL in the contract is the SQL the server runs', () => {
  it.each([
    ['lock', LOCK_SQL],
    ['put', putSql()],
    ['delete', DELETE_SQL],
    ['delta', deltaSql()],
    ['media-sweep', MEDIA_SWEEP_SQL],
    ['media-insert', mediaInsertSql()],
    ['media-check', MEDIA_CHECK_SQL],
    ['media-read', MEDIA_READ_SQL],
    ['media-delete', MEDIA_DELETE_SQL],
    ['device-enroll', DEVICE_ENROLL_SQL],
    ['device-evict', deviceEvictSql()],
    ['stats', STATS_SQL],
  ])('statement %s', (name, sql) => {
    expect(spaceless(sql)).toBe(spaceless(blockAfter(`Statement **${name}**`, 'sql')))
  })

  it('statement public-turn', () => {
    const block = blockAfter('Statements **public-turn**', 'sql').replace(/<key>/g, 'KEY')
    expect(spaceless(block)).toBe(spaceless(publicGrowthLockSql('KEY' as unknown as number).join('\n')))
    expect([PUBLIC_RECORDS_LOCK, PUBLIC_MEDIA_LOCK]).toEqual([506_001, 506_002])
  })

  it('schema.sql holds the schema block of section 5, as it is', () => {
    // Not at its end any more: the file only grows there, and later changes came after the block.
    const schema = readFileSync(new URL('../src/db/schema.sql', import.meta.url), 'utf8')
    const block = blockAfter('## 5. Schema', 'sql') + '\n'
    expect(block.length).toBeGreaterThan(1500)
    expect(schema.includes('\n' + block)).toBe(true)
  })
})

describe('the worked examples of section 2.5', () => {
  // The two people of the examples, in a space whose counter stands at 1040 when they begin.
  const SPACE = '5d0c3c1e-8a52-4f0b-9a57-6c2f3f1b7e10'
  const PEOPLE: Record<string, string> = {
    Theo: '0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01',
    Iris: 'e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02',
  }
  const { invite, secretHash } = inviteFor(SPACE, 'a-secret-for-the-worked-examples-0123456789')

  const examples = [...contract.matchAll(/\*\*Example (\d+)\. [^*]+\*\* (Theo|Iris) sends:/g)].map((found) => ({
    number: Number(found[1]),
    who: found[2]!,
    request: JSON.parse(blockAfter('sends:', 'json', found.index)) as unknown,
    reply: JSON.parse(blockAfter('Reply `200`:', 'json', found.index)) as { now: number },
  }))

  let h: Harness
  beforeAll(async () => {
    h = await createHarness()
    await h.db.query(
      `insert into spaces (id, name, handle, secret_hash, created_at, seq) values ($1, 'Theo & Iris', 'ducks', $2, 0, 1040)`,
      [SPACE, secretHash],
    )
    for (const [position, [name, id]] of Object.entries(PEOPLE).entries()) {
      await h.db.query(`insert into members (id, space_id, name, handle, position, created_at) values ($1, $2, $3, $3, $4, 0)`, [id, SPACE, name, position])
    }
  })

  it('are all seventeen', () => {
    expect(examples.map((example) => example.number)).toEqual(Array.from({ length: 17 }, (_, index) => index + 1))
  })

  // In order: each example starts from the state the one before it left.
  it.each(examples)('example $number, sent by $who, gets the reply the page prints', async ({ who, request, reply }) => {
    h.clock.now = reply.now
    const response = await h.call('POST', '/v1/records/sync', {
      headers: { authorization: `Bearer ${invite}`, 'x-member': PEOPLE[who]! },
      body: request,
    })
    expect(response.status).toBe(200)
    expect(await response.json()).toEqual(reply)
  })
})
