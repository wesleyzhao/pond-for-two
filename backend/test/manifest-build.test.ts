import { describe, expect, it } from 'vitest'
import { type SourcePhoto, buildManifest } from '../src/manifest/build.js'

const HOUR = 3_600_000
const NOON = Date.UTC(2031, 4, 1, 12)

let serial = 0

function photo(overrides: Partial<SourcePhoto> = {}): SourcePhoto {
  const n = ++serial
  return {
    key: `key-${String(n).padStart(4, '0')}`,
    url: `https://lh3.googleusercontent.com/pw/FAKE-${n}`,
    w: 4000,
    h: 3000,
    taken: NOON + n * 24 * HOUR,
    tz: 0,
    added: NOON,
    motionMs: null,
    location: null,
    rawPlace: null,
    ...overrides,
  }
}

const located = (rawPlace: string, overrides: Partial<SourcePhoto> = {}) =>
  photo({ location: { lat: 1.5, lng: 2.5 }, rawPlace, ...overrides })

function build(...albums: SourcePhoto[][]) {
  return buildManifest(
    albums.map((photos, i) => ({ id: `album-${i + 1}`, title: `Album ${i + 1}`, photos })),
    NOON,
  )
}

describe('buildManifest', () => {
  it('writes the wire format, leaving optional fields out when unknown', () => {
    const plain = photo({ key: 'plain', taken: NOON, tz: -25_200_000, added: NOON + 5 })
    const full = located('Chicago, IL', { key: 'full', taken: NOON + 9 * HOUR, motionMs: 2400 })

    const manifest = build([full, plain])

    expect(manifest.generatedAt).toBe(NOON)
    expect(manifest.albums).toEqual([{ id: 'album-1', title: 'Album 1', count: 2 }])
    expect(manifest.photos).toEqual([
      { key: 'plain', url: plain.url, w: 4000, h: 3000, t: NOON, tz: -25_200_000, added: NOON + 5 },
      { key: 'full', url: full.url, w: 4000, h: 3000, t: NOON + 9 * HOUR, tz: 0, added: NOON, lat: 1.5, lng: 2.5, place: 'Chicago, IL', live: 2400 },
    ])
  })

  it('sorts by time taken, then by key', () => {
    const photos = [
      photo({ key: 'b', taken: NOON }),
      photo({ key: 'c', taken: NOON - HOUR }),
      photo({ key: 'a', taken: NOON }),
    ]
    expect(build(photos).photos.map((p) => p.key)).toEqual(['c', 'a', 'b'])
  })

  describe('a photo that sits in two albums', () => {
    it('appears once', () => {
      const first = photo({ key: 'shared' })
      const second = { ...first, url: 'https://lh3.googleusercontent.com/pw/FAKE-other' }
      const manifest = build([first, photo()], [second])

      expect(manifest.photos.filter((p) => p.key === 'shared')).toHaveLength(1)
      expect(manifest.albums.map((album) => album.count)).toEqual([2, 1])
    })

    it('keeps the copy that has a location, with the earliest date it was added', () => {
      const bare = photo({ key: 'shared', added: NOON })
      const withLocation = { ...located('Rome, Metropolitan City of Rome Capital, Italy'), key: 'shared', taken: bare.taken, added: NOON + HOUR, url: 'https://lh3.googleusercontent.com/pw/FAKE-located' }

      for (const manifest of [build([bare], [withLocation]), build([withLocation], [bare])]) {
        expect(manifest.photos).toEqual([
          expect.objectContaining({ key: 'shared', url: withLocation.url, place: 'Rome, Italy', lat: 1.5, added: NOON }),
        ])
      }
    })

    it('keeps the copy added first when neither or both have a location', () => {
      const early = photo({ key: 'shared', added: NOON })
      const late = { ...early, added: NOON + HOUR, url: 'https://lh3.googleusercontent.com/pw/FAKE-late' }

      expect(build([late], [early]).photos[0]).toMatchObject({ url: early.url, added: NOON })
      expect(build([early], [late]).photos[0]).toMatchObject({ url: early.url, added: NOON })
    })

    it('keeps the located copy added first, in whatever order three copies are met', () => {
      const bare = photo({ key: 'shared', added: NOON })
      const locatedLate = { ...bare, location: { lat: 1.5, lng: 2.5 }, added: NOON + 2 * HOUR, url: 'https://lh3.googleusercontent.com/pw/FAKE-late' }
      const locatedEarly = { ...bare, location: { lat: 3.5, lng: 4.5 }, added: NOON + HOUR, url: 'https://lh3.googleusercontent.com/pw/FAKE-early' }

      const orders = [
        [bare, locatedLate, locatedEarly],
        [locatedLate, locatedEarly, bare],
        [locatedEarly, bare, locatedLate],
      ]
      for (const order of orders) {
        expect(build(order).photos).toEqual([expect.objectContaining({ url: locatedEarly.url, lat: 3.5, added: NOON })])
      }
      expect(new Set(orders.map((order) => build(order).version)).size).toBe(1)
    })
  })

  describe('places', () => {
    it('normalises names using the whole library as context', () => {
      const manifest = build([located('Huangpu, Shanghai, China'), located('Changning District, Shanghai, China')])
      expect(manifest.photos.map((p) => p.place)).toEqual(['Shanghai, China', 'Shanghai, China'])
    })

    it('fills a missing place from the nearest placed photo within three hours', () => {
      const manifest = build([
        located('Chicago, IL', { key: 'a', taken: NOON }),
        photo({ key: 'b', taken: NOON + 1 * HOUR }),
        photo({ key: 'c', taken: NOON + 4 * HOUR }),
        located('Bozeman, MT', { key: 'd', taken: NOON + 5 * HOUR }),
        photo({ key: 'e', taken: NOON + 8 * HOUR }),
        photo({ key: 'f', taken: NOON + 8 * HOUR + 1 }),
      ])

      expect(manifest.photos.map((p) => [p.key, p.place])).toEqual([
        ['a', 'Chicago, IL'],
        ['b', 'Chicago, IL'],
        ['c', 'Bozeman, MT'],
        ['d', 'Bozeman, MT'],
        ['e', 'Bozeman, MT'],
        ['f', undefined],
      ])
    })

    it('borrows the place but not the coordinates', () => {
      const manifest = build([located('Chicago, IL', { taken: NOON }), photo({ key: 'near', taken: NOON + HOUR })])
      const near = manifest.photos.find((p) => p.key === 'near')
      expect(near).toMatchObject({ place: 'Chicago, IL' })
      expect(near).not.toHaveProperty('lat')
    })

    it('does not pass a borrowed place along a chain of unplaced photos', () => {
      const manifest = build([
        located('Chicago, IL', { taken: NOON }),
        photo({ key: 'near', taken: NOON + 2 * HOUR }),
        photo({ key: 'far', taken: NOON + 4 * HOUR }),
      ])
      expect(manifest.photos.find((p) => p.key === 'far')).not.toHaveProperty('place')
    })

    it('takes the earlier neighbour when two are equally close', () => {
      const manifest = build([
        located('Chicago, IL', { taken: NOON }),
        photo({ key: 'middle', taken: NOON + HOUR }),
        located('Bozeman, MT', { taken: NOON + 2 * HOUR }),
      ])
      expect(manifest.photos.find((p) => p.key === 'middle')?.place).toBe('Chicago, IL')
    })
  })

  describe('version', () => {
    const photos = [located('Chicago, IL'), photo(), photo({ motionMs: 1200 })]

    it('is a sha256 that depends only on the photos', () => {
      const a = buildManifest([{ id: 'x', title: 'One', photos }], NOON)
      const b = buildManifest([{ id: 'y', title: 'Two', photos: [...photos].reverse() }], NOON + HOUR)

      expect(a.version).toMatch(/^[0-9a-f]{64}$/)
      expect(b.version).toBe(a.version)
    })

    it.each([
      ['a new photo', [...photos, photo()]],
      ['a removed photo', photos.slice(1)],
      ['a changed URL', [{ ...photos[0]!, url: 'https://lh3.googleusercontent.com/pw/FAKE-new' }, ...photos.slice(1)]],
      ['a changed place', [{ ...photos[0]!, rawPlace: 'Bozeman, MT' }, ...photos.slice(1)]],
    ])('changes with %s', (_, changed) => {
      expect(build(changed).version).not.toBe(build(photos).version)
    })
  })
})
