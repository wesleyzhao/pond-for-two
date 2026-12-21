/**
 * Live check of the scraper against real shared albums. Prints counts only: no URLs, keys,
 * coordinates or names ever reach the terminal.
 *
 *   npm run scrape -- <shareUrl> [<shareUrl> …]
 */
import { fetchAlbum } from '../src/google/client.js'
import { GoogleScrapeError } from '../src/google/errors.js'
import { createPlaceNormaliser } from '../src/manifest/places.js'

const urls = process.argv.slice(2)
if (urls.length === 0) {
  console.error('usage: npm run scrape -- <shareUrl> [<shareUrl> …]')
  process.exit(2)
}

const day = (ms: number) => new Date(ms).toISOString().slice(0, 10)

for (const [index, url] of urls.entries()) {
  try {
    const started = Date.now()
    const { album, items, details } = await fetchAlbum(url, { fetch: (target, init) => fetch(target, init) })
    const places = [...details.values()].flatMap((detail) => detail.place ?? [])
    const normalise = createPlaceNormaliser(places)
    const taken = items.map((item) => item.taken)
    console.log(
      [
        `album ${index + 1}: ${items.length} items (Google says ${album.itemCount})`,
        `${[...details.values()].filter((detail) => detail.location).length} with location`,
        `${new Set(places).size} distinct places (${new Set(places.map(normalise)).size} after normalising)`,
        `${items.filter((item) => item.motionMs !== null).length} motion photos`,
        items.length > 0 ? `taken ${day(Math.min(...taken))} to ${day(Math.max(...taken))}` : 'no photos',
        `${((Date.now() - started) / 1000).toFixed(1)} s`,
      ].join(', '),
    )
  } catch (error) {
    if (!(error instanceof GoogleScrapeError)) throw error
    console.error(`album ${index + 1}: ${error.kind}: ${error.message}`)
    process.exitCode = 1
  }
}
