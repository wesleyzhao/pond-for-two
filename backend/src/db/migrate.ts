import { readFile } from 'node:fs/promises'
import type { Db } from './db.js'

/**
 * Cuts a schema file into statements at each semicolon that ends a line. That is the whole
 * parser, which is why the file keeps to plain statements and never ends another line with one.
 */
export function statementsOf(schema: string): string[] {
  return schema
    .split(/;\s*$/m)
    .map((sql) => sql.trim())
    .filter((sql) => sql !== '')
}

/**
 * How long a statement of the migration may wait for a lock. `alter table … add column` needs the
 * table to itself, so it waits behind every request that is using the table, and every request
 * that comes after waits behind it: live traffic would stall for as long as the wait. Past this,
 * the migration fails, and so does the build, and the deployment that was live stays live.
 */
export const LOCK_TIMEOUT_SQL = `set local lock_timeout = '3s'`

/** Every table, column, index and sequence there is, as `objectOf` names them. */
export const EXISTING_OBJECTS_SQL = `
select 'table ' || table_name as name from information_schema.tables where table_schema = current_schema()
union all
select 'column ' || table_name || '.' || column_name from information_schema.columns where table_schema = current_schema()
union all
select 'index ' || indexname from pg_indexes where schemaname = current_schema()
union all
select 'sequence ' || sequence_name from information_schema.sequences where sequence_schema = current_schema()`

/** What a schema statement makes, named as `EXISTING_OBJECTS_SQL` names it; null when unknown. */
export function objectOf(statement: string): string | null {
  const sql = statement
    .split('\n')
    .filter((line) => !line.trimStart().startsWith('--'))
    .join(' ')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase()
  const found =
    /^create table if not exists ([a-z_]+)/.exec(sql)?.[1]?.replace(/^/, 'table ') ??
    /^create (?:unique )?index if not exists ([a-z_]+)/.exec(sql)?.[1]?.replace(/^/, 'index ') ??
    /^create sequence if not exists ([a-z_]+)/.exec(sql)?.[1]?.replace(/^/, 'sequence ')
  if (found !== undefined) return found
  const column = /^alter table ([a-z_]+) add column if not exists ([a-z_]+)/.exec(sql)
  return column ? `column ${column[1]}.${column[2]}` : null
}

/**
 * Changes to data that the schema needs once, which schema.sql cannot hold (it only adds). Each
 * runs in the transaction that applies the schema, after it, and only while its name is not in
 * `schema_steps`; the statement records the name itself, and a second migration running at the
 * same moment waits on that row and then changes nothing.
 */
export const ONE_TIME_STEPS: readonly { name: string; sql: string }[] = [
  {
    // `kind` is 'public' unless something says otherwise; the spaces there when it came are the
    // couples the operator knows. The alter table that adds the column holds the table until
    // this transaction ends, so no space made meanwhile can be among them.
    name: 'spaces-before-kinds-are-trusted',
    sql: `with step as (
  insert into schema_steps (name, done_at)
  values ('spaces-before-kinds-are-trusted', (extract(epoch from clock_timestamp()) * 1000)::bigint)
  on conflict (name) do nothing
  returning 1)
update spaces set kind = 'trusted', origin = 'before_kinds' where exists (select 1 from step)`,
  },
]

export interface Applied {
  /** The statements of the schema. */
  statements: number
  /** Those of them that ran: the ones whose table, column, index or sequence was not there yet. */
  ran: number
  /** The one-time steps that were still to run. */
  steps: string[]
}

/**
 * Runs, in one transaction, the statements of a schema that make something not there yet. Each
 * one also says "if not exists", but Postgres takes a statement's lock before it looks, so an
 * `alter table` that would change nothing still waits for the whole table on every deploy. What
 * is already there is therefore left out, and a deploy that brings no new schema takes no lock.
 * Every statement runs under `LOCK_TIMEOUT_SQL`.
 */
export async function applySchema(db: Db, schema: string): Promise<Applied> {
  const statements = statementsOf(schema)
  const existing = new Set((await db.query(EXISTING_OBJECTS_SQL)).map((row) => String(row.name)))
  const needed = statements.filter((sql) => {
    const made = objectOf(sql)
    return made === null || !existing.has(made)
  })
  const done = existing.has('table schema_steps')
    ? new Set((await db.query('select name from schema_steps')).map((row) => String(row.name)))
    : new Set<string>()
  const steps = schema.includes('schema_steps') ? ONE_TIME_STEPS.filter((step) => !done.has(step.name)) : []
  const work = [...needed, ...steps.map((step) => step.sql)]
  if (work.length > 0) await db.transaction([{ sql: LOCK_TIMEOUT_SQL }, ...work.map((sql) => ({ sql }))])
  return { statements: statements.length, ran: needed.length, steps: steps.map((step) => step.name) }
}

/** Applies schema.sql. */
export async function migrate(db: Db): Promise<Applied> {
  return applySchema(db, await readFile(new URL('./schema.sql', import.meta.url), 'utf8'))
}
