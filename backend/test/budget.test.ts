import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { BACKGROUND_BUDGET_MS, FUNCTION_LIMIT_MS, WAITED_BUDGET_MS } from '../src/budget.js'

describe('the time a run may take', () => {
  it('is what vercel.json gives the function', () => {
    const config = JSON.parse(readFileSync(new URL('../vercel.json', import.meta.url), 'utf8')) as {
      functions: Record<string, { maxDuration: number }>
    }
    expect(config.functions['api/index.ts']!.maxDuration * 1000).toBe(FUNCTION_LIMIT_MS)
  })

  it('leaves a background refresh a quarter of the run to store what it read', () => {
    expect(BACKGROUND_BUDGET_MS).toBe(45_000)
    expect(FUNCTION_LIMIT_MS - BACKGROUND_BUDGET_MS).toBeGreaterThanOrEqual(15_000)
  })

  it('has a waited refresh stop well before the app hangs up after twenty seconds', () => {
    expect(WAITED_BUDGET_MS).toBe(12_000)
  })
})
