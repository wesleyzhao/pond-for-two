import type { Context } from 'hono'
import type { ContentfulStatusCode } from 'hono/utils/http-status'
import { z } from 'zod'
import type { Db } from './db/db.js'
import { PHOTO_KEY_PATTERN } from './google/parser.js'

const HOUR_MS = 60 * 60 * 1000

export type ErrorCode =
  | 'invalid_request'
  | 'invalid_album_url'
  | 'unauthorized'
  | 'forbidden'
  | 'not_member'
  | 'device_required'
  | 'sealed'
  | 'not_found'
  | 'no_route'
  | 'conflict'
  | 'quota'
  | 'too_large'
  | 'unsupported_type'
  | 'rate_limited'
  | 'daily_limit'
  | 'spaces_closed'
  | 'google_unavailable'
  | 'internal'

export class ApiError extends Error {
  constructor(
    readonly status: ContentfulStatusCode,
    readonly code: ErrorCode,
    message: string,
  ) {
    super(message)
  }
}

export const invalid = (message: string) => new ApiError(400, 'invalid_request', message)
export const notFound = (message: string) => new ApiError(404, 'not_found', message)

/** A refusal is never cached: the same request may be fine a moment later. */
export function errorResponse(c: Context, status: ContentfulStatusCode, code: ErrorCode, message: string): Response {
  return c.json({ error: { code, message } }, status, { 'Cache-Control': 'no-store' })
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

/** Swift prints UUIDs in upper case and Postgres in lower case; the API speaks lower case only. */
export const uuid = z
  .string()
  .regex(UUID_PATTERN, 'must be a UUID')
  .transform((id) => id.toLowerCase())

export const photoKey = z.string().regex(PHOTO_KEY_PATTERN, 'must be a photo key')

/**
 * Trimmed text that Postgres keeps exactly as it was sent. The database refuses NUL, and a lone
 * surrogate is stored as U+FFFD, after which a retry of the same write no longer matches it.
 */
export const storedText = (min: number, max: number) =>
  z
    .string()
    .trim()
    .min(min)
    .max(max)
    .refine((text) => text.isWellFormed() && !text.includes('\u0000'), 'must be well-formed text without NUL characters')

/** Database integers arrive as number, string or bigint depending on the driver. */
export const dbInt = z.coerce.number().int()

export function parse<T>(schema: z.ZodType<T>, value: unknown, what: string): T {
  const result = schema.safeParse(value)
  if (result.success) return result.data
  const issue = result.error.issues[0]
  const path = [what, ...(issue?.path ?? [])].join('.')
  throw invalid(`${path}: ${issue?.message ?? 'is invalid'}`)
}

/**
 * Spends `cost` from `bucket`'s budget for the current hour and rejects the request once more
 * than `max` was spent. Rejected requests are counted too.
 */
export async function limitPerHour(
  db: Db,
  now: number,
  bucket: string,
  max: number,
  message: string,
  cost = 1,
): Promise<void> {
  const windowStart = now - (now % HOUR_MS)
  const [counted] = await db.transaction([
    {
      sql: `insert into rate_limits (bucket, window_start, count) values ($1, $2, $3)
            on conflict (bucket, window_start) do update set count = rate_limits.count + excluded.count
            returning count`,
      params: [bucket, windowStart, cost],
    },
    { sql: 'delete from rate_limits where window_start < $1', params: [windowStart] },
  ])
  if (dbInt.parse(counted?.[0]?.count) > max) throw new ApiError(429, 'rate_limited', message)
}

/** At most `max` of something are made under `bucket` in an hour; the next is refused with `message`. */
export interface HourlyMax {
  bucket: string
  max: number
  message: string
}

/**
 * Runs `make`, which makes one of something that each of `limits` allows only so many of in an
 * hour. `make` is handed `take` and calls it at the moment it is about to write, after everything
 * that can fail on what was sent or on Google. So a try that fails there never touches the count,
 * and tries that run at the same time are not turned away for what the others may yet make. What
 * bounds failed tries is a looser `limitPerHour` of their own.
 *
 * `take` is what keeps tries that run at the same time from making more than `max` between them:
 * its statement counts up only while there is room, and a refusal is not counted. What was taken
 * is put back when `make` throws after it. A run that is killed between the two keeps its one
 * until the hour is over.
 *
 * Before `make` runs, a count that is already full refuses the request, so that it does not ask
 * Google for something it could not write anyway.
 */
export async function madePerHour<T>(
  db: Db,
  now: number,
  limits: readonly HourlyMax[],
  make: (take: () => Promise<void>) => Promise<T>,
): Promise<T> {
  const windowStart = now - (now % HOUR_MS)
  const tooMany = ({ message }: HourlyMax) => new ApiError(429, 'rate_limited', message)
  const taken: HourlyMax[] = []
  // Into the hour it was taken from. When that hour is over nothing is owed any more.
  const putBack = async () => {
    for (const { bucket } of taken.splice(0)) {
      await db
        .query('update rate_limits set count = count - 1 where bucket = $1 and window_start = $2 and count > 0', [bucket, windowStart])
        .catch((failure: unknown) => console.error('could not put back what a failed try had taken', failure))
    }
  }
  const take = async () => {
    for (const limit of limits) {
      const counted = await db.query(
        `insert into rate_limits (bucket, window_start, count) values ($1, $2, 1)
         on conflict (bucket, window_start) do update set count = rate_limits.count + 1
           where rate_limits.count < $3
         returning count`,
        [limit.bucket, windowStart, limit.max],
      )
      if (counted.length === 0) {
        await putBack()
        throw tooMany(limit)
      }
      taken.push(limit)
    }
  }

  for (const limit of limits) {
    const [row] = await db.query('select count from rate_limits where bucket = $1 and window_start = $2', [limit.bucket, windowStart])
    if (row !== undefined && dbInt.parse(row.count) >= limit.max) throw tooMany(limit)
  }
  try {
    return await make(take)
  } catch (error) {
    await putBack()
    throw error
  }
}

export async function parseBody<T>(c: Context, schema: z.ZodType<T>): Promise<T> {
  let body: unknown
  try {
    body = await c.req.json()
  } catch {
    throw invalid('body: must be JSON')
  }
  return parse(schema, body, 'body')
}
