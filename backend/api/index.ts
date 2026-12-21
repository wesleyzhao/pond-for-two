import { waitUntil } from '@vercel/functions'
import { handle } from 'hono/vercel'
import { z } from 'zod'
import { buildApp } from '../src/app.js'
import type { Db } from '../src/db/db.js'
import { neonDb } from '../src/db/neon.js'
import type { Deps } from '../src/deps.js'
import { applyLimitsFromEnv } from '../src/env-limits.js'
import { previewDb } from '../src/preview.js'
import { minBuildOf } from '../src/records/rules.js'

const env = z
  .object({
    DATABASE_URL: z.url().optional(),
    PREVIEW_SEED: z.string().optional(),
    ADMIN_TOKEN: z.string().min(24),
    MIN_BUILD: z.string().optional(),
  })
  .parse({
    DATABASE_URL: process.env.DATABASE_URL,
    PREVIEW_SEED: process.env.PREVIEW_SEED,
    ADMIN_TOKEN: process.env.ADMIN_TOKEN,
    MIN_BUILD: process.env.MIN_BUILD,
  })

// Every limit has a default in the code; a variable only changes one (backend/README.md, Limits).
applyLimitsFromEnv(process.env)

const outside: Omit<Deps, 'db'> = {
  fetch: (url, init) => fetch(url, init),
  now: Date.now,
  background: waitUntil,
  adminToken: env.ADMIN_TOKEN,
  minBuild: minBuildOf(env.MIN_BUILD),
  // The app still sends the invite with X-Member. This turns on when it enrolls devices.
  recordsNeedDevice: false,
}

/** The real database whenever there is one; a preview only when it was asked for. */
function database(): Db {
  if (env.DATABASE_URL !== undefined) return neonDb(env.DATABASE_URL)
  if (env.PREVIEW_SEED !== undefined) return previewDb(env.PREVIEW_SEED, outside)
  throw new Error('set DATABASE_URL, or PREVIEW_SEED to preview without a database')
}

const handler = handle(buildApp({ ...outside, db: database(), preview: env.DATABASE_URL === undefined }))

export const GET = handler
export const POST = handler
export const PUT = handler
export const PATCH = handler
export const DELETE = handler
