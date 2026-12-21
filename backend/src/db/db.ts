export type Row = Record<string, unknown>

export interface Statement {
  sql: string
  params?: readonly unknown[]
}

/**
 * The whole database surface the app uses. Transactions are a fixed list of statements because
 * that is what Neon's HTTP driver can run atomically without holding a connection open.
 */
export interface Db {
  query(sql: string, params?: readonly unknown[]): Promise<Row[]>
  /** Runs every statement in one transaction and returns the rows of each. */
  transaction(statements: readonly Statement[]): Promise<Row[][]>
}
