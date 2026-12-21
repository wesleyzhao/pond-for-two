import type { Context, Hono } from 'hono'
import { type AppEnv, requireWriter } from '../auth.js'
import type { Statement } from '../db/db.js'
import type { Deps } from '../deps.js'
import { ApiError, invalid, limitPerHour } from '../http.js'
import {
  type CheckedDelete,
  type CheckedPut,
  type Outcome,
  DELETE_SQL,
  LOCK_SQL,
  PUBLIC_RECORDS_LOCK,
  checkMutation,
  counterBefore,
  deltaOf,
  deltaSql,
  limits,
  outcomeOf,
  parseSyncRequest,
  publicGrowthLockSql,
  putSql,
} from '../records/rules.js'

/**
 * The request's bytes, or `413` when there are more than `max`. A length the client declares is
 * believed when it is over the limit, so such a body is refused without being read.
 */
export async function readBytes(c: Context, max: number): Promise<Uint8Array> {
  const tooLarge = () => new ApiError(413, 'too_large', `the body is larger than ${max} bytes`)
  if (Number(c.req.header('content-length') ?? 0) > max) throw tooLarge()
  const bytes = new Uint8Array(await c.req.arrayBuffer())
  if (bytes.byteLength > max) throw tooLarge()
  return bytes
}

/** Parsed whatever the Content-Type says: the body of this route is always JSON. */
function parseJson(bytes: Uint8Array): unknown {
  try {
    return JSON.parse(new TextDecoder().decode(bytes))
  } catch {
    throw invalid('body: must be JSON')
  }
}

export function registerRecordRoutes(app: Hono<AppEnv>, deps: Deps): void {
  // One round trip pushes the phone's outbox and pulls what changed (docs/RECORDS.md, section 2).
  app.post('/v1/records/sync', async (c) => {
    const { spaceId, memberId, deviceId } = requireWriter(c, deps)
    // One reading of the clock for the whole request: ages are subtracted from it, and it is the
    // `now` of the reply.
    const now = deps.now()
    const { since, limit, mutations } = parseSyncRequest(parseJson(await readBytes(c, limits.syncBodyBytes)))

    if (mutations.length > 0) {
      // Every mutation of the list is paid for before any is looked at, also one that will turn
      // out unchanged or rejected: the budget bounds work asked of the server, not data stored.
      await limitPerHour(
        deps.db,
        now,
        `writes:${spaceId}`,
        limits.writeUnitsPerHour,
        'too many changes, try again in an hour',
        limits.mutationCost * mutations.length,
      )
    }

    const checked = mutations.map(({ raw }) => checkMutation(raw, now))
    const owned = (mutation: CheckedPut | CheckedDelete) => (mutation.own ? memberId : '')

    // A fixed list of statements in one transaction: the lock, each mutation in order (each sees
    // what the ones before it did), then the delta. That is one round trip to the database.
    const statements: Statement[] = []
    if (mutations.length > 0) statements.push({ sql: LOCK_SQL, params: [spaceId] })
    // A put can grow the space; a public one then waits its turn at the public pool, after its
    // own row's lock (publicGrowthLockSql says why, and why in this order).
    const turn = checked.some((m) => m.ok && m.op === 'put') ? publicGrowthLockSql(PUBLIC_RECORDS_LOCK) : []
    for (const sql of turn) statements.push({ sql, params: [spaceId] })
    for (const m of checked) {
      if (!m.ok) continue
      statements.push(
        m.op === 'put'
          ? { sql: putSql(), params: [spaceId, m.collection, owned(m), m.key, m.gate, m.once, m.value, m.notify, m.t, memberId, deviceId] }
          : { sql: DELETE_SQL, params: [spaceId, m.collection, owned(m), m.key, m.t, memberId, deviceId] },
      )
    }
    statements.push({ sql: deltaSql(), params: [spaceId, memberId, since, limit] })
    const rows = await deps.db.transaction(statements)

    const delta = deltaOf(rows.at(-1) ?? [])
    // The space was deleted after the credential was checked.
    if (delta === null) throw new ApiError(401, 'unauthorized', 'this space no longer exists')

    let next = (mutations.length > 0 ? 1 : 0) + turn.length
    const results = checked.map((m, index) => {
      const outcome: Outcome = m.ok
        ? outcomeOf(rows[next++]?.[0], m, owned(m))
        : { status: 'rejected', code: m.code, message: m.message }
      return { id: mutations[index]!.id, ...outcome }
    })

    // The counter before this request's writes decides a reset, so that a phone's own writes
    // cannot push the counter past its stale cursor and hide a restored database.
    const before = mutations.length > 0 ? (counterBefore(rows[0] ?? []) ?? delta.counter) : delta.counter
    const minBuild = deps.minBuild ?? 0
    if (since > before) {
      return c.json({ cursor: 0, more: false, reset: true, minBuild, now, results, records: [] })
    }
    return c.json({
      // `last` is only null when there is nothing after `since`, and then `more` is false.
      cursor: delta.more && delta.last !== null ? delta.last : delta.counter,
      more: delta.more,
      reset: false,
      minBuild,
      now,
      results,
      records: delta.records,
    })
  })
}
