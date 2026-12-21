import { readFileSync } from 'node:fs'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { LIMIT_VARIABLES, applyLimitsFromEnv } from '../src/env-limits.js'
import { limits } from '../src/records/rules.js'
import { spaceLimits } from '../src/routes/spaces.js'

const original = { limits: { ...limits }, spaceLimits: { ...spaceLimits } }

afterEach(() => {
  Object.assign(limits, original.limits)
  Object.assign(spaceLimits, original.spaceLimits)
  vi.restoreAllMocks()
})

describe('limits from the environment', () => {
  it('leave every default as it is when nothing is set', () => {
    expect(applyLimitsFromEnv({})).toEqual([])
    expect(limits).toEqual(original.limits)
    expect(spaceLimits).toEqual(original.spaceLimits)
  })

  it('take a whole number, 0 included, for the limit they name', () => {
    expect(applyLimitsFromEnv({ SPACES_MAX: '0', MEDIA_BYTES_TOTAL: '123456', PUBLIC_RECORD_BYTES_PER_SPACE: '3' })).toEqual([
      'SPACES_MAX',
      'MEDIA_BYTES_TOTAL',
      'PUBLIC_RECORD_BYTES_PER_SPACE',
    ])
    expect(spaceLimits.spacesMax).toBe(0)
    expect(limits.mediaBytesTotal).toBe(123_456)
    expect(limits.publicRecordBytesPerSpace).toBe(3)
  })

  // A typing mistake in a dashboard must not open the server up or lock everybody out.
  it.each(['', ' ', '-1', '1.5', '1e9', 'abc', '99999999999999999999'])('keep the default for %j and say so', (value) => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    expect(applyLimitsFromEnv({ RECORD_BYTES_PER_SPACE: value })).toEqual([])
    expect(limits.recordBytesPerSpace).toBe(original.limits.recordBytesPerSpace)
    expect(warn).toHaveBeenCalledOnce()
  })

  it('are each written down in the backend README with the default the code has', () => {
    const readme = readFileSync(new URL('../README.md', import.meta.url), 'utf8')
    for (const { name, read } of LIMIT_VARIABLES) {
      const row = readme.split('\n').find((line) => line.startsWith(`| \`${name}\` |`))
      expect(row, name).toBeDefined()
      expect(row!.replaceAll(',', ''), name).toContain(`| ${read()} |`)
    }
  })

  it('give a public space less than a trusted one, and the public spaces together room for several of them', () => {
    expect(limits.publicMediaBytesPerSpace).toBeLessThan(limits.mediaBytesPerSpace)
    expect(limits.publicRecordBytesPerSpace).toBeLessThan(limits.recordBytesPerSpace)
    expect(limits.mediaBytesTotal - limits.mediaBytesReserved).toBeGreaterThanOrEqual(4 * limits.publicMediaBytesPerSpace)
    expect(limits.recordBytesTotal - limits.recordBytesReserved).toBeGreaterThanOrEqual(4 * limits.publicRecordBytesPerSpace)
    // A trusted couple can always reach its own quota whatever the public spaces hold.
    expect(limits.mediaBytesReserved).toBeGreaterThanOrEqual(limits.mediaBytesPerSpace - 50_000_000)
  })
})
