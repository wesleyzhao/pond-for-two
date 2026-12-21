# tools/lift

Scripts that write the files LiftCore (the logic of Paddle, the workout mini app) is built and
tested from. Node 18 or later, no packages, no network. Run them from the repository root.

| Script | Reads | Writes |
|---|---|---|
| `export-program.mjs` | `docs/design/workout/program.json` | `Sources/LiftCore/Resources/program-full.json`, `program-scaled.json`; `Tests/LiftCoreTests/Fixtures/rules.json` |
| `check-bundle.mjs` | the two bundled program files | nothing; exits 1 if a file carries the paper-sheet numbers or a person's name |
| `parity.mjs` | the web app's `public/index.html` | `Tests/LiftCoreTests/Fixtures/parity.json` |
| `import-fixtures.mjs` | the web app's `tests/fixtures/sample-days.json` | `Tests/LiftCoreTests/Fixtures/web-rows.json`, `web-backup.json` |

Paths under "Writes" are inside `ios/Packages/PondKit/`. `page.mjs` is the sandbox the web page
runs in; `parity.mjs` uses it. The cases `parity.mjs` writes are in `parity/`, one kind of question
per file (`plan.mjs`, `names.mjs`, `last-time.mjs`, `suggest.mjs`, `scenarios.mjs`, `logged.mjs`,
`csv.mjs`, `deviations.mjs`).

```sh
node tools/lift/export-program.mjs
node tools/lift/check-bundle.mjs
node tools/lift/parity.mjs ../workout-web-app
node tools/lift/import-fixtures.mjs ../workout-web-app
```

The last two need a checkout of the workout web app (`workout-web-app`) at the commit named in
`docs/design/workout/program.json`; `parity.mjs` refuses any other page. Every output is committed
and is the same on every run, so `git diff` after a run shows exactly what changed. The Swift tests
read the committed files and need neither Node nor the web app.

## What parity.json is

Inputs, and what the web page itself answers for them. `parity.mjs` loads the page's own script
into a sandbox with a clock it sets, calls the page's functions and delivers clicks and typing to
the page's own event listeners. The Swift tests give LiftCore the same inputs and compare.

Where `docs/PLAN.md` decides against the page (set ids, renames, the "Bench Press" alias), the
page's answer is recorded under `deviations`, and `DeviationTests.swift` shows that LiftCore does
not give it.
