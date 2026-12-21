import { randomUUID } from 'node:crypto'
import { beforeAll, beforeEach, describe, expect, it } from 'vitest'
import { type Harness, type MemberCall, type TestSpace, createHarness } from './support/harness.js'

interface Social {
  cursor: number
  likes: { photo: string; member: string; on: boolean; at: number }[]
  saves: { photo: string; on: boolean; at: number }[]
  comments: { id: string; photo: string; member: string; text: string; at: number; deleted: boolean }[]
  commentLikes: { comment: string; member: string; on: boolean }[]
  captions: { photo: string; text: string; member: string; at: number }[]
}

let h: Harness
let space: TestSpace
let theo: string
let iris: string

beforeAll(async () => {
  h = await createHarness()
})

beforeEach(async () => {
  space = await h.createSpace()
  ;[theo, iris] = space.memberIds as [string, string]
})

async function social(as: MemberCall, since = 0): Promise<Social> {
  const response = await as('GET', `/v1/social?since=${since}`)
  expect(response.status).toBe(200)
  return (await response.json()) as Social
}

async function ok(response: Promise<Response>): Promise<any> {
  const settled = await response
  expect(settled.status, await settled.clone().text()).toBeLessThan(300)
  return settled.json()
}

async function errorOf(response: Promise<Response>): Promise<[number, string]> {
  const settled = await response
  const body = (await settled.json()) as { error: { code: string; message: string } }
  expect(body.error.message).toEqual(expect.any(String))
  return [settled.status, body.error.code]
}

const comment = (as: MemberCall, id: string, photo: string, text: string) =>
  as('PUT', `/v1/comments/${id}`, { body: { photo, text } })

describe('GET /v1/social', () => {
  it('starts empty', async () => {
    expect(await social(space.theo)).toEqual({ cursor: 0, likes: [], saves: [], comments: [], commentLikes: [], captions: [] })
  })

  it('returns only what changed after the cursor, and the cursor never moves backwards', async () => {
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    const first = await social(space.iris)
    expect(first.likes.map((like) => like.photo)).toEqual(['photo-a'])
    expect(first.cursor).toBeGreaterThan(0)

    expect(await social(space.iris, first.cursor)).toMatchObject({ cursor: first.cursor, likes: [] })

    await ok(comment(space.theo, randomUUID(), 'photo-a', 'quack'))
    await ok(space.iris('PUT', '/v1/captions/photo-b', { body: { text: 'pond day' } }))
    const second = await social(space.iris, first.cursor)
    expect(second.likes).toEqual([])
    expect(second.comments.map((c) => c.text)).toEqual(['quack'])
    expect(second.captions.map((c) => c.text)).toEqual(['pond day'])
    expect(second.cursor).toBeGreaterThan(first.cursor)

    expect((await social(space.iris, second.cursor + 1000)).cursor).toBe(second.cursor + 1000)
  })

  it('treats a missing cursor as a full pull', async () => {
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    const response = await space.theo('GET', '/v1/social')
    expect(((await response.json()) as Social).likes).toHaveLength(1)
  })

  it.each(['-1', 'abc', '1.5', ''])('rejects the cursor %j', async (since) => {
    expect(await errorOf(space.theo('GET', `/v1/social?since=${since}`))).toEqual([400, 'invalid_request'])
  })
})

describe('likes', () => {
  it('are shared between the members', async () => {
    h.clock.now += 1000
    const written = await ok(space.theo('PUT', '/v1/likes/photo-a'))
    expect(written).toEqual({ photo: 'photo-a', member: theo, on: true, at: h.clock.now })

    expect((await social(space.iris)).likes).toEqual([written])
    expect((await social(space.theo)).likes).toEqual([written])
  })

  it('are per member', async () => {
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    await ok(space.iris('PUT', '/v1/likes/photo-a'))
    await ok(space.theo('DELETE', '/v1/likes/photo-a'))

    const { likes } = await social(space.iris)
    expect(likes.map((like) => [like.member, like.on]).sort()).toEqual([[theo, false], [iris, true]].sort())
  })

  it('do not change when the same write is repeated', async () => {
    const first = await ok(space.theo('PUT', '/v1/likes/photo-a'))
    const { cursor } = await social(space.theo)
    h.clock.now += 5000

    const repeated = await ok(space.theo('PUT', '/v1/likes/photo-a'))

    expect(repeated).toEqual(first)
    expect(await social(space.iris, cursor)).toMatchObject({ cursor, likes: [] })
  })

  it('leave a tombstone when removed, so the other phone hears about it', async () => {
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    const { cursor } = await social(space.iris)
    h.clock.now += 1000

    expect(await ok(space.theo('DELETE', '/v1/likes/photo-a'))).toEqual({ photo: 'photo-a', member: theo, on: false, at: h.clock.now })

    const after = await social(space.iris, cursor)
    expect(after.likes).toEqual([{ photo: 'photo-a', member: theo, on: false, at: h.clock.now }])
    expect(after.cursor).toBeGreaterThan(cursor)

    const removedAgain = await ok(space.theo('DELETE', '/v1/likes/photo-a'))
    expect(removedAgain.on).toBe(false)
    expect((await social(space.iris, after.cursor)).likes).toEqual([])
  })

  it('can be removed before they were ever set', async () => {
    expect(await ok(space.theo('DELETE', '/v1/likes/never-liked'))).toMatchObject({ on: false })
  })

  it.each(['has space', 'semi;colon', 'x'.repeat(129), 'ünïcode'])('reject the photo key %j', async (key) => {
    expect(await errorOf(space.theo('PUT', `/v1/likes/${encodeURIComponent(key)}`))).toEqual([400, 'invalid_request'])
  })

  it('accept the longest photo key', async () => {
    await ok(space.theo('PUT', `/v1/likes/${'k'.repeat(128)}`))
  })
})

describe('saves', () => {
  it('are visible only to the member who saved', async () => {
    h.clock.now += 1000
    expect(await ok(space.theo('PUT', '/v1/saves/photo-a'))).toEqual({ photo: 'photo-a', on: true, at: h.clock.now })

    expect((await social(space.theo)).saves).toEqual([{ photo: 'photo-a', on: true, at: h.clock.now }])
    const hers = await social(space.iris)
    expect(hers.saves).toEqual([])
    expect(hers.cursor).toBe(0)
  })

  it('are separate from likes on the same photo', async () => {
    await ok(space.theo('PUT', '/v1/saves/photo-a'))
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    await ok(space.theo('DELETE', '/v1/saves/photo-a'))

    const mine = await social(space.theo)
    expect(mine.saves).toMatchObject([{ photo: 'photo-a', on: false }])
    expect(mine.likes).toMatchObject([{ photo: 'photo-a', on: true }])
  })
})

describe('comments', () => {
  it('are created under a client id and seen by both', async () => {
    const id = randomUUID()
    h.clock.now += 1000
    const response = await comment(space.theo, id, 'photo-a', '  best pond ever \n')

    expect(response.status).toBe(201)
    const created = await response.json()
    expect(created).toEqual({ id, photo: 'photo-a', member: theo, text: 'best pond ever', at: h.clock.now, deleted: false })
    expect((await social(space.iris)).comments).toEqual([created])
  })

  it('accept an upper-case UUID from Swift and answer in lower case', async () => {
    const id = randomUUID()
    const created = await ok(comment(space.theo, id.toUpperCase(), 'photo-a', 'hi'))
    expect(created.id).toBe(id)
    await ok(space.iris('PUT', `/v1/comments/${id.toUpperCase()}/like`))
  })

  it('return the same comment when the write is retried', async () => {
    const id = randomUUID()
    const created = await ok(comment(space.theo, id, 'photo-a', 'once'))
    const { cursor } = await social(space.iris)
    h.clock.now += 5000

    const retried = await comment(space.theo, id, 'photo-a', 'once')

    expect(retried.status).toBe(200)
    expect(await retried.json()).toEqual(created)
    expect((await social(space.iris, cursor)).comments).toEqual([])
  })

  it('refuse a second comment under a used id', async () => {
    const id = randomUUID()
    await ok(comment(space.theo, id, 'photo-a', 'mine'))

    expect(await errorOf(comment(space.theo, id, 'photo-a', 'edited'))).toEqual([409, 'conflict'])
    expect(await errorOf(comment(space.theo, id, 'photo-b', 'mine'))).toEqual([409, 'conflict'])
    expect(await errorOf(comment(space.iris, id, 'photo-a', 'mine'))).toEqual([409, 'conflict'])
    expect((await social(space.iris)).comments.map((c) => [c.member, c.text])).toEqual([[theo, 'mine']])
  })

  it('can only be deleted by their author', async () => {
    const id = randomUUID()
    await ok(comment(space.theo, id, 'photo-a', 'mine'))

    expect(await errorOf(space.iris('DELETE', `/v1/comments/${id}`))).toEqual([403, 'forbidden'])
    expect((await social(space.theo)).comments).toMatchObject([{ id, deleted: false, text: 'mine' }])
  })

  it('leave a tombstone without the text when deleted', async () => {
    const id = randomUUID()
    const created = await ok(comment(space.theo, id, 'photo-a', 'regret'))
    const { cursor } = await social(space.iris)

    const tombstone = { ...created, text: '', deleted: true }
    expect(await ok(space.theo('DELETE', `/v1/comments/${id}`))).toEqual(tombstone)

    const after = await social(space.iris, cursor)
    expect(after.comments).toEqual([tombstone])

    expect(await ok(space.theo('DELETE', `/v1/comments/${id}`))).toEqual(tombstone)
    expect((await social(space.iris, after.cursor)).comments).toEqual([])
  })

  it('stay deleted when the original write arrives again', async () => {
    const id = randomUUID()
    await ok(comment(space.theo, id, 'photo-a', 'regret'))
    await ok(space.theo('DELETE', `/v1/comments/${id}`))

    expect(await ok(comment(space.theo, id, 'photo-a', 'regret'))).toMatchObject({ id, deleted: true, text: '' })
  })

  it('answer 404 when deleting one that does not exist', async () => {
    expect(await errorOf(space.theo('DELETE', `/v1/comments/${randomUUID()}`))).toEqual([404, 'not_found'])
  })

  it.each([
    ['an empty text', { photo: 'photo-a', text: '   ' }],
    ['a text over 2200 characters', { photo: 'photo-a', text: 'x'.repeat(2201) }],
    ['a missing text', { photo: 'photo-a' }],
    ['a bad photo key', { photo: 'photo a', text: 'hi' }],
    ['a missing photo', { text: 'hi' }],
    ['a NUL character, which Postgres cannot store', { photo: 'photo-a', text: 'a\u0000b' }],
    ['half an emoji, which Postgres would store as another character', { photo: 'photo-a', text: 'hi \ud83e' }],
  ])('reject %s', async (_, body) => {
    expect(await errorOf(space.theo('PUT', `/v1/comments/${randomUUID()}`, { body }))).toEqual([400, 'invalid_request'])
  })

  it('return the same comment on a retry when the text has emoji and combining marks', async () => {
    const id = randomUUID()
    const text = 'quack \u{1F986}\u200D\u{1F4A6} e\u0301 \u{1F468}\u200D\u{1F469}\u200D\u{1F467}'
    const created = await ok(comment(space.theo, id, 'photo-a', text))

    expect(created.text).toBe(text)
    expect((await comment(space.theo, id, 'photo-a', text)).status).toBe(200)
  })

  it('accept exactly 2200 characters after trimming', async () => {
    const created = await ok(comment(space.theo, randomUUID(), 'photo-a', ` ${'x'.repeat(2200)} `))
    expect(created.text).toHaveLength(2200)
  })

  it('reject an id that is not a UUID and a body that is not JSON', async () => {
    expect(await errorOf(comment(space.theo, 'comment-1', 'photo-a', 'hi'))).toEqual([400, 'invalid_request'])
    const notJson = space.theo('PUT', `/v1/comments/${randomUUID()}`, { headers: { 'content-type': 'application/json' } })
    expect(await errorOf(notJson)).toEqual([400, 'invalid_request'])
  })
})

describe('comment likes', () => {
  it('are shared, idempotent and removable', async () => {
    const id = randomUUID()
    await ok(comment(space.theo, id, 'photo-a', 'like me'))

    expect(await ok(space.iris('PUT', `/v1/comments/${id}/like`))).toEqual({ comment: id, member: iris, on: true })
    const liked = await social(space.theo)
    expect(liked.commentLikes).toEqual([{ comment: id, member: iris, on: true }])

    await ok(space.iris('PUT', `/v1/comments/${id}/like`))
    expect((await social(space.theo, liked.cursor)).commentLikes).toEqual([])

    await ok(space.iris('DELETE', `/v1/comments/${id}/like`))
    expect((await social(space.theo, liked.cursor)).commentLikes).toEqual([{ comment: id, member: iris, on: false }])
  })

  it('need an existing comment', async () => {
    expect(await errorOf(space.theo('PUT', `/v1/comments/${randomUUID()}/like`))).toEqual([404, 'not_found'])
    expect(await errorOf(space.theo('DELETE', `/v1/comments/${randomUUID()}/like`))).toEqual([404, 'not_found'])
  })

  it('do not show up as photo likes', async () => {
    const id = randomUUID()
    await ok(comment(space.theo, id, 'photo-a', 'like me'))
    await ok(space.iris('PUT', `/v1/comments/${id}/like`))
    expect((await social(space.theo)).likes).toEqual([])
  })
})

describe('captions', () => {
  it('belong to the photo: the last writer wins', async () => {
    await ok(space.theo('PUT', '/v1/captions/photo-a', { body: { text: ' first ' } }))
    h.clock.now += 1000
    const second = await ok(space.iris('PUT', '/v1/captions/photo-a', { body: { text: 'second' } }))

    expect(second).toEqual({ photo: 'photo-a', text: 'second', member: iris, at: h.clock.now })
    expect((await social(space.theo)).captions).toEqual([second])
  })

  it('are cleared by an empty text, which syncs like any other change', async () => {
    await ok(space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'oops' } }))
    const { cursor } = await social(space.iris)

    await ok(space.theo('PUT', '/v1/captions/photo-a', { body: { text: '' } }))

    expect((await social(space.iris, cursor)).captions).toMatchObject([{ photo: 'photo-a', text: '', member: theo }])
  })

  it('do not change when the same text is written again', async () => {
    const first = await ok(space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'same' } }))
    const { cursor } = await social(space.iris)
    h.clock.now += 1000

    expect(await ok(space.iris('PUT', '/v1/captions/photo-a', { body: { text: 'same' } }))).toEqual(first)
    expect((await social(space.theo, cursor)).captions).toEqual([])
  })

  it('reject more than 2200 characters and a missing text', async () => {
    const tooLong = space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'x'.repeat(2201) } })
    expect(await errorOf(tooLong)).toEqual([400, 'invalid_request'])
    expect(await errorOf(space.theo('PUT', '/v1/captions/photo-a', { body: {} }))).toEqual([400, 'invalid_request'])
    await ok(space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'x'.repeat(2200) } }))
  })

  it.each([
    ['a NUL character', 'a\u0000b'],
    ['half an emoji', '\udd86 quack'],
  ])('reject %s', async (_, text) => {
    expect(await errorOf(space.theo('PUT', '/v1/captions/photo-a', { body: { text } }))).toEqual([400, 'invalid_request'])
  })
})

describe('a caption that arrives late', () => {
  const HOUR = 3_600_000
  const caption = (as: MemberCall, text: string, age?: number) =>
    as('PUT', '/v1/captions/photo-a', { body: age === undefined ? { text } : { text, age } })

  it('does not replace what the other member wrote after it was typed', async () => {
    // Theo types offline; two hours later Iris writes hers; two more hours and his arrives.
    const typed = h.clock.now
    h.clock.now += 2 * HOUR
    const hers = await ok(caption(space.iris, 'hers'))
    const { cursor } = await social(space.theo)
    h.clock.now += 2 * HOUR

    expect(await errorOf(caption(space.theo, 'his, from before', h.clock.now - typed))).toEqual([409, 'conflict'])

    expect((await social(space.theo)).captions).toEqual([hers])
    expect((await social(space.iris, cursor)).captions).toEqual([])
  })

  it('does not replace it either when it is the retry of a write that had already landed', async () => {
    const mine = await ok(caption(space.theo, 'mine', 0))
    h.clock.now += 30_000
    const hers = await ok(caption(space.iris, 'hers, rewritten'))
    h.clock.now += 20_000

    // The reply to the first write was lost, so the phone sends it again, 50 seconds old by now.
    expect(await errorOf(caption(space.theo, 'mine', 50_000))).toEqual([409, 'conflict'])

    expect(mine.text).toBe('mine')
    expect((await social(space.iris)).captions).toEqual([hers])
  })

  it('lands when nothing was written since, and is dated when it was typed', async () => {
    await ok(caption(space.iris, 'hers'))
    h.clock.now += 3 * HOUR

    const late = await ok(caption(space.theo, 'his, an hour old', HOUR))

    expect(late).toEqual({ photo: 'photo-a', text: 'his, an hour old', member: theo, at: h.clock.now - HOUR })
    expect((await social(space.iris)).captions).toEqual([late])
  })

  it('always lands on top of the same member\'s own caption, and a retry of the current text changes nothing', async () => {
    const first = await ok(caption(space.theo, 'first'))
    const { cursor } = await social(space.iris)

    expect(await ok(caption(space.theo, 'first', 10 * HOUR))).toEqual(first)
    expect((await social(space.iris, cursor)).captions).toEqual([])
    // Typed before the first one by the phone's count, but his own: the later request wins.
    expect((await ok(caption(space.theo, 'second', HOUR))).text).toBe('second')
    expect((await social(space.iris, cursor)).captions).toMatchObject([{ text: 'second', member: theo }])
  })

  it('treats a missing age as typed just now, and rejects an age that is not a number of milliseconds', async () => {
    await ok(caption(space.iris, 'hers'))
    h.clock.now += 1

    expect((await ok(caption(space.theo, 'his'))).at).toBe(h.clock.now)
    expect((await ok(caption(space.theo, 'older than the clock', 1e300))).at).toBe(0)
    expect(await errorOf(caption(space.theo, 'x', -1))).toEqual([400, 'invalid_request'])
    expect(await errorOf(space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'x', age: '5' } }))).toEqual([400, 'invalid_request'])
  })
})

describe('the hourly write allowance of a space', () => {
  const spent = async () => {
    const [row] = await h.db.query('select count from rate_limits where bucket = $1', [`writes:${space.id}`])
    return Number(row?.count ?? 0)
  }
  /** Leaves the space `left` of its 3,000 for this hour. */
  const leave = (left: number) =>
    h.db.query('update rate_limits set count = $2 where bucket = $1', [`writes:${space.id}`, 3000 - left])

  it('charges 1 for a like, a save or a delete and 10 for a comment or a caption; reading is free', async () => {
    const id = randomUUID()
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    await ok(space.theo('DELETE', '/v1/saves/photo-a'))
    expect(await spent()).toBe(2)
    await ok(comment(space.theo, id, 'photo-a', 'hi'))
    await ok(space.iris('PUT', '/v1/captions/photo-a', { body: { text: 'hi' } }))
    expect(await spent()).toBe(22)
    await ok(space.iris('PUT', `/v1/comments/${id}/like`))
    await ok(space.theo('DELETE', `/v1/comments/${id}`))
    await social(space.theo)
    expect(await spent()).toBe(24)
    // A request that is refused for what it says costs nothing.
    await space.theo('PUT', '/v1/captions/photo-a', { body: {} })
    expect(await spent()).toBe(24)
  })

  it('answers 429 once it is used up, for that space and that hour only', async () => {
    const other = await h.createSpace()
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    await leave(1)

    await ok(space.iris('PUT', '/v1/likes/photo-b'))
    expect(await errorOf(space.iris('PUT', '/v1/likes/photo-c'))).toEqual([429, 'rate_limited'])
    expect(await errorOf(space.theo('DELETE', '/v1/likes/photo-a'))).toEqual([429, 'rate_limited'])
    expect(await errorOf(comment(space.theo, randomUUID(), 'photo-a', 'hi'))).toEqual([429, 'rate_limited'])

    const seen = await social(space.theo)
    expect(seen.likes.map((like) => [like.photo, like.on])).toEqual([['photo-a', true], ['photo-b', true]])
    expect(seen.comments).toEqual([])
    await ok(other.theo('PUT', '/v1/likes/photo-a'))

    h.clock.now += 3_600_000
    await ok(space.iris('PUT', '/v1/likes/photo-c'))
  })

  it('runs out ten times sooner for text', async () => {
    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    await leave(15)

    await ok(comment(space.theo, randomUUID(), 'photo-a', 'fits'))
    expect(await errorOf(space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'does not' } }))).toEqual([429, 'rate_limited'])
    expect((await social(space.theo)).captions).toEqual([])
  })
})

describe('sequence', () => {
  it('orders every kind of change on one counter', async () => {
    const seqs: number[] = []
    const next = async () => seqs.push((await social(space.theo)).cursor)

    await ok(space.theo('PUT', '/v1/likes/photo-a'))
    await next()
    const id = randomUUID()
    await ok(comment(space.iris, id, 'photo-a', 'hi'))
    await next()
    await ok(space.theo('PUT', '/v1/captions/photo-a', { body: { text: 'hi' } }))
    await next()
    await ok(space.theo('PUT', `/v1/comments/${id}/like`))
    await next()
    await ok(space.iris('DELETE', `/v1/comments/${id}`))
    await next()

    expect(seqs).toEqual([...seqs].sort((a, b) => a - b))
    expect(new Set(seqs).size).toBe(5)
  })
})
