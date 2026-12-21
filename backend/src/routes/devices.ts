import { randomUUID } from 'node:crypto'
import type { Hono } from 'hono'
import { z } from 'zod'
import { type AppEnv, createDeviceToken, requireDevice } from '../auth.js'
import type { Deps } from '../deps.js'
import { ApiError, dbInt, limitPerHour, parse, parseBody, storedText, uuid } from '../http.js'
import { limits, wireInteger } from '../records/rules.js'

const DEVICE_COLUMNS = 'id, member_id, name, platform, build, created_at, seen_at'

/**
 * Enrolls a device for a member of the space; no row comes back when `$3` is not one. `$1` new
 * device id, `$2` space id, `$3` member, `$4` SHA-256 of the secret in hex, `$5` name, `$6`
 * platform, `$7` build, `$8` now.
 */
export const DEVICE_ENROLL_SQL = `
insert into devices (id, space_id, member_id, secret_hash, name, platform, build, created_at, seen_at)
select $1, $2, m.id, $4, $5, $6, $7, $8, $8 from members m where m.space_id = $2 and m.id = $3
returning ${DEVICE_COLUMNS}`

/**
 * Keeps the most recently seen devices of a space and removes the rest. Enrolling is never
 * refused for being one too many: a couple locked out by old rows would have no way back in.
 * `$1` space id.
 */
export const deviceEvictSql = () => `
delete from devices where space_id = $1 and id in (
  select id from devices where space_id = $1 order by seen_at desc, created_at desc, id offset ${limits.devicesPerSpace})`

const name = storedText(1, 60)
/** Listed in the order the contract checks them; the first field that is wrong is the one reported. */
const enrollInput = z.object({
  member: uuid,
  name,
  platform: z.string().regex(/^[a-z0-9-]{1,20}$/, 'must be 1-20 lower-case letters, digits or hyphens'),
  build: wireInteger.default(0),
})
const patchInput = z
  .object({
    name: name.optional(),
    build: wireInteger.optional(),
    /** `null` takes the token away. Nothing reads it yet: push comes later. */
    pushToken: z
      .string()
      .regex(/^[\x21-\x7e]{1,200}$/, 'must be 1-200 printable characters without spaces')
      .nullable()
      .optional(),
  })
  .refine((patch) => Object.values(patch).some((field) => field !== undefined), 'must change at least one of name, build, pushToken')

const deviceRow = z.object({
  id: z.string(),
  member_id: z.string(),
  name: z.string(),
  platform: z.string(),
  build: dbInt,
  created_at: dbInt,
  seen_at: dbInt,
})

/** The eight fields a device is described by. The secret and the push token never leave the server. */
function deviceView(row: unknown, currentId: string) {
  const device = deviceRow.parse(row)
  return {
    id: device.id,
    member: device.member_id,
    name: device.name,
    platform: device.platform,
    build: device.build,
    createdAt: device.created_at,
    seenAt: device.seen_at,
    current: device.id === currentId,
  }
}

export function registerDeviceRoutes(app: Hono<AppEnv>, deps: Deps): void {
  // The one device route the invite opens: a phone that has no token yet asks for one here. A
  // token cannot make more tokens.
  app.post('/v1/devices', async (c) => {
    const { spaceId, deviceId } = c.get('caller')
    if (deviceId !== null) throw new ApiError(403, 'forbidden', 'enrolling a device needs the invite, not a device token')
    const input = await parseBody(c, enrollInput)
    const now = deps.now()
    await limitPerHour(deps.db, now, `enroll:${spaceId}`, limits.enrollmentsPerHour, 'too many devices enrolled, try again in an hour')

    const id = randomUUID()
    const { token, secretHash } = createDeviceToken(spaceId, id)
    const [enrolled] = await deps.db.transaction([
      { sql: DEVICE_ENROLL_SQL, params: [id, spaceId, input.member, secretHash, input.name, input.platform, input.build, now] },
      { sql: deviceEvictSql(), params: [spaceId] },
    ])
    if (enrolled?.[0] === undefined) throw new ApiError(403, 'not_member', 'member is not a member of this space')
    // The token is shown this once; only its hash is stored.
    return c.json({ device: deviceView(enrolled[0], id), token }, 201)
  })

  app.get('/v1/devices', async (c) => {
    const { spaceId, deviceId } = requireDevice(c)
    const rows = await deps.db.query(`select ${DEVICE_COLUMNS} from devices where space_id = $1 order by created_at, id`, [spaceId])
    return c.json({ devices: rows.map((row) => deviceView(row, deviceId)) })
  })

  app.patch('/v1/devices/me', async (c) => {
    const { spaceId, deviceId } = requireDevice(c)
    const patch = await parseBody(c, patchInput)
    const [row] = await deps.db.query(
      `update devices set
         name = coalesce($3, name),
         build = coalesce($4::bigint, build),
         push_token = case when $5::boolean then $6 else push_token end,
         seen_at = $7
       where space_id = $1 and id = $2
       returning ${DEVICE_COLUMNS}`,
      [spaceId, deviceId, patch.name ?? null, patch.build ?? null, patch.pushToken !== undefined, patch.pushToken ?? null, deps.now()],
    )
    // Removed by the other phone between the credential check and here.
    if (row === undefined) throw new ApiError(401, 'unauthorized', 'this device was removed')
    return c.json({ device: deviceView(row, deviceId) })
  })

  // Either member's device may remove any device of the space, its own included: that is how a
  // lost phone is signed out.
  app.delete('/v1/devices/:id', async (c) => {
    const { spaceId } = requireDevice(c)
    const id = parse(uuid, c.req.param('id'), 'id')
    await deps.db.query('delete from devices where space_id = $1 and id = $2', [spaceId, id])
    return c.body(null, 204)
  })
}
