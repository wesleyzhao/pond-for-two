/**
 * Turns Google's place names into "City, Region" labels.
 *
 * A name is a list of components, most specific first: "Changning District, Shanghai, China".
 * The last component (country, or US state) always stays. From the rest we keep one city by
 * dropping administrative regions and sub-city districts. Names that are still ambiguous
 * ("Huangpu, Shanghai, China" against "Mumbai, Maharashtra, India") are settled by what the rest
 * of the library says: a component that is the city of another place wins.
 */

const SHORT_COUNTRY_NAMES: ReadonlyMap<string, string> = new Map([
  ['United Arab Emirates', 'UAE'],
  ['United Kingdom', 'UK'],
  ['United States', 'USA'],
  ['United States of America', 'USA'],
])

const REGION_CODE = /^[A-Z]{2,4}$/
const ADMIN_REGION_PREFIX = /^(Metropolitan City|Province|Prefecture|County|Region|State|Department|Governorate|Canton) of /i
const ADMIN_REGION_SUFFIX = / (Province|Prefecture|County|Region|Oblast|Governorate|Voivodeship|Department)$/i
const DISTRICT_SUFFIX = / (District|City|Ward|Township|Borough|Subdistrict|Arrondissement)$/i
const GENERIC_QUARTERS: ReadonlySet<string> = new Set([
  'altstadt',
  'center',
  'centre',
  'centre-ville',
  'centro',
  'centro historico',
  'centro histórico',
  'centrum',
  'city center',
  'city centre',
  'downtown',
  'old town',
  'zentrum',
])

interface Resolution {
  city: string
  /** Country or state; `null` for a one-component name. */
  tail: string | null
  /** Components in front of the city that were folded into it. */
  districts: string[]
  /** Components between the city and the tail that were dropped. */
  regions: string[]
  /** `false` when the choice would change if more cities were known. */
  settled: boolean
  /** `true` when a translated " City" suffix was taken off the city. */
  stripped: boolean
}

type KnownCity = (city: string, tail: string) => boolean

function split(raw: string): string[] {
  return raw
    .split(/\s+-\s+|,/)
    .map((part) => part.trim())
    .filter((part) => part !== '')
}

function isAdminRegion(part: string): boolean {
  return REGION_CODE.test(part) || ADMIN_REGION_PREFIX.test(part) || ADMIN_REGION_SUFFIX.test(part)
}

function isGenericQuarter(part: string): boolean {
  return GENERIC_QUARTERS.has(part.toLowerCase())
}

function pair(head: string, tail: string): string {
  return `${head}\u0000${tail}`
}

function label(city: string, tail: string): string {
  const region = SHORT_COUNTRY_NAMES.get(tail) ?? tail
  return city === tail ? region : `${city}, ${region}`
}

function resolve(parts: readonly string[], isKnownCity: KnownCity): Resolution {
  const [first = '', ...rest] = parts
  const tail = rest.pop() ?? null
  if (tail === null) return { city: first, tail, districts: [], regions: [], settled: true, stripped: false }

  const inner = [first, ...rest]
  const regions = inner.filter(isAdminRegion)
  const candidates = regions.length < inner.length ? inner.filter((part) => !isAdminRegion(part)) : [first]

  const districts: string[] = []
  let translatedSuffixes = false
  while (candidates.length > 1 && (DISTRICT_SUFFIX.test(candidates[0]!) || isGenericQuarter(candidates[0]!))) {
    translatedSuffixes ||= DISTRICT_SUFFIX.test(candidates[0]!)
    districts.push(candidates.shift()!)
  }

  let settled = true
  if (candidates.length > 1) {
    const known = candidates.findLastIndex((part, i) => i > 0 && isKnownCity(part, tail))
    settled = known > 0
    districts.push(...candidates.splice(0, Math.max(known, 0)))
    regions.push(...candidates.splice(1))
  }

  // "Dayuan District, Taoyuan City": Google translated the administrative suffixes, so "City" is
  // one too. On its own ("Redwood City, CA") it is part of the name.
  const city = translatedSuffixes ? candidates[0]!.replace(/ City$/, '') : candidates[0]!
  return { city, tail, districts, regions, settled, stripped: city !== candidates[0] }
}

/** Remembers `key → value`, or `null` once two different values were seen for one key. */
function remember(map: Map<string, string | null>, key: string, value: string): void {
  const seen = map.get(key)
  map.set(key, seen === undefined || seen === value ? value : null)
}

/**
 * Builds a normaliser from every raw place name in a library. The library is the context: it
 * says which components are cities, which districts belong to them and which regions sit in
 * which country, so "Jing'An, China" and "Jing'An, Shanghai, China" end up with the same label.
 */
export function createPlaceNormaliser(library: Iterable<string>): (raw: string) => string {
  const names = [...new Set(library)].map(split)

  const cities = new Set<string>()
  for (const parts of names) {
    const { city, tail, settled } = resolve(parts, () => false)
    if (tail !== null && settled) cities.add(pair(city, tail))
  }
  const isKnownCity: KnownCity = (city, tail) => cities.has(pair(city, tail))

  const cityOfDistrict = new Map<string, string | null>()
  const countryOfRegion = new Map<string, string | null>()
  /** Cities that lost a translated " City" under one of their districts. */
  const shortened = new Set<string>()
  for (const parts of names) {
    const { city, tail, districts, regions, stripped } = resolve(parts, isKnownCity)
    if (tail === null) continue
    if (stripped) shortened.add(pair(city, tail))
    for (const district of districts) {
      if (!isGenericQuarter(district)) remember(cityOfDistrict, pair(district, tail), city)
    }
    // Codes are skipped because they repeat across countries: "PA" is Palermo and Pennsylvania.
    for (const region of regions) {
      if (!REGION_CODE.test(region)) remember(countryOfRegion, region, tail)
    }
  }

  // "Taipei City, Taiwan" next to "Da'an District, Taipei City, Taiwan" is the same Taipei: a name
  // without a district keeps its " City", so it is taken off here when the library shows that
  // Google added it.
  const placed = (city: string, tail: string): string => {
    const bare = city.replace(/ City$/, '')
    return label(bare !== city && shortened.has(pair(bare, tail)) ? bare : city, tail)
  }

  return (raw) => {
    const parts = split(raw)
    const { city, tail } = resolve(parts, isKnownCity)
    if (tail === null) return SHORT_COUNTRY_NAMES.get(city) ?? city
    if (parts.length === 2) {
      const parentCity = cityOfDistrict.get(pair(city, tail))
      if (parentCity) return placed(parentCity, tail)
      const country = countryOfRegion.get(tail)
      if (country) return placed(city, country)
    }
    return placed(city, tail)
  }
}
