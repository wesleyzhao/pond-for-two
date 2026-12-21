import { describe, expect, it } from 'vitest'
import { createPlaceNormaliser } from '../src/manifest/places.js'

describe('place names that need no context', () => {
  const normalise = createPlaceNormaliser([])

  it.each([
    ['Rome, Metropolitan City of Rome Capital, Italy', 'Rome, Italy'],
    ['Castiglione del Lago, Province of Perugia, Italy', 'Castiglione del Lago, Italy'],
    ['Changning District, Shanghai, China', 'Shanghai, China'],
    ['Minato City, Tokyo, Japan', 'Tokyo, Japan'],
    ['Dayuan District, Taoyuan City, Taiwan', 'Taoyuan, Taiwan'],
    ['Centro, Oaxaca, Mexico', 'Oaxaca, Mexico'],
    ['Mumbai, Maharashtra, India', 'Mumbai, India'],
    ['Nocelle, SA, Italy', 'Nocelle, Italy'],
    ['Abu Dhabi - United Arab Emirates', 'Abu Dhabi, UAE'],
    ['Chicago, IL', 'Chicago, IL'],
    ['Redwood City, CA', 'Redwood City, CA'],
    ['California', 'California'],
    ['United Arab Emirates', 'UAE'],
    ['Singapore, Singapore', 'Singapore'],
    ['Naka Ward, Yokohama, Kanagawa Prefecture, Japan', 'Yokohama, Japan'],
    ['  Chicago ,  IL ', 'Chicago, IL'],
  ])('%s -> %s', (raw, expected) => {
    expect(normalise(raw)).toBe(expected)
  })
})

describe('place names settled by the rest of the library', () => {
  it('reads the middle component as the city when another photo has that city', () => {
    const alone = createPlaceNormaliser(['Huangpu, Shanghai, China'])
    const withDistrict = createPlaceNormaliser(['Huangpu, Shanghai, China', 'Changning District, Shanghai, China'])
    const withCity = createPlaceNormaliser(['Huangpu, Shanghai, China', 'Shanghai, China'])

    expect(alone('Huangpu, Shanghai, China')).toBe('Huangpu, China')
    expect(withDistrict('Huangpu, Shanghai, China')).toBe('Shanghai, China')
    expect(withCity('Huangpu, Shanghai, China')).toBe('Shanghai, China')
  })

  it('does not take a city from another country', () => {
    const normalise = createPlaceNormaliser(['Georgetown, Guyana', 'Soho, Georgetown, Malaysia'])
    expect(normalise('Soho, Georgetown, Malaysia')).toBe('Soho, Malaysia')
  })

  it('gives a district named without its city the same label as with it', () => {
    const normalise = createPlaceNormaliser(["Jing'An, China", "Jing'An, Shanghai, China", 'Shanghai, China'])
    expect(normalise("Jing'An, China")).toBe('Shanghai, China')
    expect(normalise("Jing'An, Shanghai, China")).toBe('Shanghai, China')
  })

  it('gives a city named without its country the same label as with it', () => {
    const normalise = createPlaceNormaliser(['Mumbai, Maharashtra', 'Mumbai, Maharashtra, India'])
    expect(normalise('Mumbai, Maharashtra')).toBe('Mumbai, India')
  })

  it('never learns a country from a region code, which other countries reuse', () => {
    const normalise = createPlaceNormaliser(['Palermo, PA, Italy', 'Philadelphia, PA'])
    expect(normalise('Philadelphia, PA')).toBe('Philadelphia, PA')
  })

  it('forgets a district that two cities share', () => {
    const normalise = createPlaceNormaliser([
      'Springfield, Freedonia',
      'Shelbyville, Freedonia',
      'Old Quarter, Springfield, Freedonia',
      'Old Quarter, Shelbyville, Freedonia',
      'Old Quarter, Freedonia',
    ])
    expect(normalise('Old Quarter, Freedonia')).toBe('Old Quarter, Freedonia')
  })
})

describe('a city that Google names with and without " City"', () => {
  it('gets one label when the library shows the suffix is a translation', () => {
    const library = [
      "Da'an District, Taipei City, Taiwan",
      'Taipei City, Taiwan',
      'Dayuan District, Taoyuan City, Taiwan',
      'Taoyuan City, Taiwan',
      'Xinyi, Taipei City, Taiwan',
    ]
    const normalise = createPlaceNormaliser(library)

    expect(library.map(normalise)).toEqual(['Taipei, Taiwan', 'Taipei, Taiwan', 'Taoyuan, Taiwan', 'Taoyuan, Taiwan', 'Taipei, Taiwan'])
    // A district named without its city follows it there.
    expect(normalise('Xinyi, Taiwan')).toBe('Taipei, Taiwan')
  })

  it('keeps the suffix when nothing says it is one', () => {
    const normalise = createPlaceNormaliser(['Redwood City, CA', 'Downtown, Redwood City, CA', 'Taipei City, Taiwan', "Da'an District, Taipei City, Japan"])

    expect(normalise('Redwood City, CA')).toBe('Redwood City, CA')
    expect(normalise('Downtown, Redwood City, CA')).toBe('Redwood City, CA')
    // The same words in another country say nothing about this one.
    expect(normalise('Taipei City, Taiwan')).toBe('Taipei City, Taiwan')
  })
})
