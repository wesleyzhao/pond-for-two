/**
 * Runs the scenarios of docs/conformance/records.json against the app, to the format that
 * docs/conformance/README.md defines. This is the "Backend" runner of that page: it has `fresh`,
 * `clock` and `http`, and one of `header-auth` and `device-only` depending on the harness.
 *
 * A field the format does not define stops the run with an error instead of being skipped: a
 * scenario this runner only half understands must not count as passed.
 */
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import type { Harness } from './harness.js'

type Json = null | boolean | number | string | Json[] | { [key: string]: Json }
type JsonObject = { [key: string]: Json }

export interface Scenario {
  name: string
  proves: string
  needs?: string[]
  steps: JsonObject[]
}

export type Capability = 'fresh' | 'clock' | 'http' | 'header-auth' | 'device-only'

const FILE = new URL('../../../docs/conformance/records.json', import.meta.url)

const isObject = (value: unknown): value is JsonObject => typeof value === 'object' && value !== null && !Array.isArray(value)

/** Stops on a field the format does not have. */
function onlyKeys(what: string, value: JsonObject, allowed: readonly string[]): void {
  const unknown = Object.keys(value).filter((key) => !allowed.includes(key))
  if (unknown.length > 0) throw new Error(`${what}: unknown field ${unknown.join(', ')}`)
}

export function loadScenarios(): Scenario[] {
  const file = JSON.parse(readFileSync(FILE, 'utf8')) as JsonObject
  onlyKeys('records.json', file, ['format', 'contract', 'scenarios'])
  if (file.format !== 1) throw new Error(`records.json: format ${String(file.format)} is not one this runner knows`)
  const scenarios = file.scenarios as unknown as Scenario[]
  const names = new Set<string>()
  for (const scenario of scenarios) {
    onlyKeys(`scenario ${scenario.name}`, scenario as unknown as JsonObject, ['name', 'proves', 'needs', 'steps'])
    if (names.has(scenario.name)) throw new Error(`scenario ${scenario.name} is there twice`)
    names.add(scenario.name)
  }
  return scenarios
}

const STEP_FIELDS: Record<string, { step: string[]; expect: string[] }> = {
  sync: { step: ['since', 'limit', 'mutations', 'generate', 'body', 'drain', 'times'], expect: ['status', 'error', 'reply', 'counts'] },
  'media.put': { step: ['id', 'collection', 'key', 'gate', 'type', 'body', 'times'], expect: ['status', 'error', 'reply'] },
  'media.get': { step: ['id', 'times'], expect: ['status', 'error', 'type', 'body', 'headers'] },
  'media.delete': { step: ['id', 'times'], expect: ['status', 'error'] },
  wait: { step: ['ms'], expect: [] },
  'device.enroll': { step: ['member', 'name', 'platform', 'build', 'save'], expect: ['status', 'error', 'reply'] },
  'device.list': { step: [], expect: ['status', 'error', 'reply', 'without'] },
  'device.update': { step: ['body'], expect: ['status', 'error', 'reply'] },
  'device.remove': { step: ['device', 'id'], expect: ['status', 'error'] },
}

const SECRET = /^[A-Za-z0-9_-]{43}$/
const bytesOf = (text: string) => Buffer.from(text, 'utf8')

/** JSON equality as the contract defines it for values: keys in any order, arrays in order. */
function jsonEqual(a: unknown, b: unknown): boolean {
  if (Array.isArray(a) || Array.isArray(b)) {
    return Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((item, index) => jsonEqual(item, b[index]))
  }
  if (isObject(a) || isObject(b)) {
    if (!isObject(a) || !isObject(b)) return false
    const keys = Object.keys(a)
    return keys.length === Object.keys(b).length && keys.every((key) => key in b && jsonEqual(a[key], b[key]))
  }
  return a === b
}

interface Reply {
  status: number
  headers: Headers
  /** The JSON body, when there is one. */
  json: unknown
  bytes: Uint8Array
}

interface Device {
  id: string
  token: string
}

/** One scenario in one new space. */
class Run {
  private readonly vars = new Map<string, unknown>()
  private readonly devices = new Map<string, Device>()
  private readonly namespace = `t${Array.from({ length: 8 }, () => '0123456789abcdefghijklmnopqrstuvwxyz'[Math.floor(Math.random() * 36)]).join('')}`
  private readonly uuids = Array.from({ length: 9 }, () => randomUUID())
  private space!: { id: string; invite: string; a: string; b: string }
  private standard!: { a: Device; b: Device }

  constructor(
    private readonly h: Harness,
    private readonly scenario: Scenario,
  ) {}

  async run(): Promise<void> {
    await this.before()
    for (const [index, step] of this.scenario.steps.entries()) {
      try {
        const times = typeof step.times === 'number' ? step.times : 1
        for (let time = 0; time < times; time++) await this.step(step)
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error)
        throw new Error(`${this.scenario.name}, step ${index + 1} (${String(step.do)}): ${message}`)
      }
    }
  }

  /** A new space, a device token per member, and the setup write that puts the counter above 0. */
  private async before(): Promise<void> {
    const space = await this.h.createSpace()
    this.space = { id: space.id, invite: space.invite, a: space.memberIds[0]!, b: space.memberIds[1]! }
    const enroll = async (member: 'a' | 'b'): Promise<Device> => {
      const reply = await this.send('POST', '/v1/devices', this.headersOf({ invite: null }), {
        member: this.space[member],
        name: `conformance ${member}`,
        platform: 'test',
      })
      if (reply.status !== 201) throw new Error(`could not enroll the standard device: ${reply.status}`)
      const body = reply.json as { device: { id: string }; token: string }
      return { id: body.device.id, token: body.token }
    }
    this.standard = { a: await enroll('a'), b: await enroll('b') }

    let since = 0
    let reply = await this.sync('a', {
      since,
      mutations: [{ id: 'setup', op: 'put', collection: 'conformance.setup', key: this.namespace, value: { v: 1 } }],
    })
    for (;;) {
      if (reply.status !== 200) throw new Error(`the setup write was answered ${reply.status}`)
      const page = reply.json as { cursor: number; more: boolean }
      since = page.cursor
      if (!page.more) break
      reply = await this.sync('a', { since })
    }
    this.vars.set('start', since)
  }

  private async send(method: string, path: string, headers: Record<string, string>, body?: unknown): Promise<Reply> {
    // Bytes go as they are (copied, so the type is a plain buffer's); anything else goes as JSON.
    const payload = body === undefined ? undefined : body instanceof Uint8Array ? new Uint8Array(body) : JSON.stringify(body)
    const response = await this.h.request(path, {
      method,
      headers: { ...(typeof payload === 'string' && { 'content-type': 'application/json' }), ...headers },
      ...(payload !== undefined && { body: payload }),
    })
    const bytes = new Uint8Array(await response.arrayBuffer())
    let json: unknown
    if ((response.headers.get('content-type') ?? '').startsWith('application/json')) {
      json = JSON.parse(Buffer.from(bytes).toString('utf8'))
    }
    return { status: response.status, headers: response.headers, json, bytes }
  }

  private sync(as: Json, body: unknown): Promise<Reply> {
    return this.send('POST', '/v1/records/sync', this.headersOf(as), body)
  }

  // Templates, variables and credentials

  private text(text: string, copy?: number): string {
    return text
      .replaceAll('{ns}', this.namespace)
      .replace(/\{uuid([1-9])\}/g, (_, n: string) => this.uuids[Number(n) - 1]!)
      .replace(/\{repeat:([A-Za-z0-9]):(\d+)\}/g, (_, character: string, count: string) => character.repeat(Number(count)))
      .replace(/\{i\}/g, (whole) => (copy === undefined ? whole : String(copy)))
  }

  /** Replaces the templates in every string value, never in a key. */
  private filled<T extends Json>(value: T, copy?: number): T {
    if (typeof value === 'string') return this.text(value, copy) as T
    if (Array.isArray(value)) return value.map((item) => this.filled(item, copy)) as T
    if (isObject(value)) return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, this.filled(item, copy)])) as T
    return value
  }

  private saved(name: string): unknown {
    if (!this.vars.has(name)) throw new Error(`nothing was saved as ${name}`)
    return this.vars.get(name)
  }

  private savedNumber(name: string): number {
    const value = this.saved(name)
    if (typeof value !== 'number') throw new Error(`${name} is not a number`)
    return value
  }

  private device(name: string): Device {
    const device = this.devices.get(name)
    if (device === undefined) throw new Error(`no device was enrolled as ${name}`)
    return device
  }

  /** `$var:NAME` and `$plus:NAME:N` where the format allows them in a request. */
  private cursor(since: Json): Json {
    if (typeof since !== 'string') return since
    const plus = /^\$plus:([^:]+):(-?\d+)$/.exec(since)
    if (plus) return this.savedNumber(plus[1]!) + Number(plus[2])
    const saved = /^\$var:(.+)$/.exec(since)
    return saved ? (this.saved(saved[1]!) as Json) : since
  }

  private member(name: string): string {
    return name === 'a' || name === 'b' ? this.space[name] : name
  }

  private headersOf(as: Json | undefined): Record<string, string> {
    if (as === 'a' || as === 'b') return { authorization: `Bearer ${this.standard[as].token}` }
    if (as === 'nobody') return {}
    if (!isObject(as)) throw new Error(`unknown "as": ${JSON.stringify(as)}`)
    const kind = Object.keys(as).sort().join('+')
    const wrongSecret = 'x'.repeat(43)
    switch (kind) {
      case 'invite':
        return {
          authorization: `Bearer ${this.space.invite}`,
          ...(as.invite !== null && { 'x-member': this.member(String(as.invite)) }),
        }
      case 'device':
        return { authorization: `Bearer ${this.device(String(as.device)).token}` }
      case 'device+member':
        return { authorization: `Bearer ${this.device(String(as.device)).token}`, 'x-member': this.member(String(as.member)) }
      case 'wrong':
        if (as.wrong !== 'invite') break
        return { authorization: `Bearer ${this.space.id}.${wrongSecret}`, 'x-member': this.space.a }
      case 'device+wrong':
        if (as.wrong !== 'device') break
        return { authorization: `Bearer ${this.space.id}.${this.device(String(as.device)).id}.${wrongSecret}` }
      case 'bearer':
        return { authorization: `Bearer ${String(as.bearer)}` }
    }
    throw new Error(`unknown "as": ${JSON.stringify(as)}`)
  }

  // Patterns

  /** Takes in every `$save:NAME` of a pattern before anything is compared. */
  private collectSaves(pattern: Json, actual: unknown, done: Set<string>): void {
    if (typeof pattern === 'string') {
      const save = /^\$save:(.+)$/.exec(pattern)
      if (save && actual !== undefined) {
        if (done.has(save[1]!)) throw new Error(`the step saves ${save[1]} twice`)
        done.add(save[1]!)
        this.vars.set(save[1]!, actual)
      }
    } else if (Array.isArray(pattern)) {
      if (Array.isArray(actual)) pattern.forEach((item, index) => this.collectSaves(item, actual[index], done))
    } else if (isObject(pattern) && isObject(actual)) {
      if (Array.isArray(pattern.records) && Array.isArray(actual.records)) {
        for (const item of pattern.records) this.collectSaves(item, this.recordFor(item, actual.records), done)
      }
      for (const [key, item] of Object.entries(pattern)) {
        if (key !== 'records') this.collectSaves(item, actual[key], done)
      }
    }
  }

  private resolved(pattern: Json): Json {
    if (pattern === '$a') return this.space.a
    if (pattern === '$b') return this.space.b
    return pattern
  }

  /** The record of a reply that a record pattern is about: same collection, owner and key. */
  private recordFor(pattern: Json, records: unknown[]): unknown {
    if (!isObject(pattern)) throw new Error('a record pattern must be an object')
    for (const field of ['collection', 'owner', 'key']) {
      if (typeof pattern[field] !== 'string') throw new Error(`a record pattern must say its ${field}`)
    }
    return records.find(
      (record) => isObject(record) && ['collection', 'owner', 'key'].every((field) => record[field] === this.resolved(pattern[field]!)),
    )
  }

  private operator(pattern: string, actual: unknown, path: string): string[] {
    const present = actual !== undefined
    const [name, ...args] = pattern.split(':')
    const fail = (expected: string) => [`${path}: expected ${expected}, got ${JSON.stringify(actual)}`]
    switch (name) {
      case '$any':
      case '$save':
        return present ? [] : fail('a value')
      case '$absent':
        return present ? fail('no such field') : []
      case '$int':
        return Number.isSafeInteger(actual) && (actual as number) >= 0 ? [] : fail('an integer')
      case '$a':
      case '$b':
        return actual === this.resolved(pattern) ? [] : fail(`member ${name.slice(1)}`)
      case '$var':
        return present && jsonEqual(actual, this.saved(args.join(':'))) ? [] : fail(`${JSON.stringify(this.saved(args.join(':')))} (${pattern})`)
      case '$plus': {
        const expected = this.savedNumber(args[0]!) + Number(args[1])
        return actual === expected ? [] : fail(`${expected} (${pattern})`)
      }
      case '$gt': {
        const than = /^-?\d+$/.test(args[0]!) ? Number(args[0]) : this.savedNumber(args[0]!)
        return Number.isSafeInteger(actual) && (actual as number) > than ? [] : fail(`an integer above ${than}`)
      }
      case '$device':
        return actual === this.device(args[0]!).id ? [] : fail(`the id of device ${args[0]}`)
    }
    throw new Error(`${path}: unknown operator ${pattern}`)
  }

  /** What does not match, as a list of sentences; empty when the pattern matches. */
  private mismatches(pattern: Json, actual: unknown, path: string, field?: string): string[] {
    if (typeof pattern === 'string' && pattern.startsWith('$')) return this.operator(pattern, actual, path)
    if (field === 'value' || field === 'notify') {
      return jsonEqual(pattern, actual) ? [] : [`${path}: expected exactly ${JSON.stringify(pattern)}, got ${JSON.stringify(actual)}`]
    }
    if (Array.isArray(pattern)) {
      if (!Array.isArray(actual)) return [`${path}: expected a list, got ${JSON.stringify(actual)}`]
      if (field === 'records') {
        if (actual.length !== pattern.length) {
          return [`${path}: expected ${pattern.length} records, got ${actual.length}: ${JSON.stringify(actual)}`]
        }
        return pattern.flatMap((item, index) => {
          const record = this.recordFor(item, actual)
          if (record === undefined) return [`${path}[${index}]: no record ${JSON.stringify([(item as JsonObject).collection, (item as JsonObject).owner, (item as JsonObject).key])}`]
          return this.mismatches(item, record, `${path}[${index}]`)
        })
      }
      if (actual.length !== pattern.length) return [`${path}: expected ${pattern.length} entries, got ${actual.length}`]
      return pattern.flatMap((item, index) => this.mismatches(item, actual[index], `${path}[${index}]`))
    }
    if (isObject(pattern)) {
      if (!isObject(actual)) return [`${path}: expected an object, got ${JSON.stringify(actual)}`]
      return Object.entries(pattern).flatMap(([key, item]) => this.mismatches(item, actual[key], `${path}.${key}`, key))
    }
    return pattern === actual ? [] : [`${path}: expected ${JSON.stringify(pattern)}, got ${JSON.stringify(actual)}`]
  }

  private match(pattern: Json | undefined, actual: unknown, what: string): void {
    if (pattern === undefined) return
    this.collectSaves(pattern, actual, new Set())
    const wrong = this.mismatches(pattern, actual, what)
    if (wrong.length > 0) throw new Error(wrong.join('\n'))
  }

  // What every reply is checked for

  private refusal(reply: Reply, expect: JsonObject): void {
    const status = typeof expect.status === 'number' ? expect.status : 200
    if (reply.status !== status) {
      throw new Error(`expected status ${status}, got ${reply.status}: ${JSON.stringify(reply.json)}`)
    }
    if (status >= 400 !== (expect.error !== undefined)) throw new Error('"error" is given exactly when the status is 400 or more')
    if (reply.status < 400) return
    const envelope = reply.json as { error?: { code?: unknown; message?: unknown } } | undefined
    if (typeof envelope?.error?.code !== 'string' || typeof envelope.error.message !== 'string') {
      throw new Error(`a refusal without the error envelope: ${JSON.stringify(reply.json)}`)
    }
    if (envelope.error.code !== expect.error) throw new Error(`expected error ${String(expect.error)}, got ${envelope.error.code}`)
  }

  /** The checks of "What a runner checks on every reply", on one page before it is reduced. */
  private checkPage(page: unknown, since: unknown, sentIds: string[]): asserts page is JsonObject & { records: JsonObject[]; cursor: number; more: boolean } {
    if (!isObject(page)) throw new Error('the reply is not an object')
    const integer = (value: unknown) => Number.isSafeInteger(value) && (value as number) >= 0
    for (const field of ['cursor', 'minBuild', 'now']) {
      if (!integer(page[field])) throw new Error(`reply.${field} is not an integer`)
    }
    for (const field of ['more', 'reset']) {
      if (typeof page[field] !== 'boolean') throw new Error(`reply.${field} is not a boolean`)
    }
    const { results, records } = page
    if (!Array.isArray(results) || !Array.isArray(records)) throw new Error('reply.results and reply.records must be lists')
    const ids = results.map((result) => (isObject(result) ? result.id : undefined))
    if (!jsonEqual(ids, sentIds)) throw new Error(`results answer ${JSON.stringify(ids)}, the request sent ${JSON.stringify(sentIds)}`)

    const cursor = page.cursor as number
    if (page.reset === true) {
      if (cursor !== 0 || page.more !== false || records.length > 0) throw new Error('a reset reply must have cursor 0, more false and no records')
    } else if (typeof since === 'number') {
      if (cursor < since) throw new Error(`cursor ${cursor} is behind since ${since}`)
    }
    let before: JsonObject | undefined
    for (const record of records) {
      if (!isObject(record)) throw new Error('a record is not an object')
      for (const [field, value] of Object.entries(record)) {
        if (value === null) throw new Error(`record field ${field} is null`)
      }
      const seq = record.seq as number
      if (typeof since === 'number' && !(since < seq && seq <= cursor)) {
        throw new Error(`a record has seq ${seq}, outside since ${since} to cursor ${cursor}`)
      }
      if (record.sealed === true && ('value' in record || record.deleted !== false)) throw new Error('a sealed record has a value or is deleted')
      if (record.deleted === true && ('value' in record || 'notify' in record)) throw new Error('a tombstone has a value or a notify')
      if (record.sealed !== true && record.deleted !== true && !isObject(record.value)) throw new Error('a readable record has no value')
      if (before !== undefined && this.order(before, record) >= 0) {
        throw new Error(`records out of order: ${JSON.stringify([before.seq, before.collection, before.owner, before.key])} before ${JSON.stringify([record.seq, record.collection, record.owner, record.key])}`)
      }
      before = record
    }
  }

  /** (seq, collection, owner, key), the texts compared as bytes. */
  private order(a: JsonObject, b: JsonObject): number {
    if (a.seq !== b.seq) return (a.seq as number) - (b.seq as number)
    for (const field of ['collection', 'owner', 'key']) {
      const compared = Buffer.compare(bytesOf(String(a[field])), bytesOf(String(b[field])))
      if (compared !== 0) return compared
    }
    return 0
  }

  // Steps

  private async step(raw: JsonObject): Promise<void> {
    const kind = String(raw.do)
    const fields = STEP_FIELDS[kind]
    if (fields === undefined) throw new Error(`unknown step ${kind}`)
    onlyKeys('step', raw, ['do', 'as', 'expect', ...fields.step])
    const step = this.filled(raw)
    const expect = (step.expect ?? {}) as JsonObject
    if (!isObject(expect)) throw new Error('expect must be an object')
    onlyKeys('expect', expect, fields.expect)

    switch (kind) {
      case 'wait':
        if (typeof step.ms !== 'number') throw new Error('wait needs ms')
        // The clock moves forward by exactly that much, and only here.
        this.h.clock.now += step.ms
        return
      case 'sync':
        return this.syncStep(raw, step, expect)
      case 'media.put':
      case 'media.get':
      case 'media.delete':
        return this.mediaStep(kind, step, expect)
      default:
        return this.deviceStep(kind, step, expect)
    }
  }

  private async syncStep(raw: JsonObject, step: JsonObject, expect: JsonObject): Promise<void> {
    let body: Json
    if ('body' in step) {
      for (const field of ['since', 'limit', 'mutations', 'generate']) {
        if (field in step) throw new Error(`a sync step has "body" or "${field}", not both`)
      }
      body = step.body!
      if (isObject(body) && 'since' in body) body = { ...body, since: this.cursor(body.since!) }
    } else {
      const mutations = [...((step.mutations as Json[] | undefined) ?? [])]
      if (step.generate !== undefined) {
        // Taken from the step before templates were filled in, so that {i} is still there.
        const generate = raw.generate as { count: number; mutation: Json }
        onlyKeys('generate', generate as unknown as JsonObject, ['count', 'mutation'])
        for (let copy = 1; copy <= generate.count; copy++) mutations.push(this.filled(generate.mutation, copy))
      }
      body = {
        since: this.cursor(step.since ?? null),
        ...(step.limit !== undefined && { limit: step.limit }),
        ...((step.mutations !== undefined || step.generate !== undefined) && { mutations }),
      }
    }
    const sent = isObject(body) && Array.isArray(body.mutations) ? body.mutations : []
    const sentIds = sent.map((mutation) => (isObject(mutation) ? String(mutation.id) : ''))
    const since = isObject(body) ? body.since : undefined

    let reply = await this.sync(step.as!, body)
    this.refusal(reply, expect)
    if (reply.status >= 400) return
    this.checkPage(reply.json, since, sentIds)
    const combined: JsonObject = { ...reply.json }
    const records = [...reply.json.records]
    if (step.drain === true) {
      let page = reply.json
      while (page.more) {
        reply = await this.sync(step.as!, { since: page.cursor, ...(step.limit !== undefined && { limit: step.limit }) })
        if (reply.status !== 200) throw new Error(`a page of the drain was answered ${reply.status}`)
        this.checkPage(reply.json, page.cursor, [])
        page = reply.json
        records.push(...page.records)
      }
      combined.cursor = page.cursor
      combined.more = page.more
    }
    // What else lives in the space, the setup record included, is none of the scenario's business.
    combined.records = records.filter((record) => String(record.collection).startsWith(this.namespace))

    if (expect.reply !== undefined) {
      if (!isObject(expect.reply)) throw new Error('expect.reply must be an object')
      this.match(expect.reply, combined, 'reply')
    }
    if (expect.counts !== undefined) {
      const counts = expect.counts as JsonObject
      onlyKeys('counts', counts, ['records', 'results'])
      for (const [field, count] of Object.entries(counts)) {
        const actual = (combined[field] as Json[]).length
        if (actual !== count) throw new Error(`expected ${String(count)} ${field}, got ${actual}`)
      }
    }
  }

  private fill(body: Json | undefined): Uint8Array<ArrayBuffer> {
    if (!isObject(body) || typeof body.fill !== 'number' || typeof body.size !== 'number') throw new Error('a media body is { fill, size }')
    onlyKeys('body', body, ['fill', 'size'])
    return new Uint8Array(body.size).fill(body.fill)
  }

  private async mediaStep(kind: string, step: JsonObject, expect: JsonObject): Promise<void> {
    let path = `/v1/media/${encodeURIComponent(String(step.id))}`
    const headers = this.headersOf(step.as)
    let reply: Reply
    if (kind === 'media.put') {
      const query = new URLSearchParams()
      for (const field of ['collection', 'key', 'gate']) {
        if (step[field] !== undefined) query.set(field, String(step[field]))
      }
      if ([...query].length > 0) path += `?${query.toString()}`
      reply = await this.send('PUT', path, { ...headers, ...(step.type !== undefined && { 'content-type': String(step.type) }) }, this.fill(step.body))
    } else {
      reply = await this.send(kind === 'media.get' ? 'GET' : 'DELETE', path, headers)
    }
    this.refusal(reply, expect)
    if (kind === 'media.put') this.match(expect.reply, reply.json, 'reply')
    if (kind === 'media.get') {
      if (reply.status < 400) {
        if (typeof expect.type !== 'string' || expect.body === undefined) throw new Error('a media.get that succeeds must expect type and body')
        if (reply.headers.get('content-type') !== expect.type) {
          throw new Error(`expected Content-Type ${expect.type}, got ${String(reply.headers.get('content-type'))}`)
        }
        if (Buffer.compare(reply.bytes, this.fill(expect.body)) !== 0) throw new Error(`the bytes differ (${reply.bytes.byteLength} received)`)
      }
      for (const [name, value] of Object.entries((expect.headers ?? {}) as JsonObject)) {
        if (reply.headers.get(name) !== value) throw new Error(`expected header ${name}: ${String(value)}, got ${String(reply.headers.get(name))}`)
      }
    }
  }

  private async deviceStep(kind: string, step: JsonObject, expect: JsonObject): Promise<void> {
    const headers = this.headersOf(step.as)
    if (kind === 'device.enroll') {
      const reply = await this.send('POST', '/v1/devices', headers, {
        member: this.resolved(step.member!),
        name: step.name,
        platform: step.platform,
        ...(step.build !== undefined && { build: step.build }),
      })
      this.refusal(reply, expect)
      if (reply.status === 201) {
        const body = reply.json as { device: { id: string }; token: string }
        const [spaceId, deviceId, secret, ...more] = body.token.split('.')
        if (spaceId !== this.space.id || deviceId !== body.device.id || !SECRET.test(secret ?? '') || more.length > 0) {
          throw new Error('the token is not <space id>.<device id>.<43 base64url characters>')
        }
        if (step.save !== undefined) this.devices.set(String(step.save), { id: body.device.id, token: body.token })
      } else if (step.save !== undefined) {
        throw new Error('a step that saves a device must expect 201')
      }
      this.match(expect.reply, reply.json, 'reply')
      return
    }
    if (kind === 'device.list') {
      const reply = await this.send('GET', '/v1/devices', headers)
      this.refusal(reply, expect)
      if (reply.status !== 200) return
      const { devices } = reply.json as { devices: JsonObject[] }
      if (devices.filter((device) => device.current === true).length !== 1) throw new Error('exactly one listed device must be current')
      const patterns = ((expect.reply as JsonObject | undefined)?.devices ?? []) as JsonObject[]
      if (expect.reply !== undefined) onlyKeys('expect.reply', expect.reply as JsonObject, ['devices'])
      for (const pattern of patterns) {
        const named = /^\$device:(.+)$/.exec(String(pattern.id))
        if (!named) throw new Error('a device pattern must have "id": "$device:NAME"')
        const listed = devices.find((device) => device.id === this.device(named[1]!).id)
        if (listed === undefined) throw new Error(`device ${named[1]} is not listed`)
        this.match(pattern, listed, `device ${named[1]}`)
      }
      for (const name of (expect.without ?? []) as string[]) {
        if (devices.some((device) => device.id === this.device(name).id)) throw new Error(`device ${name} is still listed`)
      }
      return
    }
    if (kind === 'device.update') {
      const reply = await this.send('PATCH', '/v1/devices/me', headers, step.body)
      this.refusal(reply, expect)
      this.match(expect.reply, reply.json, 'reply')
      return
    }
    const id = step.device !== undefined ? this.device(String(step.device)).id : String(step.id)
    const reply = await this.send('DELETE', `/v1/devices/${encodeURIComponent(id)}`, headers)
    this.refusal(reply, expect)
  }
}

/** Whether a runner with these capabilities runs the scenario, or skips it. */
export function canRun(scenario: Scenario, has: ReadonlySet<Capability>): boolean {
  return (scenario.needs ?? []).every((need) => has.has(need as Capability))
}

/** Runs one scenario in a new space of the harness; throws at the first step that fails. */
export async function runScenario(h: Harness, scenario: Scenario): Promise<void> {
  await new Run(h, scenario).run()
}
