import { neon } from '@neondatabase/serverless'
import type { Db } from './db.js'

export function neonDb(connectionString: string): Db {
  const sql = neon(connectionString)
  return {
    query: (text, params = []) => sql.query(text, [...params]),
    transaction: (statements) => sql.transaction(statements.map((s) => sql.query(s.sql, [...(s.params ?? [])]))),
  }
}
