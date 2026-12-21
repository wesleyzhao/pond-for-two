/**
 * Applies src/db/schema.sql to the database in DATABASE_URL and prints how many statements ran.
 *
 *   DATABASE_URL='postgresql://…' npm run migrate
 *
 * The production build on Vercel runs this (the build command in vercel.json), so a deploy never
 * waits for someone to remember a step. Other builds do not run it: a preview must never touch
 * the database. The schema only ever adds, so the code that is still live keeps working while
 * the new code is being built.
 */
import { migrate } from '../src/db/migrate.js'
import { neonDb } from '../src/db/neon.js'

const url = process.env.DATABASE_URL
if (url === undefined || url === '') {
  console.error('migrate: DATABASE_URL is not set, so there is no database to migrate')
  process.exit(1)
}

try {
  const { statements, ran, steps } = await migrate(neonDb(url))
  console.log(`migrate: ${ran} of ${statements} statements applied, the rest were in place`)
  for (const step of steps) console.log(`migrate: one-time step ${step} ran`)
} catch (error) {
  // The driver quotes the connection string in some of its messages, and a build log is no
  // place for a password.
  const message = (error instanceof Error ? error.message : String(error)).replaceAll(url, '<DATABASE_URL>')
  console.error(`migrate: failed: ${message}`)
  process.exit(1)
}
