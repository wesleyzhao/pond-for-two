/**
 * Runs the API on localhost with an embedded Postgres in a fresh temp directory.
 *
 *   npm run dev                  real Google Photos
 *   FAKE_GOOGLE=1 npm run dev    a synthetic album instead; its share link is printed
 *
 * PORT (default 8787) and ADMIN_TOKEN (default "dev-admin-token") can be set in the environment,
 * and so can MIN_BUILD, and RECORDS_NEED_DEVICE=1 to refuse the invite on records and media,
 * and every limit of src/env-limits.ts.
 */
import { mkdtemp } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { PGlite } from '@electric-sql/pglite'
import { serve } from '@hono/node-server'
import { buildApp } from '../src/app.js'
import { migrate } from '../src/db/migrate.js'
import { pgliteDb } from '../src/db/pglite.js'
import { applyLimitsFromEnv } from '../src/env-limits.js'
import type { FetchLike } from '../src/google/client.js'
import { minBuildOf } from '../src/records/rules.js'
import { FakeGoogle, fakeAlbum } from '../test/support/fake-google.js'

applyLimitsFromEnv(process.env)
const port = Number(process.env.PORT ?? 8787)
const adminToken = process.env.ADMIN_TOKEN ?? 'dev-admin-token'

const dataDir = await mkdtemp(join(tmpdir(), 'pond-dev-'))
const db = pgliteDb(new PGlite(dataDir))
await migrate(db)

let fetchGoogle: FetchLike = (url, init) => fetch(url, init)
if (process.env.FAKE_GOOGLE === '1') {
  const google = new FakeGoogle()
  fetchGoogle = google.fetch
  console.log(`synthetic album: ${google.add(fakeAlbum('Synthetic Ducks', 420))}`)
}

const app = buildApp({
  db,
  fetch: fetchGoogle,
  now: Date.now,
  // A local process stays alive, so background work needs no keeping.
  background: () => {},
  adminToken,
  minBuild: minBuildOf(process.env.MIN_BUILD),
  recordsNeedDevice: process.env.RECORDS_NEED_DEVICE === '1',
})

serve({ fetch: app.fetch, port }, () => {
  console.log(`Pond API on http://localhost:${port} (database in ${dataDir}, admin token "${adminToken}")`)
})
