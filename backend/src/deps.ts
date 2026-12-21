import type { Db } from './db/db.js'
import type { FetchLike } from './google/client.js'

/** Everything the app needs from the outside world, so tests can supply all of it. */
export interface Deps {
  db: Db
  fetch: FetchLike
  /** Milliseconds since the epoch. */
  now: () => number
  /** A signal that aborts after so many milliseconds. `AbortSignal.timeout` when absent; tests bring a clock they can move. */
  timeout?: (ms: number) => AbortSignal
  /** Keeps work alive after the response has been sent (`waitUntil` on Vercel). */
  background: (task: Promise<unknown>) => void
  adminToken: string
  /** Set when the database is the in-memory preview one, which forgets every write on restart. */
  preview?: boolean
  /** The lowest app build that may still write records; sent with every sync reply. Absent means 0. */
  minBuild?: number
  /** When true, records and media refuse the invite form and take device tokens only. */
  recordsNeedDevice?: boolean
}
