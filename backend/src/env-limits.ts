import { limits } from './records/rules.js'
import { spaceLimits } from './routes/spaces.js'

/** One limit the environment may set: its variable, and how a whole number becomes the limit. */
export interface LimitVariable {
  name: string
  /** The limit as the variable states it. */
  read: () => number
  write: (value: number) => void
}

/** The keys of `T` that hold a number. */
type NumberKey<T> = { [K in keyof T]: T[K] extends number ? K : never }[keyof T]

const direct = <T extends object>(name: string, target: T, key: NumberKey<T>): LimitVariable => ({
  name,
  read: () => target[key] as number,
  write: (value) => void ((target as Record<NumberKey<T>, number>)[key] = value),
})

/**
 * Every limit that can be changed without a deploy of new code. The defaults are the values in
 * the code, so production needs none of these set; the backend README lists them all.
 */
export const LIMIT_VARIABLES: readonly LimitVariable[] = [
  direct('SPACES_PER_HOUR_PER_ADDRESS', spaceLimits, 'spacesPerHourPerAddress'),
  direct('SPACES_PER_HOUR', spaceLimits, 'spacesPerHour'),
  direct('SPACE_TRIES_PER_HOUR_PER_ADDRESS', spaceLimits, 'spaceTriesPerHourPerAddress'),
  direct('SPACE_TRIES_PER_HOUR', spaceLimits, 'spaceTriesPerHour'),
  direct('SPACES_PER_DAY_PER_ADDRESS', spaceLimits, 'spacesPerDayPerAddress'),
  direct('SPACES_MAX', spaceLimits, 'spacesMax'),
  direct('MEDIA_BYTES_PER_SPACE', limits, 'mediaBytesPerSpace'),
  direct('PUBLIC_MEDIA_BYTES_PER_SPACE', limits, 'publicMediaBytesPerSpace'),
  direct('MEDIA_BYTES_TOTAL', limits, 'mediaBytesTotal'),
  direct('MEDIA_BYTES_RESERVED', limits, 'mediaBytesReserved'),
  direct('RECORD_BYTES_PER_SPACE', limits, 'recordBytesPerSpace'),
  direct('PUBLIC_RECORD_BYTES_PER_SPACE', limits, 'publicRecordBytesPerSpace'),
  direct('RECORD_BYTES_TOTAL', limits, 'recordBytesTotal'),
  direct('RECORD_BYTES_RESERVED', limits, 'recordBytesReserved'),
  direct('LIVE_RECORDS_PER_SPACE', limits, 'liveRecords'),
]

/** Digits only, and few enough that the number is exact: 0 is allowed, a sign or a point is not. */
const WHOLE = /^[0-9]{1,15}$/

/**
 * Sets each limit whose variable is present. A value that is not a whole number keeps the
 * default and is reported in the log, so that a typing mistake can neither open the server up nor
 * lock everybody out. Returns the names of the variables that were taken.
 */
export function applyLimitsFromEnv(env: Record<string, string | undefined>): string[] {
  const taken: string[] = []
  for (const variable of LIMIT_VARIABLES) {
    const value = env[variable.name]
    if (value === undefined) continue
    if (!WHOLE.test(value)) {
      console.warn(`${variable.name} is not a whole number, so the default ${variable.read()} stays`)
      continue
    }
    variable.write(Number(value))
    taken.push(variable.name)
  }
  return taken
}
