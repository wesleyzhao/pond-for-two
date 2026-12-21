import type { PGlite } from '@electric-sql/pglite'
import type { Db, Row } from './db.js'

/** Postgres in-process, for tests and the local dev server. */
export function pgliteDb(pg: PGlite): Db {
  return {
    query: async (sql, params = []) => (await pg.query<Row>(sql, [...params])).rows,
    transaction: (statements) =>
      pg.transaction(async (tx) => {
        const results: Row[][] = []
        for (const s of statements) results.push((await tx.query<Row>(s.sql, [...(s.params ?? [])])).rows)
        return results
      }),
  }
}
