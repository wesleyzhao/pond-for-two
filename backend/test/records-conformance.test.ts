import { beforeAll, describe, expect, it } from 'vitest'
import { type Capability, canRun, loadScenarios, runScenario } from './support/conformance.js'
import { type Harness, createHarness } from './support/harness.js'

/**
 * Every scenario of docs/conformance/records.json against the app, twice: once while records
 * still take the invite form, and once as they will be after the app enrolls devices. The Swift
 * in-memory server and a deployed backend are held to the same file.
 */
const scenarios = loadScenarios()

describe.each([
  { pass: 'header-auth' as const, recordsNeedDevice: false },
  { pass: 'device-only' as const, recordsNeedDevice: true },
])('conformance, $pass', ({ pass, recordsNeedDevice }) => {
  const has: ReadonlySet<Capability> = new Set<Capability>(['fresh', 'clock', 'http', pass])
  let h: Harness

  beforeAll(async () => {
    h = await createHarness({ recordsNeedDevice })
  })

  for (const scenario of scenarios) {
    it.skipIf(!canRun(scenario, has))(`${scenario.name}: ${scenario.proves}`, async () => {
      await runScenario(h, scenario)
    }, 60_000)
  }

  it('runs every scenario but the one written for the other setting', () => {
    // The numbers docs/conformance/README.md gives for this runner. A skipped scenario has not passed.
    const skipped = scenarios.filter((scenario) => !canRun(scenario, has)).map((scenario) => scenario.name)
    expect(scenarios).toHaveLength(64)
    expect(skipped).toEqual([pass === 'header-auth' ? 'auth/device-only-on-record-routes' : 'auth/invite-form-on-record-routes'])
  })
})
