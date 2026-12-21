import { defineConfig } from 'vitest/config'

// Every test file starts its own Postgres (PGlite, which is WebAssembly) and some tests start a
// second one. With all files running at once on a busy machine that start alone can take seconds,
// and the default limits (5 s a test, 10 s a hook) then fail tests that are not wrong.
export default defineConfig({ test: { testTimeout: 30_000, hookTimeout: 30_000 } })
