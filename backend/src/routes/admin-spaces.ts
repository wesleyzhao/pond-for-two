import type { Context, Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../auth.js'
import type { Deps } from '../deps.js'
import { dbInt, invalid, notFound, parse, parseBody, uuid } from '../http.js'
import { limits } from '../records/rules.js'

/**
 * The operator's view of the kinds of space (see `limits` in src/records/rules.ts): which spaces
 * are public and which trusted, what each holds against its quota, and how full the pool the
 * public spaces share is. Also the way to change a space's kind, and to count its record bytes
 * again. All behind the admin token, like every /admin route.
 */

/** One row per space, oldest first. Nothing secret: no invite hash, no address key. */
export const ADMIN_SPACES_SQL = `
select s.id, s.name, s.kind, s.origin, s.created_at, s.created_from is not null as made_publicly,
       s.record_bytes, coalesce(m.bytes, 0) as media_bytes
from spaces s
left join (select space_id, sum(size) as bytes from media group by space_id) m on m.space_id = s.id
order by s.created_at, s.id`

/**
 * Counts what every chosen space's live records really hold, and sets `record_bytes` from it. The
 * lock comes first, in its own statement: a sync with mutations takes the same lock before it
 * writes, so while this runs no record of a locked space changes, and the update, a later
 * statement with a later snapshot, counts every write that committed before it. `$1` a space id,
 * or null for all.
 *
 * `$2` false, the default: the counter only ever goes down, to the count if the count is lower.
 * Its drift that matters is upward (code from before the counter, after a rollback, deletes
 * records without taking their bytes off), and records written before the counter existed are
 * the only way it is too low. Taking the lower of the two never refuses a
 * write the space could make before, so a trusted couple with older records keeps writing. `$2`
 * true sets the count exactly, which can raise it: for the operator who means to.
 */
export const RECOUNT_LOCK_SQL = `select id from spaces where ($1::uuid is null or id = $1::uuid) order by id for no key update`
export const RECOUNT_SQL = `
with counted as (
  select s.id, s.record_bytes, coalesce((
    select sum(octet_length(r.value::text) + coalesce(octet_length(r.notify::text), 0))
    from records r where r.space_id = s.id and not r.deleted), 0) as bytes
  from spaces s where $1::uuid is null or s.id = $1::uuid)
update spaces s set record_bytes = case when $2::boolean then c.bytes else least(c.record_bytes, c.bytes) end
from counted c
where s.id = c.id
returning s.id, c.record_bytes as before, c.bytes as counted, s.record_bytes as after`

const KINDS = ['trusted', 'public'] as const
type Kind = (typeof KINDS)[number]

/**
 * Any kind but 'trusted' reads as public, as it does in every quota check (`PUBLIC_KIND_SQL`). The
 * column's check constraint allows only the two, but a value it lets through some other way must
 * neither trust a space nor break this list.
 */
const kindOf = (value: string): Kind => (value === 'trusted' ? 'trusted' : 'public')

const spaceRow = z.object({
  id: z.string(),
  name: z.string(),
  kind: z.string().transform(kindOf),
  origin: z.string(),
  created_at: dbInt,
  made_publicly: z.boolean(),
  record_bytes: dbInt,
  media_bytes: dbInt,
})

const quotasOf = (kind: Kind) =>
  kind === 'public'
    ? { recordBytes: limits.publicRecordBytesPerSpace, mediaBytes: limits.publicMediaBytesPerSpace }
    : { recordBytes: limits.recordBytesPerSpace, mediaBytes: limits.mediaBytesPerSpace }

function spaceView(row: unknown) {
  const space = spaceRow.parse(row)
  return {
    id: space.id,
    name: space.name,
    kind: space.kind,
    /**
     * Who made it: 'app' (POST /v1/spaces), 'operator' (POST /admin/spaces), 'before_kinds' (there
     * before kinds of space; made trusted then), or 'older_code' (made by a deploy from before
     * kinds of space, while this one was migrated: public, as every space it makes now is).
     */
    origin: space.origin,
    /** Made through POST /v1/spaces, whatever its kind is now. */
    madePublicly: space.made_publicly,
    createdAt: space.created_at,
    recordBytes: space.record_bytes,
    mediaBytes: space.media_bytes,
    quota: quotasOf(space.kind),
  }
}

async function listSpaces(deps: Deps) {
  const spaces = (await deps.db.query(ADMIN_SPACES_SQL)).map(spaceView)
  const sum = (of: typeof spaces, field: 'recordBytes' | 'mediaBytes') => of.reduce((total, space) => total + space[field], 0)
  const publicSpaces = spaces.filter((space) => space.kind === 'public')
  return {
    pools: {
      all: {
        spaces: spaces.length,
        recordBytes: sum(spaces, 'recordBytes'),
        recordBytesQuota: limits.recordBytesTotal,
        mediaBytes: sum(spaces, 'mediaBytes'),
        mediaBytesQuota: limits.mediaBytesTotal,
      },
      // What strangers can fill between them. When it is full, no public space can grow, and a
      // real couple among them is helped by marking their space trusted.
      public: {
        spaces: publicSpaces.length,
        recordBytes: sum(publicSpaces, 'recordBytes'),
        recordBytesQuota: limits.recordBytesTotal - limits.recordBytesReserved,
        mediaBytes: sum(publicSpaces, 'mediaBytes'),
        mediaBytesQuota: limits.mediaBytesTotal - limits.mediaBytesReserved,
      },
    },
    spaces,
  }
}

/** The body of POST /admin/recount: `{ "space": "<id>", "exact": true }`, both optional. */
async function recountTarget(c: Context): Promise<{ space: string | null; exact: boolean }> {
  const text = await c.req.text()
  if (text.trim() === '') return { space: null, exact: false }
  let body: unknown
  try {
    body = JSON.parse(text)
  } catch {
    throw invalid('body: must be JSON')
  }
  const parsed = parse(z.object({ space: uuid.optional(), exact: z.boolean().optional() }), body, 'body')
  return { space: parsed.space ?? null, exact: parsed.exact ?? false }
}

const recountRow = z.object({ id: z.string(), before: dbInt, counted: dbInt, after: dbInt })

export function registerAdminSpaceRoutes(app: Hono<AppEnv>, deps: Deps): void {
  app.get('/admin/spaces', async (c) => c.json(await listSpaces(deps), 200, { 'Cache-Control': 'no-store' }))

  app.post('/admin/spaces/:id/kind', async (c) => {
    const id = parse(uuid, c.req.param('id'), 'id')
    const { kind } = await parseBody(c, z.object({ kind: z.enum(KINDS) }))
    const [row] = await deps.db.query('update spaces set kind = $2 where id = $1 returning id', [id, kind])
    if (row === undefined) throw notFound('no such space')
    const space = (await listSpaces(deps)).spaces.find((listed) => listed.id === id)
    return c.json({ space })
  })

  app.post('/admin/recount', async (c) => {
    const { space, exact } = await recountTarget(c)
    const [locked, counted] = await deps.db.transaction([
      { sql: RECOUNT_LOCK_SQL, params: [space] },
      { sql: RECOUNT_SQL, params: [space, exact] },
    ])
    if (space !== null && (locked ?? []).length === 0) throw notFound('no such space')
    return c.json({ spaces: (counted ?? []).map((row) => recountRow.parse(row)) })
  })
}
