import { Hono } from 'hono'
import { type AppEnv, adminAuth, spaceAuth } from './auth.js'
import { migrate } from './db/migrate.js'
import type { Deps } from './deps.js'
import { GoogleScrapeError, type ScrapeFailure } from './google/errors.js'
import { ApiError, errorResponse, notFound, parseBody, uuid } from './http.js'
import { readStats } from './records/stats.js'
import { registerAdminSpaceRoutes } from './routes/admin-spaces.js'
import { registerDeviceRoutes } from './routes/devices.js'
import { registerManifestRoutes } from './routes/manifest.js'
import { registerMediaRoutes } from './routes/media.js'
import { registerRecordRoutes } from './routes/records.js'
import { registerSocialRoutes } from './routes/social.js'
import { registerSpaceCreation, registerSpaceRoutes } from './routes/spaces.js'
import { adminSpaceInput, createSpace, identityOfInvite, rotateInvite } from './spaces.js'

/** Failures that mean the link itself is wrong, as opposed to Google being unreachable or changed. */
const BAD_LINK: ReadonlySet<ScrapeFailure> = new Set(['invalid_share_url', 'album_not_found'])

export function buildApp(deps: Deps): Hono<AppEnv> {
  const app = new Hono<AppEnv>()

  app.onError((error, c) => {
    if (error instanceof ApiError) return errorResponse(c, error.status, error.code, error.message)
    if (error instanceof GoogleScrapeError) {
      return BAD_LINK.has(error.kind)
        ? errorResponse(c, 400, 'invalid_album_url', error.message)
        : errorResponse(c, 502, 'google_unavailable', `${error.kind}: ${error.message}`)
    }
    console.error(error)
    return errorResponse(c, 500, 'internal', 'something went wrong')
  })
  // Not `not_found`: that says the thing a request names is gone, and the app then drops the request.
  app.notFound((c) => errorResponse(c, 404, 'no_route', `no route for ${c.req.method} ${c.req.path}`))

  app.use('/admin/*', adminAuth(deps))
  app.post('/admin/migrate', async (c) => c.json(await migrate(deps.db)))
  app.get('/admin/stats', async (c) => c.json(await readStats(deps), 200, { 'Cache-Control': 'no-store' }))
  app.post('/admin/spaces', async (c) => {
    // With `invite`, the space answers to an invite that already exists (the one a preview used,
    // and the app was built with) instead of a new random one.
    const { invite, ...input } = await parseBody(c, adminSpaceInput)
    return c.json(await createSpace(deps, input, invite === undefined ? undefined : identityOfInvite(invite)), 201)
  })

  app.post('/admin/spaces/:id/invite', async (c) => {
    const spaceId = uuid.safeParse(c.req.param('id'))
    if (!spaceId.success) throw notFound('no such space')
    // A preview is seeded again on every start, which would bring the old invite back to life.
    if (deps.preview) {
      throw new ApiError(409, 'conflict', 'a preview takes its invite from PREVIEW_SEED: change it there and redeploy')
    }
    return c.json(await rotateInvite(deps, spaceId.data))
  })

  registerAdminSpaceRoutes(app, deps)

  registerSpaceCreation(app, deps)
  app.use('/v1/*', spaceAuth(deps))
  // Records, media and devices change between two requests, so no reply of theirs is kept by a
  // cache. The one exception sets its own header: media bytes, which never change.
  for (const path of ['/v1/records/*', '/v1/media/*', '/v1/devices', '/v1/devices/*']) {
    app.use(path, async (c, next) => {
      await next()
      if (!c.res.headers.has('Cache-Control')) c.res.headers.set('Cache-Control', 'no-store')
    })
  }
  registerSpaceRoutes(app, deps)
  registerManifestRoutes(app, deps)
  registerSocialRoutes(app, deps)
  registerDeviceRoutes(app, deps)
  registerRecordRoutes(app, deps)
  registerMediaRoutes(app, deps)

  return app
}
