import { z } from 'zod'
import type { Db } from './db/db.js'
import { migrate } from './db/migrate.js'
import { pgliteDb } from './db/pglite.js'
import type { Deps } from './deps.js'
import { createSpace, identityOfInvite, inviteText, newSpaceInput } from './spaces.js'

/**
 * A preview runs without a database: one space, described by the `PREVIEW_SEED` variable, in a
 * Postgres that lives in the function's memory. Photos, places and the invite are the real thing;
 * likes, comments and edits last only until the function restarts. It exists so the app can be
 * tried against real albums before the database does, and is not a way to run the service.
 */
const previewSeed = z.object({
  /** The invite the app is built with: `<space uuid>.<secret>`. */
  invite: inviteText,
  space: newSpaceInput,
})

/**
 * The preview's database. The seed is checked at once; Postgres starts, and the space is created,
 * on the first query, so a bad album link fails that request instead of the whole function.
 */
export function previewDb(seedJson: string, outside: Omit<Deps, 'db'>): Db {
  const seed = previewSeed.parse(JSON.parse(seedJson))
  const identity = identityOfInvite(seed.invite)

  // Postgres is booted once per function. It holds a few hundred megabytes that nothing frees,
  // so a start that failed must not boot another one.
  let booted: Promise<Db> | undefined
  const boot = () =>
    (booted ??= (async () => {
      const { PGlite } = await import('@electric-sql/pglite')
      const db = pgliteDb(new PGlite())
      await migrate(db)
      // A phone keeps its place in the stream of changes across restarts of the function. Starting
      // the counter at the clock keeps every new change ahead of any place handed out before.
      await db.query(`select setval('social_seq', $1::bigint)`, [outside.now()])
      return db
    })())

  /** Only the seeding, which needs Google to answer, is tried again after a failure. */
  async function start(): Promise<Db> {
    const db = await boot()
    const seeded = await db.query('select 1 from spaces where id = $1', [identity.spaceId])
    if (seeded.length === 0) await createSpace({ ...outside, db }, seed.space, identity)
    return db
  }

  let started: Promise<Db> | undefined
  const open = () =>
    (started ??= start().catch((error: unknown) => {
      // The next request tries again rather than replaying this failure for the function's life.
      started = undefined
      throw error
    }))

  return {
    query: async (sql, params) => (await open()).query(sql, params),
    transaction: async (statements) => (await open()).transaction(statements),
  }
}
