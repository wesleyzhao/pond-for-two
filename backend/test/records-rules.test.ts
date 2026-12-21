import { describe, expect, it } from 'vitest'
import { ApiError } from '../src/http.js'
import { checkMutation, minBuildOf, parseSyncRequest } from '../src/records/rules.js'

/** The checks of docs/RECORDS.md that need no database, one at a time and in their order. */

const NOW = 1_797_786_000_000
const put = { op: 'put', collection: 'lift.days', key: 'w0d1', value: { v: 1 } }
const check = (mutation: Record<string, unknown>) => checkMutation(mutation, NOW)

function refusalOf(body: unknown): string {
  try {
    parseSyncRequest(body)
  } catch (error) {
    if (error instanceof ApiError && error.status === 400 && error.code === 'invalid_request') return error.message
    throw error
  }
  throw new Error('the envelope was accepted')
}

describe('the envelope of a sync request', () => {
  it('takes the defaults for what is left out', () => {
    expect(parseSyncRequest({ since: 0 })).toEqual({ since: 0, limit: 500, mutations: [] })
    expect(parseSyncRequest({ since: 9007199254740991, limit: 1, mutations: [], later: true })).toEqual({
      since: 9007199254740991,
      limit: 1,
      mutations: [],
    })
  })

  it('keeps each mutation as it was sent, under its id', () => {
    const raw = { id: 'A.b_c:d-9', op: 'nonsense', extra: [1] }
    expect(parseSyncRequest({ since: 3, mutations: [raw] }).mutations).toEqual([{ id: 'A.b_c:d-9', raw }])
  })

  it.each([
    ['an array', [], 'body:'],
    ['null', null, 'body:'],
    ['a string', 'sync', 'body:'],
    ['no since', {}, 'body.since'],
    ['since null', { since: null }, 'body.since'],
    ['since as text', { since: '0' }, 'body.since'],
    ['a negative since', { since: -1 }, 'body.since'],
    ['a fractional since', { since: 1.5 }, 'body.since'],
    ['since past 2^53 - 1', { since: 9007199254740992 }, 'body.since'],
    ['limit 0', { since: 0, limit: 0 }, 'body.limit'],
    ['limit 501', { since: 0, limit: 501 }, 'body.limit'],
    ['limit null', { since: 0, limit: null }, 'body.limit'],
    ['limit as text', { since: 0, limit: '10' }, 'body.limit'],
    ['mutations null', { since: 0, mutations: null }, 'body.mutations'],
    ['mutations as an object', { since: 0, mutations: {} }, 'body.mutations'],
    ['51 mutations', { since: 0, mutations: Array.from({ length: 51 }, (_, i) => ({ id: `m${i}` })) }, 'body.mutations'],
    ['a mutation that is a number', { since: 0, mutations: [5] }, 'body.mutations.0'],
    ['a mutation that is a list', { since: 0, mutations: [[]] }, 'body.mutations.0'],
    ['a mutation without an id', { since: 0, mutations: [{ id: 'm1' }, { op: 'put' }] }, 'body.mutations.1.id'],
    ['an id of 65 characters', { since: 0, mutations: [{ id: 'i'.repeat(65) }] }, 'body.mutations.0.id'],
    ['an id with a space', { since: 0, mutations: [{ id: 'has space' }] }, 'body.mutations.0.id'],
    ['an id with a slash', { since: 0, mutations: [{ id: 'a/b' }] }, 'body.mutations.0.id'],
    ['an id that is a number', { since: 0, mutations: [{ id: 7 }] }, 'body.mutations.0.id'],
    ['one id twice', { since: 0, mutations: [{ id: 'm1' }, { id: 'm2' }, { id: 'm1' }] }, 'used twice'],
  ])('refuses %s', (_, body, names) => {
    expect(refusalOf(body)).toContain(names)
  })

  it('reports the first thing that is wrong, in the order the contract lists them', () => {
    const everything = { since: 'x', limit: 0, mutations: 'none' }
    expect(refusalOf(everything)).toContain('body.since')
    expect(refusalOf({ ...everything, since: 0 })).toContain('body.limit')
    expect(refusalOf({ ...everything, since: 0, limit: 1 })).toContain('body.mutations')
    // Too many entries is found before a bad entry, and a bad entry before a repeated id.
    const tooMany = Array.from({ length: 51 }, () => 5)
    expect(refusalOf({ since: 0, mutations: tooMany })).toContain('at most 50')
    expect(refusalOf({ since: 0, mutations: [{ id: 'm1' }, { id: 'm1' }, 5] })).toContain('body.mutations.2')
  })
})

describe('a mutation on its own', () => {
  it('accepts a put and works out what it addresses', () => {
    expect(check(put)).toEqual({
      ok: true,
      op: 'put',
      collection: 'lift.days',
      key: 'w0d1',
      own: false,
      t: NOW,
      gate: null,
      once: false,
      value: '{"v":1}',
      notify: null,
    })
  })

  it('makes a gated put once, whatever it said', () => {
    expect(check({ ...put, own: true, gate: '2026-12-20' })).toMatchObject({ gate: '2026-12-20', once: true, own: true })
    expect(check({ ...put, own: true, gate: '2026-12-20', once: false })).toMatchObject({ once: true })
    expect(check({ ...put, once: true })).toMatchObject({ gate: null, once: true })
  })

  it('keeps only title, body and link of notify', () => {
    const notify = { link: 'pond://x', title: 'Iris', body: 'answered', sound: 'quack' }
    expect(check({ ...put, notify })).toMatchObject({ notify: '{"title":"Iris","body":"answered","link":"pond://x"}' })
  })

  it('ignores what a delete has no use for, and what it does not know', () => {
    const extras = { gate: 'not a gate', once: 'yes', value: 5, notify: 7, future: true }
    expect(check({ op: 'delete', collection: 'lift.days', key: 'w0d1', own: true, age: 10, ...extras })).toEqual({
      ok: true,
      op: 'delete',
      collection: 'lift.days',
      key: 'w0d1',
      own: true,
      t: NOW - 10,
    })
  })

  it.each([
    [0, NOW],
    [5400, NOW - 5400],
    [0.4, NOW],
    // Half a millisecond rounds up, as Math.round does.
    [0.5, NOW - 1],
    [1.5, NOW - 2],
    [NOW, 0],
    // Older than the clock itself: 0, never a negative time.
    [NOW + 1, 0],
    [1e300, 0],
  ])('an age of %d ms gives the time %d', (age, t) => {
    expect(check({ ...put, age })).toMatchObject({ t })
  })

  it.each([
    ['an op that is neither', { ...put, op: 'patch' }, 'op:'],
    ['no op', { collection: 'lift.days', key: 'k', value: {} }, 'op:'],
    ['a collection without a dot', { ...put, collection: 'lift' }, 'collection:'],
    ['a collection in capitals', { ...put, collection: 'lift.Days' }, 'collection:'],
    ['a one-letter mini app', { ...put, collection: 'l.days' }, 'collection:'],
    ['a mini app of 25 characters', { ...put, collection: `${'a'.repeat(25)}.days` }, 'collection:'],
    ['a name of 41 characters', { ...put, collection: `lift.${'a'.repeat(41)}` }, 'collection:'],
    ['a collection with a trailing line break', { ...put, collection: 'lift.days\n' }, 'collection:'],
    ['a collection that is a number', { ...put, collection: 7 }, 'collection:'],
    ['an empty key', { ...put, key: '' }, 'key:'],
    ['a key with a space', { ...put, key: 'no good' }, 'key:'],
    ['a key of 121 characters', { ...put, key: 'k'.repeat(121) }, 'key:'],
    ['no key', { op: 'put', collection: 'lift.days', value: {} }, 'key:'],
    ['own as text', { ...put, own: 'true' }, 'own:'],
    ['own null', { ...put, own: null }, 'own:'],
    ['a negative age', { ...put, age: -1 }, 'age:'],
    ['age as text', { ...put, age: '5' }, 'age:'],
    ['age null', { ...put, age: null }, 'age:'],
    ['an age too large to be a number', { ...put, age: JSON.parse('1e999') as number }, 'age:'],
    ['an empty gate', { ...put, own: true, gate: '' }, 'gate:'],
    ['a gate null', { ...put, own: true, gate: null }, 'gate:'],
    ['a gate on the record of the space', { ...put, gate: 'g' }, 'gate:'],
    ['a gate with own false', { ...put, own: false, gate: 'g' }, 'gate:'],
    ['once as a number', { ...put, once: 1 }, 'once:'],
    ['no value', { op: 'put', collection: 'lift.days', key: 'k' }, 'value:'],
    ['a value that is a list', { ...put, value: [] }, 'value:'],
    ['a value that is null', { ...put, value: null }, 'value:'],
    ['a value that is text', { ...put, value: '{}' }, 'value:'],
    ['U+0000 in a string', { ...put, value: { text: 'a\u0000b' } }, 'value:'],
    ['half a surrogate pair in a string', { ...put, value: { text: ['\ud83e'] } }, 'value:'],
    ['U+0000 in a key', { ...put, value: { deep: { 'a\u0000': 1 } } }, 'value:'],
    ['half a surrogate pair in a key', { ...put, value: { '\udc00': 1 } }, 'value:'],
    ['notify that is text', { ...put, notify: 'hello' }, 'notify:'],
    ['notify null', { ...put, notify: null }, 'notify:'],
    ['notify without a link', { ...put, notify: { title: 't', body: 'b' } }, 'notify.link'],
    ['an empty notify title', { ...put, notify: { title: '', body: 'b', link: 'l' } }, 'notify.title'],
    ['a notify title of 101', { ...put, notify: { title: 't'.repeat(101), body: 'b', link: 'l' } }, 'notify.title'],
    ['a notify body of 301', { ...put, notify: { title: 't', body: 'b'.repeat(301), link: 'l' } }, 'notify.body'],
    ['a notify link of 501', { ...put, notify: { title: 't', body: 'b', link: 'l'.repeat(501) } }, 'notify.link'],
    ['a notify body that is a number', { ...put, notify: { title: 't', body: 7, link: 'l' } }, 'notify.body'],
    ['U+0000 in notify', { ...put, notify: { title: 't', body: 'b\u0000', link: 'l' } }, 'notify.body'],
  ])('rejects %s as invalid', (_, mutation, names) => {
    const result = check(mutation)
    expect(result).toMatchObject({ ok: false, code: 'invalid' })
    expect((result as { message: string }).message).toContain(names)
  })

  it('counts notify lengths in UTF-16 code units, untrimmed, at their limits', () => {
    // A character outside the basic plane (here U+1D11E, a clef) is two units: fifty of them are a
    // title of exactly 100.
    const clef = '\u{1D11E}'
    expect(check({ ...put, notify: { title: clef.repeat(50), body: ' ', link: 'l'.repeat(500) } })).toMatchObject({ ok: true })
    expect(check({ ...put, notify: { title: `${clef.repeat(50)}!`, body: 'b', link: 'l' } })).toMatchObject({ ok: false })
    expect(check({ ...put, notify: { title: 't', body: 'b'.repeat(300), link: 'l' } })).toMatchObject({ ok: true })
  })

  /** `levels` containers inside each other, objects and lists in turn, the outermost an object. */
  const nested = (levels: number): unknown => {
    let value: unknown = 1
    for (let level = 0; level < levels; level++) value = (levels - level) % 2 === 1 ? { a: value } : [value]
    return value
  }

  it('allows 32 levels of nesting and no more, counting the value itself as the first', () => {
    expect(check({ ...put, value: { a: { b: 1 } } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: nested(32) })).toMatchObject({ ok: true })
    expect(check({ ...put, value: nested(33) })).toMatchObject({ ok: false, code: 'invalid' })
    expect(check({ ...put, value: { a: nested(31) } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: { a: [nested(31)] } })).toMatchObject({ ok: false, code: 'invalid' })
    // An empty container is a level too, and what is not a container is not.
    expect(check({ ...put, value: { a: [] } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: JSON.parse(`${'{"a":'.repeat(31)}{}${'}'.repeat(31)}`) })).toMatchObject({ ok: true })
    expect(check({ ...put, value: JSON.parse(`${'{"a":'.repeat(32)}{}${'}'.repeat(32)}`) })).toMatchObject({ ok: false, code: 'invalid' })
    expect(check({ ...put, value: JSON.parse(`${'{"a":'.repeat(31)}"deep"${'}'.repeat(31)}`) })).toMatchObject({ ok: true })
  })

  it('measures a value as the UTF-8 bytes of its compact JSON, and allows exactly 65,536', () => {
    // {"t":"…"} is 8 bytes around the text.
    expect(check({ ...put, value: { t: 'a'.repeat(65_528) } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: { t: 'a'.repeat(65_529) } })).toMatchObject({ ok: false, code: 'too_large' })
    // "é" is one character and two bytes; a slash is written as it is; a quote is escaped.
    expect(check({ ...put, value: { t: 'é'.repeat(32_764) } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: { t: `${'é'.repeat(32_764)}a` } })).toMatchObject({ ok: false, code: 'too_large' })
    expect(check({ ...put, value: { t: '/'.repeat(65_528) } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: { t: '"'.repeat(32_764) } })).toMatchObject({ ok: true })
    expect(check({ ...put, value: { t: '"'.repeat(32_765) } })).toMatchObject({ ok: false, code: 'too_large' })
  })

  it('reports the first check that fails: size is the last one', () => {
    const big = { t: 'a'.repeat(70_000) }
    expect(check({ ...put, value: big, notify: 'bad' })).toMatchObject({ code: 'invalid' })
    expect(check({ ...put, value: big, once: 'bad' })).toMatchObject({ code: 'invalid' })
    expect(check({ ...put, op: 'nope', collection: 'BAD', key: '' })).toMatchObject({ message: expect.stringContaining('op:') })
    expect(check({ ...put, collection: 'BAD', key: '' })).toMatchObject({ message: expect.stringContaining('collection:') })
    expect(check({ ...put, key: '', own: 5 })).toMatchObject({ message: expect.stringContaining('key:') })
    expect(check({ ...put, own: 5, age: -1 })).toMatchObject({ message: expect.stringContaining('own:') })
    expect(check({ ...put, age: -1, gate: '' })).toMatchObject({ message: expect.stringContaining('age:') })
    expect(check({ ...put, gate: 'g', once: 5 })).toMatchObject({ message: expect.stringContaining('gate:') })
    expect(check({ ...put, once: 5, value: [] })).toMatchObject({ message: expect.stringContaining('once:') })
    expect(check({ ...put, value: [], notify: 5 })).toMatchObject({ message: expect.stringContaining('value:') })
  })
})

describe('MIN_BUILD', () => {
  it.each([
    [undefined, 0],
    ['', 0],
    ['0', 0],
    ['202612200512', 202612200512],
    ['7', 7],
    ['-3', 0],
    ['1.5', 0],
    ['1e3', 0],
    ['soon', 0],
    [' 7', 0],
    ['99999999999999999', 0],
  ])('reads %j as %d', (variable, build) => {
    expect(minBuildOf(variable)).toBe(build)
  })
})
