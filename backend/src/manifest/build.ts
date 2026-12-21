import { createHash } from 'node:crypto'
import { createPlaceNormaliser } from './places.js'

export interface ManifestPhoto {
  key: string
  url: string
  w: number
  h: number
  t: number
  tz: number
  added: number
  lat?: number
  lng?: number
  place?: string
  live?: number
}

export interface Manifest {
  version: string
  generatedAt: number
  /** `loading` marks an album that was never read to its end: `count` photos of it are here, more will come. */
  albums: { id: string; title: string; count: number; loading?: true }[]
  photos: ManifestPhoto[]
}

export interface SourcePhoto {
  key: string
  url: string
  w: number
  h: number
  taken: number
  tz: number
  added: number
  motionMs: number | null
  location: { lat: number; lng: number } | null
  rawPlace: string | null
}

export interface SourceAlbum {
  id: string
  title: string
  /** True while no read of the album has reached its end and `photos` is what was read so far. */
  loading?: boolean
  photos: readonly SourcePhoto[]
}

const SAME_MOMENT_MS = 3 * 60 * 60 * 1000

/** Of two copies of one photo, keeps the located one, then the one added first. */
function preferred(a: SourcePhoto, b: SourcePhoto): SourcePhoto {
  if ((a.location === null) !== (b.location === null)) return a.location !== null ? a : b
  return b.added < a.added ? b : a
}

function mergeByKey(albums: readonly SourceAlbum[]): SourcePhoto[] {
  const copies = Map.groupBy(
    albums.flatMap((album) => album.photos),
    (photo) => photo.key,
  )
  return [...copies.values()].map((sameKey) => ({
    ...sameKey.reduce(preferred),
    // "New" means new to the couple, so a photo re-added to a second album keeps its first date.
    added: Math.min(...sameKey.map((photo) => photo.added)),
  }))
}

/** Gives a photo without a place the place of the nearest placed photo within three hours. */
function fillMissingPlaces(times: readonly number[], places: readonly (string | null)[]): (string | null)[] {
  const nearestPlaced = (from: number, step: 1 | -1): number | null => {
    for (let i = from + step; i >= 0 && i < times.length; i += step) {
      if (Math.abs(times[i]! - times[from]!) > SAME_MOMENT_MS) return null
      if (places[i] !== null) return i
    }
    return null
  }
  return places.map((place, i) => {
    if (place !== null) return place
    const before = nearestPlaced(i, -1)
    const after = nearestPlaced(i, 1)
    const afterIsCloser = before !== null && after !== null && times[after]! - times[i]! < times[i]! - times[before]!
    const source = afterIsCloser ? after : (before ?? after)
    return source === null ? null : places[source]!
  })
}

export function buildManifest(albums: readonly SourceAlbum[], generatedAt: number): Manifest {
  const sources = mergeByKey(albums).sort((a, b) => a.taken - b.taken || (a.key < b.key ? -1 : 1))
  const normalise = createPlaceNormaliser(sources.flatMap((photo) => photo.rawPlace ?? []))
  const places = fillMissingPlaces(
    sources.map((photo) => photo.taken),
    sources.map((photo) => (photo.rawPlace === null ? null : normalise(photo.rawPlace) || null)),
  )

  // Key order is part of the version hash: do not reorder.
  const photos = sources.map((source, i): ManifestPhoto => {
    const place = places[i] ?? null
    return {
      key: source.key,
      url: source.url,
      w: source.w,
      h: source.h,
      t: source.taken,
      tz: source.tz,
      added: source.added,
      ...(source.location && { lat: source.location.lat, lng: source.location.lng }),
      ...(place !== null && { place }),
      ...(source.motionMs !== null && { live: source.motionMs }),
    }
  })

  return {
    version: createHash('sha256').update(JSON.stringify(photos)).digest('hex'),
    generatedAt,
    albums: albums.map((album) => ({
      id: album.id,
      title: album.title,
      count: album.photos.length,
      ...(album.loading && { loading: true as const }),
    })),
    photos,
  }
}
