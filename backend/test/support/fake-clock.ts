/**
 * A clock that only moves when it is told to. Its timeouts abort when the time they wait for is
 * reached, so a test can let twenty seconds pass without waiting for them.
 */
export class FakeClock {
  #now: number
  readonly #timers: { due: number; controller: AbortController }[] = []
  readonly #dues = new WeakMap<AbortSignal, number>()

  constructor(now: number) {
    this.#now = now
  }

  get now(): number {
    return this.#now
  }

  /** Moving the clock aborts every timeout that has come due. */
  set now(value: number) {
    this.#now = value
    for (let i = this.#timers.length - 1; i >= 0; i--) {
      const timer = this.#timers[i]!
      if (timer.due > value) continue
      this.#timers.splice(i, 1)
      timer.controller.abort(new DOMException('The operation was aborted due to timeout', 'TimeoutError'))
    }
  }

  /** `AbortSignal.timeout` on this clock. */
  readonly timeout = (ms: number): AbortSignal => {
    const controller = new AbortController()
    const due = this.#now + ms
    this.#timers.push({ due, controller })
    this.#dues.set(controller.signal, due)
    return controller.signal
  }

  /** When a signal made by `timeout` aborts; `null` for any other signal. */
  dueOf(signal: AbortSignal): number | null {
    return this.#dues.get(signal) ?? null
  }
}
