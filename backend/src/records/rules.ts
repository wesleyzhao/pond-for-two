/**
 * The rules of docs/RECORDS.md as code: what a request and a mutation must look like (pure
 * checks), and the statements that decide and store a mutation. The SQL here is the SQL of the
 * contract, section 2.4; test/contract.test.ts compares the two.
 */
import { z } from 'zod'
import { dbInt, invalid } from '../http.js'

/**
 * Every number of the contract's "Limits" table (section 0), in one object that the routes read
 * when a request arrives, so a test can lower one and put it back.
 */
export const limits = {
  mutationsPerRequest: 50,
  syncBodyBytes: 4_000_000,
  valueBytes: 65_536,
  valueDepth: 32,
  liveRecords: 50_000,
  /** Shared with the photo feed's writes: one budget per space. */
  writeUnitsPerHour: 3000,
  mutationCost: 2,
  mediaDeleteCost: 1,
  pageRecords: 500,
  pageBytes: 1_000_000,
  mediaBytes: 600_000,
  mediaUploadsPerHour: 60,
  /**
   * Storage is held to quotas by the kind of space (`spaces.kind`). A trusted space is one the
   * operator made or marked, and every space that existed when kinds came; every other space is
   * public, those made through POST /v1/spaces (the only way a stranger has to a space) and those
   * older code made. Public spaces have smaller quotas of their own, and all of them together may
   * fill only the total less the reserve, so nothing a stranger stores can take the room of a
   * trusted couple.
   */
  mediaBytesPerSpace: 200_000_000,
  publicMediaBytesPerSpace: 25_000_000,
  mediaBytesTotal: 350_000_000,
  /** The part of `mediaBytesTotal` that public spaces together may not fill. */
  mediaBytesReserved: 150_000_000,
  /** Bytes of live values and notifies a space may hold; counted in `spaces.record_bytes`. */
  recordBytesPerSpace: 20_000_000,
  publicRecordBytesPerSpace: 5_000_000,
  /** The same over all spaces together. */
  recordBytesTotal: 100_000_000,
  /** The part of `recordBytesTotal` that public spaces together may not fill. */
  recordBytesReserved: 40_000_000,
  /** Media no record names is removed once it is older than this. */
  mediaUnnamedMs: 7 * 24 * 60 * 60 * 1000,
  devicesPerSpace: 20,
  enrollmentsPerHour: 20,
}

/**
 * SQL: is space `$1` a public one (see `limits`)? Anything but exactly 'trusted' is public, so a
 * kind nobody knows never gets the trusted quotas.
 */
export const IS_PUBLIC_SQL = `(select kind is distinct from 'trusted' from spaces where id = $1)`
/** SQL: the public spaces, for a `where`. */
export const PUBLIC_KIND_SQL = `kind is distinct from 'trusted'`

/** The advisory locks that make the growth of public spaces one at a time, one for each pool. */
export const PUBLIC_RECORDS_LOCK = 506_001
export const PUBLIC_MEDIA_LOCK = 506_002

/**
 * The two statements a transaction that may grow a public space runs before anything that reads
 * how full the public pool is. Two public spaces that grow at the same moment would otherwise
 * each read the pool from its own snapshot, both see room, and between them fill the reserve.
 * Each statement of a transaction reads committed data as of its own start, so the lock is taken
 * in a statement of its own, before the statements that check; it is held until the transaction
 * ends, and the next public writer's checks see what this one wrote.
 *
 * Only a public space takes it: a trusted couple never waits on strangers. A public writer waits
 * at most `lock_timeout` (set first, for this transaction only) and then fails, so one stranger
 * holding the lock cannot keep others waiting for long. Lock order: the space's own row first
 * (LOCK_SQL, in a sync), then this; nothing holding this waits for another space's row, so it
 * cannot deadlock with a sync or a recount. `$1` space id.
 */
export const publicGrowthLockSql = (key: number): readonly string[] => [
  `select set_config('lock_timeout', '5s', true) from spaces where id = $1 and ${PUBLIC_KIND_SQL}`,
  `select pg_advisory_xact_lock(${key}) from spaces where id = $1 and ${PUBLIC_KIND_SQL}`,
]

const MAX_INTEGER = Number.MAX_SAFE_INTEGER

/**
 * The `minBuild` of every sync reply, from the MIN_BUILD variable: a positive integer, and 0 for
 * anything else, so that a typing mistake there cannot lock every phone out.
 */
export function minBuildOf(variable: string | undefined): number {
  const build = /^[0-9]{1,16}$/.test(variable ?? '') ? Number(variable) : 0
  return build <= MAX_INTEGER ? build : 0
}

export const collectionName = z
  .string()
  .regex(/^[a-z][a-z0-9]{1,23}\.[a-z][a-z0-9-]{0,39}$/, 'must be <miniapp>.<name>')
/** Also the pattern of a gate. */
export const recordKey = z.string().regex(/^[A-Za-z0-9._:/-]{1,120}$/, 'must be 1-120 letters, digits or . _ : / -')
const mutationId = z.string().regex(/^[A-Za-z0-9._:-]{1,64}$/, 'must be 1-64 letters, digits or . _ : -')
/** The contract's "integer": a whole number from 0 to 2^53 - 1. */
export const wireInteger = z.number().int().min(0).max(MAX_INTEGER)

type JsonObject = Record<string, unknown>

const isObject = (value: unknown): value is JsonObject => typeof value === 'object' && value !== null && !Array.isArray(value)

/** Postgres cannot store U+0000 and silently rewrites half a surrogate pair. */
const storable = (text: string) => text.isWellFormed() && !text.includes('\u0000')

export interface SyncRequest {
  since: number
  limit: number
  /** Only the id has been looked at; the rest of each mutation is checked on its own. */
  mutations: { id: string; raw: JsonObject }[]
}

/**
 * Checks the envelope of a sync request, in the order of section 2.1. What is wrong here fails
 * the whole request, because a result needs a mutation id to be addressed to.
 */
export function parseSyncRequest(body: unknown): SyncRequest {
  if (!isObject(body)) throw invalid('body: must be a JSON object')
  if (!wireInteger.safeParse(body.since).success) throw invalid('body.since: must be a cursor from an earlier reply, or 0')

  // `null` is a wrong type, not an absent field, so only `undefined` takes the default.
  const limit = body.limit === undefined ? limits.pageRecords : body.limit
  if (!wireInteger.min(1).max(limits.pageRecords).safeParse(limit).success) {
    throw invalid(`body.limit: must be an integer from 1 to ${limits.pageRecords}`)
  }

  const list = body.mutations === undefined ? [] : body.mutations
  if (!Array.isArray(list)) throw invalid('body.mutations: must be an array')
  if (list.length > limits.mutationsPerRequest) {
    throw invalid(`body.mutations: at most ${limits.mutationsPerRequest} in one request`)
  }
  const mutations = list.map((raw: unknown, index) => {
    if (!isObject(raw)) throw invalid(`body.mutations.${index}: must be an object`)
    const id = mutationId.safeParse(raw.id)
    if (!id.success) throw invalid(`body.mutations.${index}.id: ${id.error.issues[0]?.message ?? 'is invalid'}`)
    return { id: id.data, raw }
  })
  const seen = new Set<string>()
  for (const { id } of mutations) {
    if (seen.has(id)) throw invalid(`body.mutations: the id ${id} is used twice`)
    seen.add(id)
  }
  return { since: body.since as number, limit: limit as number, mutations }
}

export type RejectionCode = 'invalid' | 'too_large' | 'quota'

export interface Rejection {
  ok: false
  code: RejectionCode
  message: string
}

interface Addressed {
  ok: true
  collection: string
  key: string
  own: boolean
  /** The time of the edit: the server's clock minus the mutation's age. */
  t: number
}

export interface CheckedPut extends Addressed {
  op: 'put'
  gate: string | null
  /** `once` as sent, or implied by a gate. */
  once: boolean
  /** Compact JSON text. */
  value: string
  /** Compact JSON text of exactly `{ title, body, link }`. */
  notify: string | null
}

export interface CheckedDelete extends Addressed {
  op: 'delete'
}

export type CheckedMutation = CheckedPut | CheckedDelete | Rejection

const rejected = (message: string, code: RejectionCode = 'invalid'): Rejection => ({ ok: false, code, message })

/** The first thing wrong with the nesting or the text of a value, or null. Level 1 is the value itself. */
function valueProblem(value: unknown, level: number): string | null {
  if (typeof value === 'string') return storable(value) ? null : 'text must be valid Unicode without U+0000'
  if (typeof value !== 'object' || value === null) return null
  if (level > limits.valueDepth) return `nested deeper than ${limits.valueDepth} levels`
  if (Array.isArray(value)) {
    for (const item of value) {
      const problem = valueProblem(item, level + 1)
      if (problem !== null) return problem
    }
    return null
  }
  for (const [name, item] of Object.entries(value)) {
    if (!storable(name)) return 'a key must be valid Unicode without U+0000'
    const problem = valueProblem(item, level + 1)
    if (problem !== null) return problem
  }
  return null
}

const NOTIFY_LENGTHS = { title: 100, body: 300, link: 500 } as const

/** `{ title, body, link }` as JSON text without whatever else was sent along, or what is wrong. */
function notifyText(notify: unknown): { text: string } | { problem: string } {
  if (!isObject(notify)) return { problem: 'notify: must be an object' }
  const kept: Record<string, string> = {}
  for (const [field, max] of Object.entries(NOTIFY_LENGTHS)) {
    const text = notify[field]
    if (typeof text !== 'string' || text.length < 1 || text.length > max) {
      return { problem: `notify.${field}: must be a string of 1 to ${max} characters` }
    }
    if (!storable(text)) return { problem: `notify.${field}: must be valid Unicode without U+0000` }
    kept[field] = text
  }
  return { text: JSON.stringify(kept) }
}

/**
 * Checks one mutation on its own, without the database: the twelve checks of section 1.7 in
 * their order (a delete stops after the fifth). `now` is the request's one reading of the clock.
 */
export function checkMutation(raw: JsonObject, now: number): CheckedMutation {
  const { op, collection, key, own, age, gate, once, value, notify } = raw
  if (op !== 'put' && op !== 'delete') return rejected('op: must be "put" or "delete"')
  if (!collectionName.safeParse(collection).success) return rejected('collection: must be <miniapp>.<name>')
  if (!recordKey.safeParse(key).success) return rejected('key: must be 1-120 letters, digits or . _ : / -')
  if (own !== undefined && typeof own !== 'boolean') return rejected('own: must be true or false')
  if (age !== undefined && !(typeof age === 'number' && Number.isFinite(age) && age >= 0)) {
    return rejected('age: must be a number of milliseconds, 0 or more')
  }
  const addressed = {
    ok: true as const,
    collection: collection as string,
    key: key as string,
    own: own === true,
    // An age longer than the clock itself gives 0, never a negative time.
    t: now - Math.min(Math.round((age as number | undefined) ?? 0), now),
  }
  if (op === 'delete') return { ...addressed, op }

  if (gate !== undefined && !recordKey.safeParse(gate).success) {
    return rejected('gate: must be 1-120 letters, digits or . _ : / -')
  }
  if (gate !== undefined && own !== true) return rejected('gate: only a record of your own (own: true) can have a gate')
  if (once !== undefined && typeof once !== 'boolean') return rejected('once: must be true or false')
  if (!isObject(value)) return rejected('value: must be a JSON object')
  const problem = valueProblem(value, 1)
  if (problem !== null) return rejected(`value: ${problem}`)

  let notifyJson: string | null = null
  if (notify !== undefined) {
    const checked = notifyText(notify)
    if ('problem' in checked) return rejected(checked.problem)
    notifyJson = checked.text
  }
  const valueJson = JSON.stringify(value)
  if (Buffer.byteLength(valueJson, 'utf8') > limits.valueBytes) {
    return rejected(`value: larger than ${limits.valueBytes} bytes`, 'too_large')
  }
  return {
    ...addressed,
    op,
    gate: (gate as string | undefined) ?? null,
    // A gate implies once: otherwise a member could post a blank, read the other's answer and edit.
    once: once === true || gate !== undefined,
    value: valueJson,
    notify: notifyJson,
  }
}

/**
 * Makes requests with mutations wait for each other, one space at a time, so each later statement
 * decides from what the request before it committed. Its row is the counter before this
 * request's writes. `$1` space id.
 *
 * `for no key update` is the lock an update of `seq` takes anyway. Unlike `for update` it lets
 * inserts that only check their foreign key to the space (media, likes, devices) go ahead, which
 * is what keeps an upload and a sync from deadlocking.
 */
export const LOCK_SQL = `select seq from spaces where id = $1 for no key update`

const RECORD_COLUMNS = 'gate, once, deleted, value, notify, edited_at, edited_by, seq'

/** What both mutation statements return: the verdict, and the stored record after the mutation. */
const OUTCOME_SQL = `
select v.status, s.gate, s.once, s.deleted, s.value, s.notify, s.edited_at, s.edited_by, s.seq
from verdict v
left join (
  select ${RECORD_COLUMNS} from written
  union all
  select ${RECORD_COLUMNS} from existing
  where (select status from verdict) in ('unchanged', 'conflict')
) s on true`

const EXISTING_SQL = `
with existing as (
  select gate, once, deleted, value, notify, edited_at, edited_by, edited_device, seq
  from records
  where space_id = $1 and collection = $2 and owner = $3 and key = $4
),`

/**
 * True when a put that grows what the space holds by `growth.bytes` would take the space over its
 * quota (by its kind), all spaces over theirs, or, for a public space, all public spaces over the
 * total less the reserve. A put that does not grow is never refused for bytes.
 */
const overBytesSql = () => `(select bytes from growth) > 0
         and ((select record_bytes from spaces where id = $1) + (select bytes from growth)
                > case when ${IS_PUBLIC_SQL} then ${limits.publicRecordBytesPerSpace} else ${limits.recordBytesPerSpace} end
              or (select coalesce(sum(record_bytes), 0) from spaces) + (select bytes from growth) > ${limits.recordBytesTotal}
              or ${IS_PUBLIC_SQL}
                 and (select coalesce(sum(record_bytes), 0) from spaces where ${PUBLIC_KIND_SQL}) + (select bytes from growth)
                     > ${limits.recordBytesTotal - limits.recordBytesReserved})`

/**
 * Decides a put (the table of section 1.7) and, when it is applied, stores it, bumps the space
 * counter, counts the bytes it adds or frees in `spaces.record_bytes`, and sends the other owners'
 * records under the same gate again. `$1` space id, `$2` collection, `$3` owner, `$4` key, `$5`
 * gate or null, `$6` effective once, `$7` value as JSON text, `$8` notify as JSON text or null,
 * `$9` the edit's time, `$10` member id, `$11` device id or `''`. The `on conflict`
 * branch leaves gate and once alone: they are fixed at creation. Bytes are the length of the
 * stored JSON text; records from before `record_bytes` was counted were never added, so the
 * count does not go below 0 when they are made smaller or deleted.
 */
export const putSql = () => `${EXISTING_SQL}
growth as (
  select octet_length($7::jsonb::text) + coalesce(octet_length($8::jsonb::text), 0)
         - coalesce((select case when deleted then 0
                                 else octet_length(value::text) + coalesce(octet_length(notify::text), 0) end
                     from existing), 0) as bytes
),
verdict as (
  select case
    when e.seq is null then
      case when (select count(*) from records where space_id = $1 and not deleted) >= ${limits.liveRecords}
           then 'quota'
           when ${overBytesSql()} then 'full'
           else 'applied' end
    when e.once then
      case when not e.deleted and $6::boolean and e.gate is not distinct from $5::text
                and e.value = $7::jsonb
           then 'unchanged' else 'conflict' end
    when $6::boolean then 'invalid'
    when not e.deleted and e.value = $7::jsonb then 'unchanged'
    when e.edited_at > $9::bigint
         and not (e.edited_by = $10::text and e.edited_device = $11::text) then 'conflict'
    when e.deleted
         and (select count(*) from records where space_id = $1 and not deleted) >= ${limits.liveRecords}
      then 'quota'
    when ${overBytesSql()} then 'full'
    else 'applied'
  end as status
  from (select 1) one left join existing e on true
),
clock as (
  update spaces set seq = seq + 1, record_bytes = greatest(0, record_bytes + (select bytes from growth))
  where id = $1 and (select status from verdict) = 'applied'
  returning seq
),
written as (
  insert into records (space_id, collection, owner, key, gate, once, value, notify, deleted,
                       edited_at, edited_by, edited_device, seq)
  select $1, $2, $3, $4, $5::text, $6::boolean, $7::jsonb, $8::jsonb, false,
         $9::bigint, $10::text, $11::text, clock.seq
  from clock
  on conflict (space_id, collection, owner, key) do update set
    value = excluded.value, notify = excluded.notify, deleted = false,
    edited_at = greatest(records.edited_at, excluded.edited_at),
    edited_by = excluded.edited_by, edited_device = excluded.edited_device, seq = excluded.seq
  returning ${RECORD_COLUMNS}
),
revealed as (
  update records r set seq = clock.seq
  from clock
  where r.space_id = $1 and r.collection = $2 and r.gate = $5::text
    and r.owner <> $3 and not r.deleted
  returning 1
)${OUTCOME_SQL}`

/**
 * Decides a delete and, when it is applied, turns the record into a tombstone, gives its bytes
 * back in `spaces.record_bytes`, and removes the media uploaded for it: every uploader's when the
 * record is the space's, the owner's otherwise.
 * `$1` space id, `$2` collection, `$3` owner, `$4` key, `$5` the edit's time, `$6` member id,
 * `$7` device id or `''`.
 */
export const DELETE_SQL = `${EXISTING_SQL}
verdict as (
  select case
    when e.seq is null or e.deleted then 'unchanged'
    when e.edited_at > $5::bigint
         and not (e.edited_by = $6::text and e.edited_device = $7::text) then 'conflict'
    else 'applied'
  end as status
  from (select 1) one left join existing e on true
),
clock as (
  update spaces set seq = seq + 1,
    record_bytes = greatest(0, record_bytes
      - (select octet_length(value::text) + coalesce(octet_length(notify::text), 0) from existing))
  where id = $1 and (select status from verdict) = 'applied'
  returning seq
),
written as (
  update records r set deleted = true, value = '{}'::jsonb, notify = null,
    edited_at = greatest(r.edited_at, $5::bigint), edited_by = $6::text,
    edited_device = $7::text, seq = clock.seq
  from clock
  where r.space_id = $1 and r.collection = $2 and r.owner = $3 and r.key = $4
  returning r.gate, r.once, r.deleted, r.value, r.notify, r.edited_at, r.edited_by, r.seq
),
swept as (
  delete from media m
  where m.space_id = $1 and m.collection = $2 and m.key = $4
    and ($3 = '' or m.owner::text = $3) and exists (select 1 from written)
  returning 1
)${OUTCOME_SQL}`

/** Rule 2 as SQL: is record `r` sealed for member `$2`? Used twice in the delta. */
const SEALED_SQL = `(r.gate is not null and r.owner <> $2 and not r.deleted and not exists (
      select 1 from records m
      where m.space_id = r.space_id and m.collection = r.collection
        and m.gate = r.gate and m.owner = $2)) as sealed`

/**
 * The pull of section 1.10 in one statement: the page after `since` as the caller may see it,
 * cut by `limit` and by the byte budget but never inside one seq. `$1` space id, `$2` the
 * caller's member id, `$3` since, `$4` limit. No row means the space is gone.
 */
export const deltaSql = () => `
with head as (
  select r.seq, r.collection, r.owner, r.key,
         case when r.deleted or v.sealed then 0 else octet_length(r.value::text) end as bytes
  from records r
  cross join lateral (
    select ${SEALED_SQL}
  ) v
  where r.space_id = $1 and r.seq > $3::bigint and not (r.deleted and $3::bigint = 0)
  order by r.seq, r.collection, r.owner, r.key
  limit $4::int
),
ranked as (
  select seq, coalesce(sum(bytes) over (order by seq, collection, owner, key
                                        rows between unbounded preceding and 1 preceding), 0) as before
  from head
),
cut as (select max(seq) as last from ranked where before < ${limits.pageBytes})
select s.seq as counter,
       (select last from cut) as last,
       exists (select 1 from records x
               where x.space_id = $1 and x.seq > (select last from cut)
                 and not (x.deleted and $3::bigint = 0)) as more,
       coalesce((
         select json_agg(json_build_object(
                  'collection', r.collection, 'owner', r.owner, 'key', r.key, 'gate', r.gate,
                  'once', r.once, 'deleted', r.deleted, 'sealed', v.sealed,
                  'value', case when r.deleted or v.sealed then null else r.value end,
                  'notify', case when r.deleted then null else r.notify end,
                  'by', r.edited_by, 'at', r.edited_at, 'seq', r.seq)
                order by r.seq, r.collection, r.owner, r.key)
         from records r
         cross join lateral (
           select ${SEALED_SQL}
         ) v
         where r.space_id = $1 and r.seq > $3::bigint and r.seq <= (select last from cut)
           and not (r.deleted and $3::bigint = 0)), '[]'::json) as records
from spaces s where s.id = $1`

/** A record as it travels (section 1.3). `gate`, `value` and `notify` are left out, never null. */
export interface WireRecord {
  collection: string
  owner: string
  key: string
  gate?: string
  once: boolean
  deleted: boolean
  sealed: boolean
  value?: unknown
  notify?: unknown
  by: string
  at: number
  seq: number
}

const lockRow = z.object({ seq: dbInt })

const outcomeRow = z.object({
  status: z.enum(['applied', 'unchanged', 'conflict', 'quota', 'full', 'invalid']),
  gate: z.string().nullable(),
  once: z.boolean().nullable(),
  deleted: z.boolean().nullable(),
  value: z.unknown(),
  notify: z.unknown(),
  edited_at: dbInt.nullable(),
  edited_by: z.string().nullable(),
  seq: dbInt.nullable(),
})

const deltaRecord = z.object({
  collection: z.string(),
  owner: z.string(),
  key: z.string(),
  gate: z.string().nullable(),
  once: z.boolean(),
  deleted: z.boolean(),
  sealed: z.boolean(),
  value: z.unknown(),
  notify: z.unknown(),
  by: z.string(),
  at: dbInt,
  seq: dbInt,
})

const deltaRow = z.object({
  counter: dbInt,
  last: dbInt.nullable(),
  more: z.boolean(),
  records: z.array(deltaRecord),
})

/** The counter before the request's writes, or null when the space is gone. */
export function counterBefore(rows: readonly unknown[]): number | null {
  return rows[0] === undefined ? null : lockRow.parse(rows[0]).seq
}

export type Outcome =
  | { status: 'applied' | 'unchanged' | 'conflict'; record?: WireRecord }
  | { status: 'rejected'; code: RejectionCode; message: string }

/** Turns the one row of a put or a delete into the mutation's result. */
export function outcomeOf(row: unknown, mutation: CheckedPut | CheckedDelete, owner: string): Outcome {
  const { status, ...stored } = outcomeRow.parse(row)
  if (status === 'quota') {
    return { status: 'rejected', code: 'quota', message: `this space already holds ${limits.liveRecords} records` }
  }
  if (status === 'full') {
    return { status: 'rejected', code: 'quota', message: 'there is no room left for records this large' }
  }
  if (status === 'invalid') {
    return { status: 'rejected', code: 'invalid', message: 'once: this record was created without once or a gate, and its rules are fixed' }
  }
  // A delete of nothing: there is no record to show.
  if (stored.seq === null) return { status }
  return {
    status,
    record: {
      collection: mutation.collection,
      owner,
      key: mutation.key,
      ...(stored.gate !== null && { gate: stored.gate }),
      once: stored.once === true,
      deleted: stored.deleted === true,
      // A result is always the caller's own record or the space's, so it is never sealed.
      sealed: false,
      ...(stored.deleted !== true && { value: stored.value }),
      ...(stored.deleted !== true && stored.notify != null && { notify: stored.notify }),
      by: stored.edited_by ?? '',
      at: stored.edited_at ?? 0,
      seq: stored.seq,
    },
  }
}

export interface Delta {
  /** The space counter after this request's mutations. */
  counter: number
  /** The seq of the last record of the page; null when nothing changed after `since`. */
  last: number | null
  more: boolean
  records: WireRecord[]
}

/** Reads the delta's one row, or null when the space is gone. */
export function deltaOf(rows: readonly unknown[]): Delta | null {
  if (rows[0] === undefined) return null
  const { records, ...page } = deltaRow.parse(rows[0])
  return {
    ...page,
    records: records.map(({ gate, value, notify, ...record }) => ({
      ...record,
      ...(gate !== null && { gate }),
      ...(value != null && { value }),
      ...(notify != null && { notify }),
    })),
  }
}
