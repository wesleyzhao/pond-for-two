# Sprint Football Summer program, extracted

`program.json` is the complete 16-week, 3-days-a-week program from the workout web app
(`workout-web-app`, commit `511e67a`), in both variants, plus the rules of that app that are data.

- `build.mjs` writes `program.json`. It reads the source repo and never writes to it.
- `verify.mjs` checks `program.json` against the page's own code.

```sh
node build.mjs  workout-web-app  program.json   # both arguments optional
node verify.mjs workout-web-app  program.json   # prints "all 18612 checks passed"
```

Needs Node 18 or later and no packages. Neither script touches the network.

## Where the data comes from

- **full**: the JSON literal in `public/index.html` (`<script type="application/json" id="prog">`, lines 341-909).
  The build first proves `public/index.html` is byte-identical to `parts/p01..p11.txt` joined.
- **scaled**: the output of the page's own scaling function (lines 914-937), sliced out of the page and run on
  the full program. It is not re-implemented. Its target rounding depends on JavaScript doubles (175 x 0.7 gives a
  120 target, not 125), so treat the scaled weeks as data and do not re-derive them in Swift.

## Shape

```
schemaVersion, name, description
source        repo, commit, file, sha256, line ranges
legacyKeys    how the web app's stored logs address days, exercises and sets
settings      maxes[], bodyweight, defaults {round, unit, restSeconds}, roundOptions, unitOptions, restGoalSeconds
targetRules   how a target weight is computed (text; verify.mjs holds a 15-line reference implementation)
limits        timer caps, add-exercise defaults, rename length
names         history-matching and rename-key rules, the alias table, and which program names each rule groups
scaling       how "scaled" was derived from "full": ordered rules with counts, the name substitutions, week notes
variants
  full | scaled
    id, title, legacyPerson ("w" | "e"), stats
    weeks[16]
      index (0-15), number (1-16), label ("May 6"), notes[]
      days[3]
        index (0-2), number (1-3), legacyKey ("w0d1"), title, notes[]
        exercises[]
        injurySwaps[]   index, text, name, sets, reps, for
```

One exercise and one injury swap per line, so the file greps and diffs.

### Exercise

| field | meaning |
|---|---|
| `index`, `legacyKey` | position in the day; `legacyKey` is `p{index}`, the key the web app's logs use |
| `id` | `{variant}.{dayLegacyKey}.{legacyKey}`, unique across the file. A suggestion, nothing stores it yet |
| `kind` | `text` (done toggle), `run` (counter), `sr` (sets x reps), `pct` (percent of a max), `total` (rep total) |
| `name`, `raw` | name and the original sheet line |
| `planText` | subtitle the page shows: `raw` with the name stripped when `raw` starts with it. Empty for runs and the warm-up. Lines such as `ss/Squat Jumps 4 x 4` and `150 reps Abs` are not stripped |
| `cues[]` | extra subtitle lines (always present, may be empty) |
| `supersetWithPrevious`, `supersetWithNext` | the source flags `ssP` / `ssN` |
| `supersetPartnerIndexes[]` | derived: indexes in the same day this exercise is shown as supersetted with |
| `count` | `run` only: how many |
| `target` | `total` only: rep total |
| `max`, `maxFactor` | `pct` only: `clean`, `cleanpull`, `squat`, `bench` or `deadlift`, and the multiplier on it (1, 0.7, 0.8, 0.85, 0.9) |
| `bodyweightPercent`, `bodyweightPercentSource` | when the target is a percent of bodyweight; source is `field` (3 pos clean) or `cue` (BB Lunge, parsed from "use N% BW") |
| `sets[]` | `sr` and `pct` only, never empty |
| `differsFromFull`, `fullName` | scaled variant only: whether this exercise differs from the full one at the same position, and that one's name when the name differs |

### Planned set

| field | meaning |
|---|---|
| `index` | the `pi` value stored on logged sets |
| `reps` | the source string: `"5"`, `"5 each leg"`, `"AMAP"`, `"max"` |
| `repsKind`, `repsCount` | `count`, `eachLeg`, `amap`, `toFailure`; the number or null |
| `percent`, `percentHigh` | `pct` only. `percentHigh` only on the five 90-95% deadlift sets of full week 15 |
| `fixedWeight` | string, only on "3 way shoulder series" (`"5"` full, `"2.5"` scaled) |

## Checked by the build (it throws otherwise)

- 16 weeks, 3 days each, no empty day (7 to 13 exercises per day).
- full: 465 exercises (text 26, run 65, sr 220, pct 99, total 55), 1,643 planned sets, 136 injury swaps.
- scaled: 465 exercises (text 26, run 65, sr 245, pct 74, total 55), 1,548 planned sets, same 136 injury swaps.
- Both variants have the same number of exercises at every day, so positions line up. The exercise at a position
  can still be a different exercise with a different number of sets (172 positions differ).
- Converting each variant back to the source's compact shape gives exactly the source literal and exactly the
  scaling function's output, except for two things left out on purpose because they are about people, not the
  program: the paper-sheet numbers 21 exercises of the full variant carry in the page, and the scaled week-1 note,
  which names both people and is replaced by neutral text. Nothing else was dropped or invented.
- Every scaled change is explained by one of the 14 listed scaling rules, and their counts add up to 172.
  (SPEC.md counts 15: its first rule, dropping the sheet numbers from every exercise, is stored as
  `scaling.everyExercise`, not in `scaling.rules`.)
- Every rule copied into the file as text is guarded by a check that the matching code is still in the page.

`verify.mjs` then runs the page's script in a sandbox as each person and compares, for all 930 exercises and
3,191 planned sets: names, plan text, superset partners, day subtitles, bodyweight percent, the rows the page
would store on first touch, the two name-grouping tables, and the target weight of every set under three
settings (lb with a missing clean-pull max, kg rounded to 2.5, no maxes).

## Things to know before using it

- The program has no default maxes. Every max and the bodyweight start empty; the page then shows no target.
- Week labels ("May 6" to "August 19") are fixed text from the original sheet. Nothing is computed from them.
- Stored logs address exercises by position (`p3`) and sets by `index`, separately per variant. Import existing
  logs against exactly this file: person `w` against `full`, person `e` against `scaled`.
- `names.historyAliasHits.benchpress` is empty. The page strips a trailing "s" before looking up its alias table,
  so "Bench Press" (weeks 1-2) is never linked to "Bench" (weeks 3-16) for last-week numbers. That is a defect of
  the web app, recorded here, not fixed.
- In the scaled variant several different full exercises share one name ("Assisted Pull Ups" replaces five,
  "KB Swings" two, "Bench Dips" and "Assisted Pull Ups" exist both as `sr` and as `total`). History and
  "this week on" renames are keyed by name, so they are shared across those.
- One superset link is lost in scaled: week 4 day 2 "Pull Ups" was supersetted with Bench; "Assisted Pull Ups" is not.
- The scaled week 16 still carries the note "MAXING NEXT WEEK!" although its lifts are capped at 85%.
