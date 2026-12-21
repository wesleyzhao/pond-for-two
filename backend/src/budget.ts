/**
 * The longest one run of the function may take, in milliseconds: `maxDuration` in vercel.json,
 * which test/budget.test.ts holds this to. Every limit on how long Google is asked comes from it.
 */
export const FUNCTION_LIMIT_MS = 60_000

/**
 * How long a refresh nobody waits for may keep asking Google. The last quarter of the run is left
 * for storing what was read and building the manifest.
 */
export const BACKGROUND_BUDGET_MS = FUNCTION_LIMIT_MS * 0.75

/**
 * How long a request the app waits for may keep asking Google. The app hangs up after 20 seconds,
 * so the answer has to be on its way well before that.
 */
export const WAITED_BUDGET_MS = FUNCTION_LIMIT_MS * 0.2
