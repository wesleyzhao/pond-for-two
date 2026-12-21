import type { Hono } from 'hono'
import { z } from 'zod'
import { type AppEnv, requireMember } from '../auth.js'
import type { Deps } from '../deps.js'
import { ApiError, dbInt, limitPerHour, notFound, parse, parseBody, photoKey, storedText, uuid } from '../http.js'

type ReactionKind = 'like' | 'save' | 'comment_like'

interface Member {
  spaceId: string
  memberId: string
}

const MAX_TEXT = 2200
/**
 * What one space may write in an hour, far above what two people tap: it is there so that a
 * space cannot be used to fill the database. A like, a save or a delete costs 1.
 */
const WRITE_BUDGET_PER_HOUR = 3000
/** A comment or a caption stores up to 2,200 characters, so it weighs more than a like. */
const TEXT_WRITE_COST = 10

const commentInput = z.object({ photo: photoKey, text: storedText(1, MAX_TEXT) })
/** `age`: how many milliseconds ago the member typed it, by their own phone's count; absent means just now. */
const captionInput = z.object({ text: storedText(0, MAX_TEXT), age: z.number().nonnegative().optional() })
const sinceParam = z
  .string()
  .regex(/^\d{1,15}$/, 'must be a cursor from an earlier reply')
  .transform(Number)

const reactionChange = z.object({
  kind: z.enum(['like', 'save', 'comment_like']),
  target: z.string(),
  member: z.string(),
  on: z.boolean(),
  at: dbInt,
  seq: dbInt,
})
const commentRow = z.object({
  id: z.string(),
  photo: z.string(),
  member: z.string(),
  text: z.string(),
  at: dbInt,
  deleted: z.boolean(),
  seq: dbInt,
})
const captionRow = z.object({ photo: z.string(), text: z.string(), member: z.string(), at: dbInt, seq: dbInt })
const changes = z.object({
  reactions: z.array(reactionChange),
  comments: z.array(commentRow),
  captions: z.array(captionRow),
})

const COMMENT_COLUMNS = `id, photo_key as photo, member_id as member, body as text, created_at as at, deleted, seq`

function commentView(row: unknown) {
  const { seq: _, ...comment } = commentRow.parse(row)
  return comment
}

/**
 * Sets one reaction and returns when it last changed. Repeating a write changes nothing, not
 * even `seq`, so retries never show up as news on the other phone.
 */
async function setReaction(deps: Deps, who: Member, kind: ReactionKind, target: string, on: boolean): Promise<number> {
  const [row] = await deps.db.query(
    `insert into reactions (space_id, member_id, target, kind, active, seq, updated_at)
     values ($1, $2, $3, $4, $5, nextval('social_seq'), $6)
     on conflict (space_id, member_id, target, kind) do update set
       seq = case when reactions.active = excluded.active then reactions.seq else excluded.seq end,
       updated_at = case when reactions.active = excluded.active then reactions.updated_at else excluded.updated_at end,
       active = excluded.active
     returning updated_at`,
    [who.spaceId, who.memberId, target, kind, on, deps.now()],
  )
  return dbInt.parse(row?.updated_at)
}

async function findComment(deps: Deps, spaceId: string, id: string) {
  const [row] = await deps.db.query(`select ${COMMENT_COLUMNS} from comments where space_id = $1 and id = $2`, [
    spaceId,
    id,
  ])
  return row ? commentRow.parse(row) : null
}

export function registerSocialRoutes(app: Hono<AppEnv>, deps: Deps): void {
  const spend = (who: Member, cost = 1) =>
    limitPerHour(deps.db, deps.now(), `writes:${who.spaceId}`, WRITE_BUDGET_PER_HOUR, 'too many changes, try again in an hour', cost)

  app.get('/v1/social', async (c) => {
    const who = requireMember(c)
    const since = parse(sinceParam, c.req.query('since') ?? '0', 'since')
    // One statement, so all three lists come from the same snapshot and the cursor cannot skip
    // a row that committed between them.
    const [row] = await deps.db.query(
      `select
         coalesce((select json_agg(json_build_object(
             'kind', kind, 'target', target, 'member', member_id, 'on', active, 'at', updated_at, 'seq', seq) order by seq)
           from reactions
           where space_id = $1 and seq > $2 and (kind <> 'save' or member_id = $3)), '[]'::json) as reactions,
         coalesce((select json_agg(json_build_object(
             'id', id, 'photo', photo_key, 'member', member_id, 'text', body, 'at', created_at,
             'deleted', deleted, 'seq', seq) order by seq)
           from comments where space_id = $1 and seq > $2), '[]'::json) as comments,
         coalesce((select json_agg(json_build_object(
             'photo', photo_key, 'text', body, 'member', member_id, 'at', updated_at, 'seq', seq) order by seq)
           from captions where space_id = $1 and seq > $2), '[]'::json) as captions`,
      [who.spaceId, since, who.memberId],
    )
    const { reactions, comments, captions } = changes.parse(row)
    const of = (kind: ReactionKind) => reactions.filter((r) => r.kind === kind)
    return c.json({
      cursor: [...reactions, ...comments, ...captions].reduce((max, change) => Math.max(max, change.seq), since),
      likes: of('like').map((r) => ({ photo: r.target, member: r.member, on: r.on, at: r.at })),
      saves: of('save').map((r) => ({ photo: r.target, on: r.on, at: r.at })),
      comments: comments.map(({ seq: _, ...comment }) => comment),
      commentLikes: of('comment_like').map((r) => ({ comment: r.target, member: r.member, on: r.on })),
      captions: captions.map(({ seq: _, ...caption }) => caption),
    })
  })

  for (const [method, on] of [['PUT', true], ['DELETE', false]] as const) {
    app.on(method, '/v1/likes/:photoKey', async (c) => {
      const who = requireMember(c)
      const photo = parse(photoKey, c.req.param('photoKey'), 'photoKey')
      await spend(who)
      const at = await setReaction(deps, who, 'like', photo, on)
      return c.json({ photo, member: who.memberId, on, at })
    })

    app.on(method, '/v1/saves/:photoKey', async (c) => {
      const who = requireMember(c)
      const photo = parse(photoKey, c.req.param('photoKey'), 'photoKey')
      await spend(who)
      const at = await setReaction(deps, who, 'save', photo, on)
      return c.json({ photo, on, at })
    })

    app.on(method, '/v1/comments/:id/like', async (c) => {
      const who = requireMember(c)
      const comment = parse(uuid, c.req.param('id'), 'id')
      await spend(who)
      if ((await findComment(deps, who.spaceId, comment)) === null) throw notFound('no such comment')
      await setReaction(deps, who, 'comment_like', comment, on)
      return c.json({ comment, member: who.memberId, on })
    })
  }

  app.put('/v1/comments/:id', async (c) => {
    const who = requireMember(c)
    const id = parse(uuid, c.req.param('id'), 'id')
    const input = await parseBody(c, commentInput)
    await spend(who, TEXT_WRITE_COST)
    const [created] = await deps.db.query(
      `insert into comments (space_id, id, member_id, photo_key, body, created_at, seq)
       values ($1, $2, $3, $4, $5, $6, nextval('social_seq'))
       on conflict (space_id, id) do nothing
       returning ${COMMENT_COLUMNS}`,
      [who.spaceId, id, who.memberId, input.photo, input.text, deps.now()],
    )
    if (created) return c.json(commentView(created), 201)

    // The id is taken. A retry of the same write gets the comment back, also when it has been
    // deleted since; anything else would be a second comment under one id.
    const existing = await findComment(deps, who.spaceId, id)
    const sameWrite =
      existing?.member === who.memberId &&
      (existing.deleted || (existing.photo === input.photo && existing.text === input.text))
    if (!existing || !sameWrite) throw new ApiError(409, 'conflict', 'this comment id is already in use')
    return c.json(commentView(existing))
  })

  app.delete('/v1/comments/:id', async (c) => {
    const who = requireMember(c)
    const id = parse(uuid, c.req.param('id'), 'id')
    await spend(who)
    const [deleted] = await deps.db.query(
      `update comments set deleted = true, body = '', seq = nextval('social_seq')
       where space_id = $1 and id = $2 and member_id = $3 and not deleted
       returning ${COMMENT_COLUMNS}`,
      [who.spaceId, id, who.memberId],
    )
    if (deleted) return c.json(commentView(deleted))

    const existing = await findComment(deps, who.spaceId, id)
    if (!existing) throw notFound('no such comment')
    if (existing.member !== who.memberId) throw new ApiError(403, 'forbidden', 'only the author can delete a comment')
    return c.json(commentView(existing))
  })

  app.put('/v1/captions/:photoKey', async (c) => {
    const who = requireMember(c)
    const photo = parse(photoKey, c.req.param('photoKey'), 'photoKey')
    const { text, age = 0 } = await parseBody(c, captionInput)
    await spend(who, TEXT_WRITE_COST)
    const now = deps.now()
    // A caption carries the moment it was typed. One that only arrives now (kept in an outbox,
    // or sent again after a lost reply) must not replace what the other member wrote after it.
    // A member's own later write always lands.
    const [row] = await deps.db.query(
      `insert into captions (space_id, photo_key, body, member_id, seq, updated_at)
       values ($1, $2, $3, $4, nextval('social_seq'), $5)
       on conflict (space_id, photo_key) do update set
         seq = case when captions.body = excluded.body then captions.seq else excluded.seq end,
         updated_at = case when captions.body = excluded.body then captions.updated_at else excluded.updated_at end,
         member_id = case when captions.body = excluded.body then captions.member_id else excluded.member_id end,
         body = excluded.body
       where captions.body = excluded.body
          or captions.member_id = excluded.member_id
          or captions.updated_at <= excluded.updated_at
       returning photo_key as photo, body as text, member_id as member, updated_at as at, seq`,
      [who.spaceId, photo, text, who.memberId, now - Math.round(Math.min(age, now))],
    )
    // Not a silent 200: the app would take that as its caption having been stored.
    if (!row) throw new ApiError(409, 'conflict', 'a newer caption is already there')
    const { seq: _, ...caption } = captionRow.parse(row)
    return c.json(caption)
  })
}
