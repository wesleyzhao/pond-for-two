import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import type { Context, MiddlewareHandler } from 'hono'
import { z } from 'zod'
import type { Deps } from './deps.js'
import { ApiError, dbInt, uuid } from './http.js'

export interface Caller {
  spaceId: string
  /** `null` only while the app is still asking who is holding the phone. */
  memberId: string | null
  /** The enrolled device whose token was sent; `null` when the invite was. */
  deviceId: string | null
}

export type AppEnv = { Variables: { caller: Caller } }

function sha256(value: string): Buffer {
  return createHash('sha256').update(value).digest()
}

/** Compares digests, so neither length nor content of the secret shows in the timing. */
function secretMatches(candidate: string, expectedHash: Buffer): boolean {
  return timingSafeEqual(sha256(candidate), expectedHash)
}

export interface Invite {
  /** What the app is given: `<spaceId>.<secret>`. */
  invite: string
  /** What the database keeps. */
  secretHash: string
}

export function inviteFor(spaceId: string, secret: string): Invite {
  return { invite: `${spaceId}.${secret}`, secretHash: sha256(secret).toString('hex') }
}

export function createInvite(spaceId: string): Invite {
  return inviteFor(spaceId, randomBytes(32).toString('base64url'))
}

export interface DeviceToken {
  /** What the device is given, once: `<spaceId>.<deviceId>.<secret>`. */
  token: string
  /** What the database keeps. */
  secretHash: string
}

export function createDeviceToken(spaceId: string, deviceId: string): DeviceToken {
  const secret = randomBytes(32).toString('base64url')
  return { token: `${spaceId}.${deviceId}.${secret}`, secretHash: sha256(secret).toString('hex') }
}

function bearerToken(c: Context): string | null {
  return /^Bearer (\S+)$/.exec(c.req.header('authorization') ?? '')?.[1] ?? null
}

const unauthorized = () => new ApiError(401, 'unauthorized', 'missing or invalid invite or device token')
const NO_SPACE_HASH = Buffer.alloc(32)
/** A device's `seen_at` is refreshed at most this often, so a busy phone costs one write an hour. */
const SEEN_EVERY_MS = 60 * 60 * 1000

const spaceRow = z.object({ secret_hash: z.string(), is_member: z.boolean() })
const deviceRow = z.object({ secret_hash: z.string(), member_id: z.string(), seen_at: dbInt })

/** The invite form: the space's secret, and whichever member `X-Member` claims. */
async function inviteCaller(deps: Deps, c: Context, spaceId: string, secret: string): Promise<Caller> {
  // An X-Member that is not even a UUID is looked up as "nobody" and fails the membership check.
  const memberHeader = c.req.header('x-member')
  const memberId = uuid.safeParse(memberHeader).data ?? null

  const [row] = await deps.db.query(
    `select s.secret_hash,
            exists (select 1 from members m where m.space_id = s.id and m.id = $2) as is_member
     from spaces s where s.id = $1`,
    [spaceId, memberId],
  )
  const space = row && spaceRow.parse(row)
  const matches = secretMatches(secret, space ? Buffer.from(space.secret_hash, 'hex') : NO_SPACE_HASH)
  if (!space || !matches) throw unauthorized()
  if (memberHeader !== undefined && !space.is_member) {
    // A code of its own: the request may be fine, and the app asks again who holds the phone.
    throw new ApiError(403, 'not_member', 'X-Member is not a member of this space')
  }
  return { spaceId, memberId, deviceId: null }
}

/**
 * The device form: the member comes from the device's row, so X-Member is not read at all. A
 * removed device has no row and is answered like a token that was never issued.
 */
async function deviceCaller(deps: Deps, spaceId: string, deviceId: string, secret: string): Promise<Caller> {
  const [row] = await deps.db.query('select secret_hash, member_id, seen_at from devices where space_id = $1 and id = $2', [
    spaceId,
    deviceId,
  ])
  const device = row && deviceRow.parse(row)
  const matches = secretMatches(secret, device ? Buffer.from(device.secret_hash, 'hex') : NO_SPACE_HASH)
  if (!device || !matches) throw unauthorized()

  const now = deps.now()
  if (device.seen_at < now - SEEN_EVERY_MS) {
    await deps.db.query('update devices set seen_at = $3 where space_id = $1 and id = $2 and seen_at < $3', [spaceId, deviceId, now])
  }
  return { spaceId, memberId: device.member_id, deviceId }
}

/**
 * Resolves `Authorization: Bearer <spaceId>.<secret>` with `X-Member`, or
 * `Bearer <spaceId>.<deviceId>.<secret>`, into a caller. Everything after this middleware is
 * scoped to `caller.spaceId`, which is what keeps spaces apart.
 */
export function spaceAuth(deps: Deps): MiddlewareHandler<AppEnv> {
  return async (c, next) => {
    const parts = (bearerToken(c) ?? '').split('.')
    const spaceId = uuid.safeParse(parts[0])
    const secret = parts.at(-1)
    if (!spaceId.success || !secret) throw unauthorized()

    if (parts.length === 2) {
      c.set('caller', await inviteCaller(deps, c, spaceId.data, secret))
    } else {
      const deviceId = uuid.safeParse(parts[1])
      if (parts.length !== 3 || !deviceId.success) throw unauthorized()
      c.set('caller', await deviceCaller(deps, spaceId.data, deviceId.data, secret))
    }
    await next()
  }
}

export function requireMember(c: Context<AppEnv>): { spaceId: string; memberId: string } {
  const { spaceId, memberId } = c.get('caller')
  if (memberId === null) throw new ApiError(403, 'forbidden', 'X-Member header is required')
  return { spaceId, memberId }
}

export interface DeviceCaller {
  spaceId: string
  memberId: string
  deviceId: string
}

/** For the routes that only a device token opens. */
export function requireDevice(c: Context<AppEnv>): DeviceCaller {
  const { spaceId, memberId, deviceId } = c.get('caller')
  if (deviceId === null || memberId === null) {
    throw new ApiError(403, 'device_required', 'this route needs a device token: enroll with POST /v1/devices')
  }
  return { spaceId, memberId, deviceId }
}

/**
 * Who is writing a record: the member and the device. The invite form has no device and is the
 * writer with device `''`. Once `recordsNeedDevice` is on, the invite form is refused before the
 * member is looked at, so it gets the same answer with or without X-Member.
 */
export function requireWriter(c: Context<AppEnv>, deps: Deps): DeviceCaller {
  if (deps.recordsNeedDevice) return requireDevice(c)
  return { ...requireMember(c), deviceId: c.get('caller').deviceId ?? '' }
}

export function adminAuth(deps: Deps): MiddlewareHandler {
  const expected = sha256(deps.adminToken)
  return async (c, next) => {
    const token = bearerToken(c)
    if (token === null || !secretMatches(token, expected)) {
      throw new ApiError(401, 'unauthorized', 'missing or invalid admin token')
    }
    await next()
  }
}
