# Workout web app: what it does (spec for Paddle)
Written by one agent from the web app's code at commit 511e67a and checked by a second. **Where the two parts disagree, the second agent's check (the last section) is right; the lines it corrects are marked.**

## summary

Read-only review of workout-web-app (single commit 511e67a). Nothing in either repo was changed and the live site/API was not called. The repo's own test suite was not run (it needs Postgres 16 on a socket plus npm install); instead I copied public/index.html to a scratch folder and executed the page's own script in a stubbed Node sandbox to confirm the computed claims below (targets, suggestions, rename resolution, merge, the Iris transform).

What the app is: one HTML file (public/index.html, 163,552 bytes, built by concatenating parts/p01..p11.txt; the part boundaries are arbitrary byte chunks, not modules) plus one serverless function (api/docs.js). The page holds (a) the 16-week x 3-day program as a JSON literal, (b) a runtime transform that derives Iris's scaled program from Theo's, (c) all logging/timer/suggestion/rename logic in one closure, and (d) a small shim that makes the Vercel API look like the Claude-artifact database it was first written for. The server is a dumb document store: one JSON text row per (person, day) with last-write-wins on a client timestamp.

The logic is sound and portable; almost all of it is pure and can move into a Swift package with golden tests. Things the earlier agent got wrong or left fragile that the port should fix rather than copy (each is detailed with code under features/portingAdvice):
1. Set ids are random per device, so the offline merge appends duplicate sets when two devices both opened the same day (verified: a 2-set plan merged into 3 sets). **[Corrected in "Second agent's check" at the end of this file.]**
2. "Save for this week on" keeps a single {name, from} slot per exercise, so a second week-on rename silently reverts the weeks between the first and second rename to the original name (verified), contradicting the on-screen promise that earlier weeks stay as they are.
3. History ("last week", last-time weight) is matched by displayed name, so a rename cuts the exercise off from its own earlier weeks (verified), and any name with no ASCII letters or digits never gets history at all.
4. Logged data is keyed by exercise position (p0, p1, ...) inside the day, so the stored logs are only meaningful against the exact program order, separately for Theo's and Iris's variant.
5. Identity is hard-coded ('w'/'e', the names Theo and Iris, one access key for the whole app), and Theo's historical spreadsheet numbers are baked into the program JSON (the "log" field). None of that survives "other couples later".
6. One Iris superset label is lost by the transform (week 4 day 2, Pull Ups), and merge can never un-tick or un-delete.

Scratch artifacts (may be cleaned up; regenerate with the command in programDataLocation): prog.json (Theo, 81,575 bytes) and prog-iris.json (Iris, output of the page's own scaling function).

## program

SHAPE (Theo = the literal in the page; verified by enumerating every field)
Program = array of 16 weeks. Week = { t: string, notes: string[], days: Day[3] }.
- t is a static label from the original spreadsheet, in order: May 6, May 13, May 20, May 27, June 3, June 10, June 17, June 24, July 1, July 8, July 15, July 22, July 29, August 5, August 12, August 19. It is display text only; nothing is computed from it.
- Week notes: weeks 14-16 carry "Take less rests betweens sets if you need to cut weight"; week 16 also "MAXING NEXT WEEK!". All others empty.
Day = { notes: string[], ex: Exercise[], alts: Alt[] }. Only one day note exists (week 11 day 3: "No front squats- focus on Deadlift"). 7-13 exercises per day, 465 in total, 1,643 planned sets.
Exercise, common fields: k (kind), n (name), raw (the original spreadsheet line, shown as the plan subtitle with the leading name stripped), optional cue: string[] (extra subtitle lines), optional ssP: true (superset with the previous exercise; 32 uses) / ssN: true (superset with the next; 2 uses), optional log: string[] (21 exercises in weeks 6, 7, 9: Theo's real numbers from his paper sheet, e.g. ["100, 110, 120"] (made up), shown as "Logged on your sheet: ...").
Kinds (counts for Theo):
- "text" (26): only "Dynamic Warm-Up". No sets; a single done toggle.
- "run" (65): conditioning, has count: int (e.g. {"k":"run","n":"15-10s","raw":"15-10s","count":15}); logged with a +/- counter "c of count". Every run has a count.
- "sr" (220): sets x reps. sets: [{ r: string, w?: string }]. r is a string: a number ("5"), "N each leg" (3 sets), or "max" (2 sets, means to failure). w is a fixed prescribed weight, used only by "3 way shoulder series" (w:"5"). Optional bw: number = percent of bodyweight (only "3 pos clean": 50, 55 or 60). "BB Lunge" expresses the same idea only through its cue text "use 60% BW", which the code parses with /use (\d+)% BW/i.
- "pct" (99): percent-of-max lifts. sets: [{ r: string, p: number, p2?: number }], plus max: "clean" | "cleanpull" | "squat" | "bench" | "deadlift" and f: number (multiplier on that max). r is a number string or "AMAP" (22 sets). p values: 50,55,60,65,70,75,80,85,90,95; p2 appears only as p:90,p2:95 (5 sets, week 15 deadlift, "90-95 range"). f is 1 except: Front Squat squat x 0.7; BB Incline Bench bench x 0.8 or 0.85; Close Grip Bench bench x 0.8 or 0.85; Floor Press bench x 0.9. Every pct exercise has a max and every pct set has p. Multi-set groups are already expanded (e.g. "5 x 6 x 70" is five separate {r:"6",p:70} objects).
- "total" (55): a rep total to accumulate in any number of sets: target: int (Abs 125-200, MB Abs, Dips 40-100, Pull Ups, Chin Ups, Negative Pull Ups, "Curls- your choice" 50). No sets array.
Alt (injury swap; 136 in total, never on day 2): { text: "DB Shrugs 5 x 15 for clean", name, sets: int, reps: string, for: string }. "for" is free text and messy ("for clean", "forRDL", "when done", ", 1 x 20 for squat", ""). All alts have sets, so all are addable.
Example pct exercise: {"k":"pct","n":"Front Squat","raw":"Front Squat(use 70% squat max) 5 x 55, 4 x 5 x 70","cue":["use 70% squat max"],"sets":[{"r":"5","p":55},{"r":"5","p":70},{"r":"5","p":70},{"r":"5","p":70},{"r":"5","p":70}],"max":"squat","f":0.7}

IDENTITY RULES THAT LOGGED DATA DEPENDS ON
- A day is addressed as "w{weekIndex}d{dayIndex}", both zero-based (w0d1 = week 1 day 2).
- A program exercise is addressed inside a day's log as "p{index in day.ex}". A user-added exercise is "a{randomId}". A logged set points at its plan row with pi = index into exercise.sets (null for total exercises and for extra sets on exercises with no plan).
- Iris's variant always has the same weeks, days, exercise count and order as Theo's (verified: 465 = 465, alts identical), so p-indices line up, but the exercise at an index may be a different exercise with a different number of planned sets.

IRIS (SCALED) VARIANT
Not stored: computed at page load by the page's scaling function (on a deep copy of Theo's program). First matching rule per exercise wins, in this order (172 of 465 exercises change; kinds become sr 245, pct 74, total 55, run 65, text 26; 1,548 planned sets):
1. The log field is deleted from every exercise.
2. pct with max "clean" (Cleans, Hang Cleans; 16) -> sr "KB Swings", min(original set count, 5) sets of "12", raw "KB Swings {c} x 12 (in place of {original name lowercased})", cue ["in place of {name}", "drive with the hips, arms just guide the bell"].
3. pct with max "cleanpull" (9) -> sr "Hip Thrusts" 4 x "10", cue ["in place of clean pulls"].
4. Any other pct: stays pct with the same max and f, but each set with p > 85 or p2 > 85 gets p = min(p, 85), p2 removed, and r "1" becomes "2"; then any set with p >= 85 and r AMAP becomes r "3". If anything changed, raw is rewritten by three regexes so the text matches (e.g. "5 x 1 x 90-95 range" -> "5 x 2 x 85", "85 x amap" -> "85 x 3"). 15 exercises are affected (Bench 7, Squats 4, Deadlift 4). AMAP sets below 85% stay AMAP.
5. "3 pos clean" -> sr "Goblet Squat", same set count x "10" (bw field dropped).
6. "4 way Neck" -> sr "Glute Bridges" 2 x "15".
7. sr named Weighted Pull Ups / Unweighted Pull Ups / Chin Ups -> sr "Assisted Pull Ups", same set count, reps min(8, first set's reps), cue ["band or assist machine"].
8. total named Pull Ups / Chin Ups / Negative Pull Ups -> total "Assisted Pull Ups", target = round5(target x 0.5).
9. "Dips": total -> total "Bench Dips" target round5(target x 0.6), cue ["or push-ups"]; sr -> sr "Bench Dips" same set count x "10".
10. "Glute Ham Raises" / "Glute Hams" -> renamed "Hamstring Curls" (sets unchanged).
11. total "Abs" / "MB Abs" -> target round5(target x 0.7), raw "{name} {t} reps".
12. "BB Lunge" -> cue ["use 35% BW"] (so the bodyweight percent becomes 35), raw updated.
13. "Goodmornings" / "Weighted Hypers" -> cue appended: "start with the empty bar or no weight and build up slowly".
14. Squat Jumps, Lunge Jumps, Tuck Jumps, Box Jumps, Long Jumps, Single Leg Vertical Jumps -> cue appended: "land softly; fewer sets is fine while you build up".
15. sr "3 way shoulder series" -> every set w "2.5", cue ["warm-up, 2.5 lbs"].
round5(x) = max(5, Math.round(x/5)*5).
Replaced exercises are brand-new objects, so cue and ssP/ssN of the original are dropped; in practice this loses exactly one superset link (week 4 day 2 "Pull Ups" had ssP).
Week notes for Iris: any note containing "cut weight" is removed; week 1 gets a long intro note prepended ("Your version of Theo's summer program: same weeks and days, scaled for you. Add your maxes in Settings (the ••• button) and every set shows a weight. Until then, pick a weight you could lift about 3 more times than the set asks."); every week that has a run (all 16) gets "Runs: go hard but stop when your form slips. Doing two thirds of the count is fine while you build up." appended.
Runs, text, injury swaps, and all other sr exercises are identical to Theo's.

## programDataLocation

Source of truth: the JSON literal inside <script type="application/json" id="prog"> ... </script>. In the built file it is workout-web-app/public/index.html lines 341-909; in the parts it starts at workout-web-app/parts/p02.txt line 170 and ends at workout-web-app/parts/p08.txt line 62 (it spans p02-p08, so always extract from the concatenated file, never from one part).

Theo's program as JSON (run from a scratch directory, not inside the repo):
  node -e 'const h=require("fs").readFileSync("workout-web-app/public/index.html","utf8");const m=h.match(/<script type="application\/json" id="prog">([\s\S]*?)<\/script>/);process.stdout.write(JSON.stringify(JSON.parse(m[1])))' > theo.json
Expected: 16 weeks, 465 exercises, 136 alts, 81,575 bytes when re-serialised compactly. **[Corrected in "Second agent's check" at the end of this file.]**

Iris's program: there is no stored copy. It is produced by the scaling function at workout-web-app/parts/p08.txt lines 67-90 (index.html 914-937). The function is self-contained (needs only its argument), so slice the text from "function for" + the name + "(src)" up to "const P=WHO" out of index.html, wrap it with new Function(text + ";return " + its name)(), call it on the parsed Theo JSON and write the result. Expected: 465 exercises, kinds sr 245 / pct 74 / total 55 / run 65 / text 26, 84,693 bytes compact. **[Corrected in "Second agent's check" at the end of this file.]**

Both outputs currently exist as prog.json and prog-iris.json, with the generator at iris.mjs (scratch space, may be cleared).

Recommendation: commit both JSON files as resources of the Swift core package and treat them as data, with a test that pins their exercise counts and a few known rows. Do not re-implement the scaling function in Swift; its regex rewrites of the raw text are the fragile part and it only ever needs to run once.

## features

[
 {
  "name": "Two people, two programs, one page",
  "behavior": "The page runs as Theo ('w') or Iris ('e'), chosen by localStorage key lifts.who (default w; a link ending #for=iris or #for=theo sets it). Iris gets the scaled program, her own local storage namespace and her own server rows, a purple tint instead of blue, the eyebrow text 'Iris \u00b7 Summer program' instead of 'Sprint Football Summer', and the rename feature. A top-right button reads 'For Iris' (or 'Switch to Theo'); the first tap arms it for 4 s ('Tap again to switch'), the second saves pending changes (waits at most 4 s), flips lifts.who and reloads. In Settings, the Clean and Clean pull max rows are hidden for Iris and the help text differs.",
  "source": "parts/p02.txt:82-96 (who), 155-169 (switch button), 21-29 (settings rows); parts/p08.txt:65, 91-93"
 },
 {
  "name": "Week and day navigation",
  "behavior": "Header 'Week N' with the week label (e.g. 'May 6') beside it; a horizontally scrolling row of pills W1..W16, the current one highlighted and centred, each with a green dot if any of its 3 days has logged data. Below, a 3-way segmented control Day 1 / Day 2 / Day 3, each with a dot if logged. Under it a one-line subtitle listing the first three percent-based lifts of the day (e.g. 'Deadlift, Cleanpulls, Front Squat'). Changing week keeps the selected day index and scrolls to top. The current week/day is remembered on the device only (not synced). A day counts as logged when any exercise is marked done, has a run count above 0, has any set ticked, or the day has any timer entry.",
  "source": "parts/p08.txt:117, 158-160; parts/p09.txt:1-4, 11-16; parts/p10.txt:59, 62"
 },
 {
  "name": "Session date",
  "behavior": "Each day has one date (local calendar date string YYYY-MM-DD, empty until set) shown in a Date row with a date picker and a 'Today' button. Picking a date or tapping Today saves immediately. The date is set to today automatically, only if still empty, when: a set timer is started, a set is ticked (both show the toast 'Date set to today'), a run counter is changed, or a text exercise is marked done (no toast). It is never changed automatically once set. Last-week references show this date as e.g. 'Mon, Dec 14'.",
  "source": "parts/p09.txt:16; parts/p10.txt:13, 26, 63, 82-83, 91, 100"
 },
 {
  "name": "Day view contents and order",
  "behavior": "Top to bottom: day tabs, lift subtitle, Date row, week notes then day notes as tinted callouts, a hint 'Add your maxes to see target weights. [Add maxes]' while no max above 0 is saved, one card per exercise (program exercises in order, then exercises the user added), a 'More' group containing: Injury swaps (collapsed, with count; hidden if the day has none), Add an exercise, Timed sets and rests (open when it has entries), Notes for the day (open when a note exists); then a one-line sync status. A floating timer bar is fixed at the bottom.",
  "source": "parts/p09.txt:11-29"
 },
 {
  "name": "Exercise card header",
  "behavior": "Title = display name (see renames). Subtitle lines in order: 'Was {original}' plus ' \u00b7 this day only' when renamed (or 'Original name kept for this day' when a day-level name restores the original over a week-level rename); the plan text = the raw spreadsheet line with the exercise name stripped from its start when it begins with it (e.g. '8 x 50, 5 x 60, 5 x 6 x 70'; hidden for added exercises); 'Uses 70% of your squat max' when the multiplier f is not 1; each cue; 'Superset with {name}' for each linked neighbour (previous if this has ssP or the previous has ssN; next if this has ssN or the next has ssP; uses display names); 'Logged on your sheet: ...' for Theo's embedded sheet numbers; 'Added' or 'Added \u00b7 {for}' for added exercises. A round \u2022\u2022\u2022 button toggles the card's expanded state (not persisted).",
  "source": "parts/p09.txt:30-31, 82-99"
 },
 {
  "name": "Logging per set (pct and sr exercises)",
  "behavior": "One row per set: a numbered circle, a weight field (suffix = unit), a reps field (suffix 'reps'), a round tick button, and under them a tappable caption. Weights and reps are stored exactly as typed, as strings. Nothing is stored for an exercise until the user first touches it; until then rows are virtual copies of the plan. Typing saves locally at once and queues the day for sync after a 700 ms pause. Focusing a filled field selects its contents. Caption parts joined by ' \u00b7 ': the target text ('5 reps', '1 rep', 'as many as you can' for AMAP, 'to failure' for max, '5 each leg', then '70%' or '90\u201395%' for pct), the target weight in bold ('210 lb' or '330\u2013345 lb'), 'set m:ss' and 'rest m:ss' if timed, the set's note in quotes cut to 40 characters, and when the card is expanded and the set has no note, 'Note or remove'. Tapping the caption opens an extra row with a note field and a red 'Remove set' (needs a second tap within 3.5 s, 'Tap to confirm'); any set can be removed, including planned ones. Expanded cards show 'Add set', which appends a set that copies the plan row of the current last set.", **[Corrected in "Second agent's check" at the end of this file.]**
  "source": "parts/p08.txt:138-148; parts/p09.txt:113-134; parts/p10.txt:67, 80-81, 95-98, 102"
 },
 {
  "name": "Ticking a set (prefill rules)",
  "behavior": "Tapping the tick on an un-ticked set: if weight is empty and a suggestion exists it is written into the weight field; if reps is empty it becomes the plan's reps when numeric, N for 'N each leg', or last time's reps for that set position when the plan has no reps (AMAP/max stay empty); the set is marked done; the date is set if empty; the rest timer starts (see timer). Tapping the tick on a ticked set un-ticks it (weight and reps stay), except within 900 ms of the tick, which is ignored as a double tap. Un-ticking does not stop the rest timer or remove timer entries. Ticked rows show the fields flat and the tick filled green.",
  "source": "parts/p10.txt:16-33, 65"
 },
 {
  "name": "Target weight from maxes",
  "behavior": "Settings hold one-rep maxes (clean, clean pull, squat, bench, deadlift), bodyweight, a unit label (lb or kg, default lb) and a rounding step (1, 2.5, 5 or 10, default 5). For a pct set: base = max named by the exercise x its multiplier f; clean pull falls back to the clean max when empty; target = round(base x p / 100) to the nearest step (and a second value for p2, shown as a range). For exercises with a bodyweight percent (bw field, or a cue matching 'use N% BW'): target = round(bodyweight x N / 100), and this replaces any percent target. A set with a fixed plan weight (w) uses that number as is. No max, no target. Verified examples with squat 300, clean 185, bodyweight 168, step 5: Squat 50/60/70% = 150/180/210; Front Squat (f 0.7) 55/70% = 115/145; Cleanpulls with no clean-pull max 50% = 95; 3 pos clean 50% BW = 85; BB Lunge 60% BW = 100; Deadlift 365 at 90\u201395% = '330\u2013345 lb'. Changing the unit only changes the label; nothing is converted.",
  "source": "parts/p08.txt:118-135; parts/p02.txt:19-35"
 },
 {
  "name": "Suggested weight (the tinted placeholder)",
  "behavior": "Each weight field shows a suggestion as its placeholder (tinted when the field is empty), or '\u2013' when there is none. It is recomputed for the whole card as the user types a weight. Priority: (1) an earlier ticked set today, (2) the target from maxes, (3) last time.\n(1) Earlier set today: not used if the current set has a fixed plan weight. Look backwards from the current set for the nearest set that is ticked and has a weight above 0. For a pct exercise where both that set and the current set have a percent: if the weight lifted equals that set's own target exactly, skip this rule (fall through to the target); else if the percents differ suggest round(weight / thatPercent x thisPercent); else suggest the same weight. For other exercises suggest the same weight.\n(2) Target: the computed target weight if there is one.\n(3) Last time (see the last-week feature for how the earlier session is found): take last time's sets that have a weight above 0. If both exercises are pct and the current set has a percent and at least one of those sets had a percent: same position and same percent -> that exact weight; otherwise the lower median of last time's weights at this percent; otherwise take the nearest percent used last time (on a tie the higher one) and scale its lower median: round(median / thatPercent x thisPercent). Otherwise (not pct): the weight at the same position last time; if this position is past the end of last time's sets, last time's final weight; otherwise nothing.\nVerified: squat max 300, set 1 (50%, target 150) ticked at 160 -> sets at 60% suggest 190 and 70% suggest 225; ticked at exactly 150 -> 180 and 210 (the targets); with no maxes and 100 at 50% -> 120 and 140. Last week 100@50, 120@60, 140,140,140,145,145@70; this week's plan 50, 65, 75,75,... with no maxes -> '100', 130, 150, 150...",
  "source": "parts/p09.txt:54-81"
 },
 {
  "name": "Last week's sets (read-only reference)",
  "behavior": "Under each exercise header, a small block shows the most recent earlier session of the same exercise. Search order: weeks before the current one, nearest first; inside a week the same day number first, then the other days in ascending order; inside a day, program and added exercises whose display name matches after normalising (lowercase, drop everything except a-z and 0-9, drop one trailing 's', then aliases backsquat->squat, benchpress->bench, curlsyourchoice->curlsofchoice, glutehamraise->gluteham, dbinclinebench->dbincline). The first match that has any data wins (any set with weight, reps, tick or note; run count above 0; done; or an exercise note). Header: 'Last week' if it is exactly the previous week, else 'Week N'; right side: the session date as short weekday, month, day, or 'Day N' when no date. Body for set exercises: sets up to the last one with a weight or reps, each as 'w\u00d7r', 'w lb', 'r reps' or '\u2013', joined by ' \u00b7 ', with the unit appended once if weights are shown. For runs: 'c of count done'. For text: 'Done'. Then the exercise note and set notes joined by ' \u00b7 ', cut to 140 characters, in quotes. Nothing is shown when there is no body and no notes. Matching uses the displayed (possibly renamed) name on both sides, so a renamed exercise does not find sessions logged under the old name (verified).", **[Corrected in "Second agent's check" at the end of this file.]**
  "source": "parts/p09.txt:33-52"
 },
 {
  "name": "Total exercises (Abs, Dips, Pull Ups...)",
  "behavior": "Start with one empty set row with no plan (reps placeholder '\u2013', or last time's reps for that position); 'Add set' adds more. Under the rows: '{sum} of {target} reps' and a progress bar capped at 100%, where sum = whole-number reps of ticked sets only. Ticking with empty reps leaves reps empty (adds 0).", **[Corrected in "Second agent's check" at the end of this file.]**
  "source": "parts/p08.txt:142-143; parts/p09.txt:106-110, 126"
 },
 {
  "name": "Runs and warm-up",
  "behavior": "Run exercises show a large counter 'c of N' with \u2212 and + buttons (never below 0, may exceed N) and a progress bar capped at 100%. The text exercise (Dynamic Warm-Up) shows a single 'Mark done' / 'Done' toggle. Neither has set rows or takes part in the timer's 'next set'. Both have the exercise note and, for Iris, rename.",
  "source": "parts/p09.txt:101-105, 130; parts/p10.txt:82-83"
 },
 {
  "name": "Notes",
  "behavior": "Three levels, all free text, all saved as typed with a 700 ms sync debounce: a note per set (inside the set's extra row; shown in the caption), a note per exercise (a text area shown when the card is expanded or already has a note), and a note for the day ('Notes for the day', placeholder 'How it went, how you felt'). All appear in the CSV; exercise and set notes appear in next week's reference block.",
  "source": "parts/p09.txt:25, 124, 132; parts/p10.txt:92, 94-98"
 },
 {
  "name": "Set and rest timer",
  "behavior": "A persistent bar with a count-up clock. Three states, stored on the device only (not synced): idle, set, break; each non-idle state stores its start time, the day key, exercise key, set id and a label '{display name} \u00b7 set N'.\nIdle: 'Up next {label}' and 'Start set' (or 'This day / All sets saved', disabled). Next set = the first un-ticked set after the last timed set in day order, wrapping to the first un-ticked set of the day; only pct, sr and total sets count.\nStart (bar button, or tapping a set's number circle): if resting, the rest is ended and logged first; if another set is being timed, toast 'Finish or stop {label} first'; a ticked set gives 'That set is already saved'. Sets the date if empty.\nSet state: 'Lifting {label}', button 'Done \u00b7 start rest' and a \u2715 that needs a second tap ('Stop timer?') and discards without logging. 'Done \u00b7 start rest' ticks that set exactly as the tick button does (jumping the view to the timer's day if the user navigated away).\nTicking any set, by either route: if a set timer was running on that set, a 'set' entry {start, end} is logged; if it was running on a different set, that other set gets the entry with note 'ended when {label} was saved'; if a rest was running it is ended and logged; then a rest starts for the ticked set.\nBreak state: 'Resting after {label}', buttons 'End rest' (logs a 'break' entry and returns to idle, remembering the last set) and 'Next set' (ends the rest and starts timing the next set), plus rest-goal chips 1:00, 1:30, 2:00, 3:00, 4:00 (default 2:00; the choice is a synced setting). When the rest reaches the goal the clock turns orange and the phone vibrates once (200, 100, 200 ms).\nLimits: a set or rest longer than 30 minutes is not logged; a timer started more than 3 hours ago is reset to idle on launch or when the app returns to the foreground; bar buttons ignore taps within 500 ms of the previous one; the screen is kept awake while a timer runs. Elapsed time is always now minus the stored start, so it survives reloads.",
  "source": "parts/p09.txt:148-149; parts/p10.txt:1-54, 104-112"
 },
 {
  "name": "Timed sets and rests list",
  "behavior": "Per day, a list of timer entries {type set|break, start ms, end ms, exercise key, set id, label, optional note}. Shows three totals: total (earliest start to latest end), lifting (sum of sets), resting (sum of rests); then each entry with a coloured dot, the label ('Rest after {label}' for rests), start clock time, optional note, duration, and Delete (second tap 'Confirm'). When empty it shows a how-to sentence. A set's caption shows its first set entry and first rest entry.",
  "source": "parts/p09.txt:135-145; parts/p10.txt:87"
 },
 {
  "name": "Injury swaps and added exercises",
  "behavior": "'Injury swaps' lists the day's alternatives as written on the sheet, each with Add. 'Add an exercise' takes a name (required), sets (default 3, capped at 20) and reps (free text, may be empty). Either creates an added exercise stored in that day only: {id, for, e:{k:'sr', n, sets:[{r}]}}; it appears after the program exercises, behaves like a sets-and-reps exercise, shows 'Added' (plus the swap's 'for' text), and when expanded offers 'Remove exercise' (second tap to confirm; deletes its sets too). Toasts: 'Added {name}', 'Exercise removed'.",
  "source": "parts/p09.txt:22-23; parts/p10.txt:84-86, 89"
 },
 {
  "name": "Renames (Iris only)",
  "behavior": "Only when running as Iris. An expanded card shows 'Rename'. It opens a text field prefilled with the current display name (max 60 characters; whitespace collapsed and trimmed; empty does nothing) with 'Save for this day' (also the Enter key), 'Save for this week on' (not offered for added exercises), 'Cancel', and the hint 'This week on renames {original} on every day it appears from week N. Earlier weeks and your logged sets stay as they are.'\nDisplay name resolution: the day's own name if set, else the week-on name if one applies, else the program name.\nSave for this day: stores the name on that day's record for that exercise (field nm); if the typed text equals what would show anyway (week-on name or original) the day name is cleared instead. Toast 'Renamed for this day'. Typing the original name while a week-on rename is active stores it as a day name, shown with 'Original name kept for this day'.\nSave for this week on: stores, in synced settings, names[key] = {n: name, from: current week index}, where key = original program name lowercased, stripped to a-z0-9, minus one trailing 's'. It therefore applies to every exercise with that key on every day of the current and later weeks; earlier weeks keep the original. Typing the original name clears the entry. Any day name on the current day for that exercise is cleared. Toast 'Renamed from week N on' or 'Back to the original name'. Older data may hold a plain string instead of an object, meaning all weeks.\nUndo: when a day name exists the button reads 'Undo this day's name' and clears just that; otherwise, when a week-on name applies, it reads 'Use original name' and removes the week-on rename entirely, for all weeks. Toast 'Name changed back'.\nDefects to fix in the port: only one {n, from} is kept per exercise, so renaming again from a later week makes the weeks in between show the original name again (verified: rename from week 3, then from week 6 -> weeks 3-5 revert); and history matching follows the displayed name (see last week's sets).",
  "source": "parts/p09.txt:5-10, 92-98; parts/p10.txt:69-79, 93, 101"
 },
 {
  "name": "Settings sheet",
  "behavior": "Opened by the \u2022\u2022\u2022 button in the header or the 'Add maxes' hint. Sections: One-rep maxes (Clean, Clean pull with placeholder 'Uses clean', Squat, Bench, Deadlift, Bodyweight; decimal fields saved as typed strings on every keystroke), Units (unit lb/kg; 'Round targets to' 1/2.5/5/10; note that changing the unit converts nothing), Your data (CSV and backup, download or copy; long sync status sentence), This device (copy link for another device, lock, unlock), Restore a backup. Closing re-renders the day so targets update. Settings are one synced document per person: {maxes:{clean,cleanpull,squat,bench,deadlift}, bw, round, unit, rest, names, u}.",
  "source": "parts/p02.txt:16-59; parts/p10.txt:119-129"
 },
 {
  "name": "CSV export and JSON backup/restore",
  "behavior": "CSV columns: Week, Week of, Day, Date, Exercise, Set, Target, Target weight, Weight, Reps, Saved, Set time, Rest after, Set note, Exercise note. Days sorted by week then day; one row per set that has any data (exercise note only on the first row), one row for a run/text exercise with data (count in Reps, 'yes' in Saved), a row for an exercise that has only a note, and a 'Day note' row. Exercise names are the display names. Standard quoting. File name sprint-football-log-YYYY-MM-DD.csv.\nBackup: pretty JSON {app:'sfs', v:1, saved: ISO time, settings, sessions}; file name sprint-football-backup-YYYY-MM-DD.json.\nRestore (file or pasted text, second tap to confirm): rejects anything without app 'sfs' and sessions; saves the current state to a local undo list; replaces settings; replaces each day present in the backup (valid week, day 0-2) and stamps everything as changed now so it uploads; days not in the backup are untouched.", **[Corrected in "Second agent's check" at the end of this file.]**
  "source": "parts/p10.txt:130-153; parts/p11.txt:1-9"
 },
 {
  "name": "Sync status line",
  "behavior": "A line at the bottom of the day and a longer sentence in Settings. Short forms: 'Saved online' (connected, nothing pending), 'Saved on phone \u00b7 syncing' (connected, changes waiting for the next batch), 'Saved on this phone. Connecting\u2026', 'Saved on this phone \u00b7 syncs when online' (last attempt failed), 'Saved on this phone' (no key / local only). A toast warns once if the device storage is full.",
  "source": "parts/p11.txt:15-23; parts/p08.txt:102"
 },
 {
  "name": "Lock screen and device linking (web only)",
  "behavior": "Web only, and not carried into Pond: before it syncs, the page asks which of the two people is using it and for the app's access key, and it can instead be used on one phone without syncing. When the server refuses the key, syncing stops and the page asks again. How the web app protects and reaches its own server is deliberately not described in this repository.",
  "source": "parts/p02.txt:82-152; parts/p11.txt:86-98"
 },
 {
  "name": "Offline first",
  "behavior": "The whole state for a person is kept on the device and every change is written there synchronously before any network use; the app is fully usable with no connection or no key. A service worker caches the page and serves the saved copy if the network takes over 2.5 s. Days changed while offline are remembered in a persisted list and uploaded later.",
  "source": "parts/p08.txt:95-104; parts/p11.txt:12-14, 26; public/sw.js:1-13"
 }
]

## storageAndSync

LOCAL STORAGE (browser localStorage; Iris's keys use prefix 'sfs.e.' where Theo's use 'sfs.')
- lifts.key: the access key. lifts.who: 'w' or 'e'. sessionStorage lifts.local = '1': use without syncing for this browser session.
- sfs.v1 / sfs.e.v1: the whole state, one JSON object:
  { v: 1,
    settings: { maxes: {clean, cleanpull, squat, bench, deadlift: strings as typed}, bw: string, round: '1'|'2.5'|'5'|'10' (default '5'), unit: 'lb'|'kg', rest: seconds (default 120), names?: { key: {n, from} | string | '' }, u: ms },
    sessions: { 'w{W}d{D}': Session },
    timer: { mode: 'idle'|'set'|'break', a: start ms, k: day key, ex: exercise key, sid: set id, lab: label },   // device only
    view: { w, d } }                                                                                           // device only
  Session = { date: 'YYYY-MM-DD' or '', note: string, u: ms of last change,
    ex: { 'p{i}' or 'a{id}': { note: string, c: run count, done: bool (text exercises), nm?: day-level rename, sets: [ { id: string, pi: plan set index or null, w: string, r: string, done: bool, note: string } ] } },
    add: [ { id, for: string, e: { k: 'sr', n: name, sets: [ { r: string } ] } } ],
    log: [ { t: 'set'|'break', a: start ms, b: end ms, ex: exercise key, sid: set id, lab: string, note?: string } ] }
  Set ids are 's' + 7 random base-36 characters, generated on each device when an exercise is first touched (older rows have 7 characters with no prefix). An exercise record is created with all its planned sets at once.
- sfs.dirty / sfs.e.dirty: { docId: 1 } for documents not yet confirmed by the server ('settings' or a day key).
- sfs.prev / sfs.e.prev: up to 40 entries { id, at, o } holding the local copy that was about to be replaced by a newer server copy or by a restore. It is write-only: nothing in the UI reads it back.

SERVER API (api/docs.js, the only data endpoint: /api/docs)
- Access: every request carries the web app's access key; without a valid key the server refuses the request and the page shows its lock screen. (How that key is set up and checked is left out of this repository on purpose.)
- Person: query p = 'w' or 'e'; missing p means 'w' (for old pages); anything else is 400 {error:'bad person'}.
- Document ids must match /^(settings|w\d{1,2}d\d)$/.
- GET /api/docs?p=e -> 200 { docs: [ { id, j, u } ] } with j = the document as a JSON string and u = number. All of that person's rows, every time; there is no 'changed since'.
- PUT /api/docs?p=e with body { docs: [ { id, j, u } ] } (1 to 60 items) -> 200 { ok: true, docs: [ { id, u } ] } where u is what the server now holds for each id. Legacy single form: PUT /api/docs?id=w1d2 with body { j, u } -> { ok, id, u }.
- Validation (any failure rejects the whole request with 400 'bad body' or 'bad id'): j is a string of at most 500,000 characters that parses as JSON; u is a number, 0 <= u <= server now + 30 days; duplicates of one id in a batch are collapsed to the highest u.
- Conflict rule, one SQL statement: an incoming document replaces the stored one only if incoming u >= stored u and (text or u differs). Otherwise the stored row stays and its u is returned. Whole-document last-write-wins on the client's clock; the server never merges.
- History: the first time a stored row is replaced on a given UTC date, the row as it was before is copied into hist under (p, id, day); later replacements that day do not overwrite it. A brand-new row has no history entry until its first change. Nothing reads hist.

- Other: 405 for other methods, 500 {error:'server'} on database failure; Cache-Control no-store.
- Tables (Postgres):
  docs (p text, id text, j text, u bigint, at bigint, PRIMARY KEY (p, id))
  hist (p text, id text, day text, j text, u bigint, at bigint, PRIMARY KEY (p, id, day))
  u = client change time in ms, at = server write time in ms.

CLIENT SYNC PROTOCOL (parts/p11.txt:12-76, shim at parts/p02.txt:97-121)
- Every edit stamps the document's u with the device clock, writes local storage, and marks the id dirty.
- Upload batching: the first dirty mark starts one 3-minute timer (not restarted by later edits); when it fires all dirty documents go up in one PUT (at most settings + 48 days, under the 60 limit). Typing in text fields waits 700 ms before joining the queue; the dirty mark itself is saved immediately.
- Immediate flush, skipping the timer: when the page is hidden or unloaded, when it becomes visible again (pull first, then flush), on the browser 'online' event, before switching person, and right after the first successful pull following a launch. **[Corrected in "Second agent's check" at the end of this file.]**
- After a PUT: for each document, if the server's u equals the u sent and the local copy has not changed since, the dirty mark is cleared; if the server's u differs, the server has something newer, so the mark stays and a pull follows.
- Failure: 20 s timeout per request; on failure status becomes 'offline' and it retries after 2 s, doubling up to 60 s, reset on success or on 'online'. A 401 stops syncing and shows the lock screen.
- Pull = GET all documents: on launch, on becoming visible, after a PUT that found newer data, and every 60 s while the page is visible and the user touched it within the last 10 minutes.
- Applying a pull, per document: remember the server's u. If server u > local u (or there is no local copy): if the local copy is dirty it is first saved to the undo list, then
  - a day is merged (below) and re-queued for upload; a clean day is simply replaced;
  - settings are replaced by the server copy, except that local rename entries are laid over the server's (local wins per key) when local settings were dirty; other local settings edits are lost.
  If server u <= local u nothing is taken. After the first real pull, every local document whose u is greater than the server's known u is marked dirty; this is how a phone re-uploads anything the server is missing. **[Corrected in "Second agent's check" at the end of this file.]**
  The screen is re-rendered unless the current day changed while a field in it has focus.
- Day merge (local dirty, server newer): start from the server copy; date and note: server's unless empty; exercises: union by key; for an exercise on both sides: note server's unless empty, run count the larger, done if either, day rename the local one if defined; sets matched by id: a set on only one side is kept, on both sides the one with the higher score wins (ticked 4, weight 1, reps 1, note 1; tie -> server), local-only sets are appended after the server's; added exercises: union by id; timer entries: union by (type, start, set id), sorted by start; u = max(now, server u + 1).
  Consequences: a removed set or an un-tick cannot win a merge; and because set ids are random per device, two devices that each opened the same untouched day produce two full sets of rows after a merge (verified with a 2-set plan becoming 3 rows). **[Corrected in "Second agent's check" at the end of this file.]**

## existingData

Not fetched. From the code and docs:

Where it is: the web app's own Postgres database. Table docs holds the live copy, one row per (p, id): p = 'w' (Theo) or 'e' (Iris); id = 'settings' or 'w{week 0-15}d{day 0-2}'; j = the JSON text of that settings object or day session, in exactly the shapes listed under storageAndSync; u = the client's last-change time in ms; at = server write time. Table hist holds, per (p, id, UTC date), the version that existed before the first change on that date. At most 49 rows per person.

How much: the app was created on Dec 18, 2026 and Iris's side on Dec 19 (NOTES.md), so the real data is a few days of sessions plus each person's maxes, bodyweight, rest goal and Iris's rename map. One person's rows may include an earlier seed from a backup. The fixtures in tests/fixtures are stated by the README to be made-up sample data.

Other copies: (1) each phone's browser storage holds a full copy and possibly days never uploaded (keys sfs.v1, sfs.e.v1, and the dirty lists); the Home Screen web app and Safari keep separate storage on iOS; (2) an older storage copy kept as a backup; (3) the original Claude artifact page and its storage, kept untouched; (4) any JSON backups the users downloaded.

Separately, Theo's historical numbers from his paper sheet are embedded in the program JSON itself as the log field on 21 exercises (weeks 6, 7 and 9). That is personal data living in what looks like shared program data.

How a native app could import later:
1. Before the import, have both people open the web app online on every device they used until the status reads 'Saved online', so no device still holds unsent days (NOTES.md lists a known case where an old open page will not re-upload until reopened).
2. Read both people's rows, through the web app's own API (one request per person returns every row with j and u) or straight from the docs table. Also export hist once as a safety copy.
3. Map 'w' and 'e' to the two super-app user ids, and record which program variant each row belongs to (w = full, e = scaled). The day sessions only make sense against that variant, because exercises are stored by position (p0, p1, ...) and sets by plan index (pi). The import must run against the exact committed program JSON for that variant; assert that every p-index and pi found in the data exists in it.
4. Keep weights and reps as the strings they are. Keep u as the document's change time so the same last-write-wins rule can continue. Day rename fields (ex.*.nm) and settings.names carry over as they are; names values may be '', a plain string, or {n, from}.
5. The timer and view objects are device-only and are not on the server; nothing to import.
The backup JSON format ({app:'sfs', v:1, settings, sessions}) is an equally good import source per person and could be accepted by the native app as a manual import path.

## portingAdvice

[
 "Split it three ways. (1) A pure Swift package (no SwiftUI, no Foundation networking) holding: the program model and the two committed JSON resources; target calculation; the suggestion engine; history lookup; rename resolution; the timer as a state machine that takes 'now' as an argument; the session reducer (tick, un-tick, add/remove set, add/remove exercise, run counter); the day merge; the sync queue (dirty set, what to send, how to apply a pull) behind a transport protocol; CSV export. All of this is plain data in, data out, and can be compiled and tested with the Linux Swift toolchain at /opt/swift/usr/bin/swift. (2) A thin SwiftUI layer that only renders state and sends actions; keep it small because it can only be compiled on the Mac or paid CI. (3) A server module in the super-app backend, tested in TypeScript.",
 "Turn the behaviours in this spec into golden tests before writing the Swift. The fastest route is to run the existing JavaScript once to produce expected outputs: the sandbox approach used for this review (evaluate the page's script with a stubbed document and call target, suggestW, lastTime, mergeDay, dispName) can emit a JSON file of inputs and expected outputs that the Swift tests then replay. The verified examples in the features list are a starting set.",
 "Ship both program variants as data. Generate Iris's JSON once with the page's own scaling function and commit it next to Theo's; do not port that function or its regex rewrites. Make 'which variant' a per-user setting rather than a consequence of who the user is, so another couple can pick either.",
 "Give program exercises and planned sets stable ids in the JSON (for example week-day-index based ids assigned once) and have the importer translate the existing positional keys (p3, pi 2) to them. Then derive the id of a planned set deterministically from the exercise id and plan index instead of a random string. This removes the duplicate-set merge defect at its cause and makes it safe to ever edit the program. Keep random ids only for sets and exercises the user adds.",
 "Fix renames instead of copying them: store week-on renames as a list of {from, name} per exercise so a later rename does not undo an earlier one for the weeks in between, and decide explicitly whether history follows the exercise or the label (see open questions). If history should follow the exercise, match on the stable exercise identity plus the existing alias table rather than on the displayed text. Use a Unicode-aware normaliser: the current one keeps only a-z and 0-9, so a name written in another script normalises to nothing and never matches.",
 "Match the arithmetic exactly, because users will compare against the web app during the changeover: rounding is round-half-up of (value / step) times step with step from settings (default 5 if unparseable); the median is the lower median (index (n-1)/2 with integer division of the sorted values); nearest-percent ties prefer the higher percent; weights print with no trailing '.0' (135, 132.5); 'on target' is an exact numeric equality between the typed weight and the computed target; weights and reps stay strings and are parsed leniently only for arithmetic (leading number, as parseFloat/parseInt do).",
 "Server module: reuse the document model, it is proven and tiny. One table keyed (user_id, doc_id) with the JSON, the client change time and a server time, plus the same first-version-of-the-day history table. Keep the batch PUT that returns what the server now holds, and the rule 'replace only if incoming is as new or newer and different'. Change two things: take the user from Pond's own session (nothing of the web app's access scheme carries over); and add a 'changed since' cursor (server time) to the GET so a poll does not download every row. Port tests/apitest.mjs as the module's test list; its cases (older copy refused, equal time with new text accepted, duplicates in a batch, far-future time rejected, parallel saves) are the contract.",
 "Consider moving the merge to the server later, but do not start there. Day-level last-write-wins with a client-side merge is what exists and is what the data was written under. If two phones per person become normal, per-set change times are the real fix; the stable set ids above make that possible without another migration.",
 "Timer on iOS: keep the model as stored timestamps (it already is), never a running counter, so it survives suspension. Replace the vibrate-while-open behaviour with a local notification scheduled for start + rest goal when a rest begins and cancelled when it ends; replace the wake lock with the idle-timer flag while a timer is active. Keep the 30-minute cap on logged durations and the 3-hour stale reset; they are what keeps forgotten timers out of the totals.",
 "Drop entirely: the lock screen, access key, link sharing and lock/unlock rows; the person switch button and its reload; the service worker, manifest and api/icon.js; the window.claude shim and the single-document PUT path that exists only for old open pages; the old-storage recovery tool and the seed file; the copy-to-clipboard fallbacks for export (use the share sheet); the local undo list that nothing reads. Keep CSV export and a JSON import that accepts the existing backup format.",
 "Do not carry the 'log' field ('Logged on your sheet') in shared program data. If Theo wants those numbers, import them as his own history or as notes on his account.",
 "Pitfalls when porting behaviour: a set is not stored until first touched, and the UI shows virtual rows until then, so 'has this day been logged' must use the same definition as dayHas or the week dots will differ; ticking a set always starts a rest and may write a timer entry for a different set; un-tick is ignored for 900 ms after a tick; the date auto-fills only when empty and uses the device's local calendar day; the unit is a label only; the Clean pull max silently falls back to Clean; a bodyweight percent overrides a percent-of-max target; the suggestion for a set with a fixed plan weight is always that weight; Iris's days have different set counts from Theo's at the same position, so nothing may assume the two variants are interchangeable for one user's data.",
 "Scope note for the owner's 'find what the earlier agent did wrong' request: in this repo the faults are in design choices listed above (positional keys, random set ids, single-slot renames, name-based history, hard-coded people, one key for both people), not in the arithmetic, which behaved as documented in every case I executed. The API's validation and conflict handling are careful and worth keeping."
]

## openQuestions

[
 "Is a rename a new label for the same exercise (history and last-week numbers should carry across) or a substitution with a different exercise (history should start fresh)? The web app behaves as the second, apparently by accident of matching on displayed text. The answer decides how history lookup is keyed in the port.",
 "Should 'Use original name' remove a week-on rename for all weeks (current behaviour) or only from the current week onward, which is what the rename hint implies?",
 "Should renames stay Iris-only? The restriction is a single hard-coded check on who is logged in; nothing else about the feature is specific to her.",
 "How are programs assigned once there are other couples: does each user pick full or scaled, and is the Sprint Football program the only one? The week labels (May 6 ... August 19) are fixed text from the original sheet and do not match when anyone is actually training; should the native app show real dates from a per-user start date instead?",
 "Changeover: will the web app be frozen at import time, or must both run for a while? Running both means two-way sync between two stores keyed differently, which I would avoid; a one-time import after both phones show 'Saved online' is much safer. I could not check whether any device still holds unsent days, since that lives only in each phone's browser storage.",
 "Should each partner be able to see the other's log (read-only) inside the couples app? Today either person can switch to the other's side of the web app and edit it.",
 "Are Theo's embedded sheet numbers (the 'Logged on your sheet' lines in weeks 6, 7 and 9) still wanted, and if so as his private history rather than as part of the program?",
 "Should kg be a real unit with conversion, or remain a label? Iris's fixed warm-up weight is written as '2.5 lbs' in the cue text regardless of the unit setting.",
 "Is rest-over alerting wanted when the phone is locked (local notification, possibly a Live Activity)? The web app can only vibrate while open, and NOTES.md says it was never tested on a real iPhone, so there is no established behaviour to match.",
 "Do two devices per person matter (iPhone plus iPad, or a reinstall mid-day)? If yes, per-set merging should be designed in from the start; if one phone each is the norm, day-level last-write-wins is enough.",
 "The repo's tests were not run in this review (they need a local Postgres 16 and npm packages). Whoever builds the server module should run them once against the original before porting the cases, to confirm the README's claim of 36 + 22 + 19 passing checks."
]

# Second agent's check

## corrections

[
 {
  "claim": "Duplicate-set merge defect: \"verified: a 2-set plan merged into 3 sets\" / \"two devices that each opened the same untouched day produce two full sets of rows after a merge (verified with a 2-set plan becoming 3 rows)\".",
  "problem": "The defect is real but the verification did not test the case described. The first agent's fixture (t2.mjs, not kept) gave both sides a shared set id 'a' (local [a,c], server [a,b]), which is why it got 3 rows. Two devices never share ids: uid() is `'s'+Math.random().toString(36).slice(2,9)` (index.html:945).",
  "correct": "With disjoint ids every planned set is doubled: I ran the page's mergeDay with local [sA,sB] and server [sC,sD] and got 4 rows (sC, sD, sA, sB), because it matches by id only: `const i=rs.findIndex(t=>t.id===ls.id);if(i<0)rs.push(ls)` (parts/p11.txt:45). Also state the precondition: the merge only runs when the local day is dirty AND the server's u is higher (`if(ru>lu)` ... `if(lo&&dirty[id]){S.sessions[id]=mergeDay(lo,o)`, p11.txt:54-56). In the opposite order (local u higher) nothing is merged and the local day replaces the server row whole."
 },
 {
  "claim": "History matching applies the aliases \"backsquat->squat, benchpress->bench, curlsyourchoice->curlsofchoice, glutehamraise->gluteham, dbinclinebench->dbincline\".",
  "problem": "The benchpress alias is dead code. The trailing 's' is stripped before the alias lookup: `const canon=n=>{let s=norm(n).replace(/s$/,'');return AL[s]||s}` (parts/p09.txt:36), so 'Bench Press' becomes 'benchpres', which is not a key of AL.",
  "correct": "Only four aliases ever fire. 'Bench Press' (weeks 1-2, day 2) is never linked to 'Bench' (weeks 3-16): in the sandbox, after logging week 1 Bench Press, lastTime for week 3 Bench returned null, while Squat -> Squats did link. This affects Theo's last-week block and last-time suggestion in week 3. The port should fix it (look up the alias before stripping, or key it 'benchpres'). program.json records this under names.historyAliasHits (benchpress: [])."
 },
 {
  "claim": "Theo's program: \"81,575 bytes when re-serialised compactly\"; Iris's: \"84,693 bytes compact\".",
  "problem": "Both numbers are wrong as stated, so a port test that pins them would fail. 81,574 is the length of the raw literal in the page (with its line breaks), not of the re-serialised JSON. 84,693 is a character count; the text has multi-byte characters (\u2019 and \u2022\u2022\u2022).",
  "correct": "Running the spec's own command gives 81,006 bytes for Theo. Iris's output is 84,693 characters = 84,701 bytes in UTF-8 (the first agent's own prog-iris.json is 84,701 bytes). Pin counts (465 exercises, 1,643 / 1,548 planned sets, 136 swaps), not byte sizes."
 },
 {
  "claim": "Total exercises: \"Ticking with empty reps leaves reps empty (adds 0).\"",
  "problem": "Only true when there is no earlier session. For a total exercise the plan row is null, so the last-time branch applies: `if(st.r===''&&pv&&pv.r&&!(ps&&ps.r))st.r=String(pv.r)` (parts/p10.txt:23).",
  "correct": "Ticking an empty total set copies last time's reps for the same set position, and the weight too if one was logged. Ran it: with last week's Abs set 1 = 10 x 40, ticking this week's empty set stored w \"10\", r \"40\" and added 40 to the progress total. Reps stay empty only when last time has no row at that position."
 },
 {
  "claim": "\"After the first real pull, every local document whose u is greater than the server's known u is marked dirty\" and \"when it becomes visible again (pull first, then flush)\".",
  "problem": "Both are narrower than the code. The dirty re-marking is not limited to the first pull, and the flush does not wait for the pull.",
  "correct": "Every pull re-marks them: `if(!fromCache){const first=!confirmed;confirmed=true;for(const id of ['settings',...Object.keys(S.sessions)]){...if(o&&(o.u||0)>(remoteU[id]||0)){dirty[id]=1}}` (p11.txt:58); the shim always reports fromCache:false. Only the immediate flush is first-pull-only; later pulls start the 3-minute timer. On becoming visible the handler calls `pullAll();flush()` back to back (p11.txt:71), so the upload can go out before the pull has been applied."
 },
 {
  "claim": "\"Nothing is stored for an exercise until the user first touches it; until then rows are virtual copies of the plan.\"",
  "problem": "\"Touches\" includes actions that enter no data. Tapping a set's caption or its number circle materialises the whole exercise and stamps the day as changed: `if(isV(id)){id=realize(k,it,st).id;touch(k)}` (p10.txt:66) and startSet's `st=realize(k,it,st)` ... `touch(k)` (p10.txt:11-14).",
  "correct": "Opening a set's note row, or starting a set timer, writes an exercise record with all planned sets empty, sets the day's u to now and queues an upload. Under whole-day last-write-wins that makes a phone that only looked at a day the newest copy. The port should not bump the change time for view-only actions. Also: the 900 ms un-tick guard is one global timestamp (`doneAt`), so it blocks un-ticking any set within 900 ms of the last tick of any set."
 },
 {
  "claim": "\"Tapping the caption opens an extra row with a note field and a red 'Remove set' ... any set can be removed, including planned ones.\"",
  "problem": "The caption button only exists when it has something to show: `${cap.length?`<button type=\"button\" class=\"cap\" ...` (p09.txt:126). A set with no plan text has an empty caption.",
  "correct": "For every set of a total exercise (plan is null) and for added exercises with blank reps, there is no caption until the card is expanded with \u2022\u2022\u2022, which adds 'Note or remove' (`if(open&&!st.note&&!showX)cap.push(...)`, p09.txt:120). So notes and removal for those sets are reachable only through \u2022\u2022\u2022."
 },
 {
  "claim": "CSV: \"one row for a run/text exercise with data (count in Reps, 'yes' in Saved)\".",
  "problem": "Leaves out a column a matching export needs.",
  "correct": "The run/text row also fills Target with '{count} reps' for runs: `rows.push([w+1,P[w].t,d+1,s.date,dispName(...),'',it.e.count?it.e.count+' reps':'','','',it.e.k==='run'?x.c:'',x.done||x.c?'yes':'','','','',x.note])` (p10.txt:134). Reps is the run count (0 when only a note exists) and empty for the warm-up."
 }
]

## missingFeatures

[
 {
  "name": "Dark mode",
  "behavior": "The page follows the phone's light/dark setting, with separate tint colours for each person in each mode (blue #007aff / #0a84ff for Theo, purple #af52de / #bf5af2 for Iris).",
  "source": "parts/p01.txt:20-21 (`:root{color-scheme:light dark;...}` and `@media (prefers-color-scheme:dark)`), p01.txt:40-41 (`[data-who=\"e\"]{--tint:#af52de...}`)"
 },
 {
  "name": "Reps field placeholder",
  "behavior": "Each reps field shows what to do as its placeholder: the planned number, N for 'N each leg', the word 'max' for AMAP and to-failure sets, otherwise last time's reps at that position, otherwise '\u2013'. The spec only describes this for total exercises.",
  "source": "parts/p09.txt:116-117 (`const rph=ps&&/^\\d+$/.test(ps.r)?ps.r:(ps&&/each leg/.test(ps.r)?ps.r.split(' ')[0]:(ps&&(ps.r==='AMAP'||ps.r==='max')?'max':''))` and `rph2=rph||(pv&&pv.r?pv.r:'')`)"
 },
 {
  "name": "Auto-scroll to the active set",
  "behavior": "After 'Start set' or 'Next set' the row being timed scrolls to the centre of the screen. After 'Done \u00b7 start rest' the next un-ticked set scrolls into view. The scroll is instant when the phone asks for reduced motion.",
  "source": "parts/p10.txt:108-114 (`startSet(...);showRow(S.timer.sid)`, `const nx=nextSet();if(nx)showRow(nx.st.id)`, `function showRow(sid)`, `calm()`)"
 },
 {
  "name": "Removing the set being timed",
  "behavior": "Removing a set whose set timer is running stops the timer without logging, and shows the toast 'Set removed'. Its earlier timer entries stay in the day's timed list.",
  "source": "parts/p10.txt:80 (`if(S.timer.sid===r.id&&S.timer.mode==='set')S.timer={mode:'idle'};touch(k);render();toast('Set removed')`)"
 },
 {
  "name": "Home Screen install",
  "behavior": "The page installs as a standalone Home Screen app named 'Lifts' with its own icon, and its title is 'Lifts \u00b7 Sprint Football Summer' or 'Lifts \u00b7 Iris'. The spec lists the manifest only under things to drop; nothing to port, but it is why the lock screen says the Home Screen app and Safari each ask for the key.",
  "source": "public/manifest.webmanifest (`\"short_name\": \"Lifts\"`, `\"display\": \"standalone\"`), parts/p01.txt:6-15, parts/p02.txt:158"
 }
]

## notes

The spec is largely accurate: I read every non-data line of parts/p02, p08-p11, api/docs.js, build.mjs and public/sw.js, and ran the page's own script in a stubbed Node sandbox. Eight claims need correcting and five small user-visible behaviours were missed (listed in the other fields). Nothing in workout-web-app was changed (git status is clean), and no live site or API was called. The repo's own tests were not run; they need Postgres 16.

**The one new defect:** the page's history alias for "Bench Press" never fires, so Theo's week 3 "Bench" shows no last-week numbers from weeks 1-2. The spec lists that alias as working.

**Confirmed correct, by running code or counting the data:**
- Program shape and every count: 16 weeks, 465 exercises, kinds 26/65/220/99/55, 1,643 planned sets, 136 swaps on days 1 and 3 only, 32 ssP and 2 ssN, 21 sheet logs in weeks 6, 7 and 9, the percent values and the multipliers.
- All 15 scaling rules and their order. The scaled variant has 172 changed exercises, kinds 245/74/55/65/26, 1,548 sets, the 15 capped lifts (Bench 7, Squats 4, Deadlift 4) and exactly one lost superset flag.
- Target arithmetic, suggestion priority, lower median and tie-break, rename resolution and the single-slot rename defect, day merge rules, and the API validation, conflict and history rules.
- Line references: literal at index.html 341-909, the scaling function at 914-937.

**Extraction** (four files in docs/design/workout/):
- docs/design/workout/program.json (553,877 bytes, one exercise per line) holds both variants in full, plus the data-like rules: max rows, setting defaults and options, rest goals, target rules, limits, the history alias table, name groupings per variant, and the scaling rules with counts and the name substitution table.
- docs/design/workout/build.mjs generates it. It proves index.html equals the joined parts, produces the scaled variant by running the page's own scaling function, converts both variants back to the source shape and requires an exact match, and pins the counts.
- docs/design/workout/verify.mjs compares the file against the page's own functions for all 930 exercises and 3,191 sets, including target weights under three settings: all 18,612 checks pass. A deliberately altered copy failed it, so the checks do bite.
- docs/design/workout/README.md describes the shape.

**For whoever uses program.json:**
- Exercise `id` values (e.g. `full.w0d2.p5`) are my suggestion built from the legacy keys; nothing stores them yet.
- The paper-sheet numbers (the page's `log` field) are left out of program.json: they are personal data, not program.
- There are no default maxes in the source; all start empty.
- Do not re-derive the scaled variant in Swift. Its targets depend on JavaScript double rounding (Abs 175 x 0.7 gives 120, not 125).
- In the scaled variant, "Assisted Pull Ups" replaces five different exercises and exists as both sets-and-reps and rep-total, so name-keyed history and renames are shared across them.
- Scaled week 16 day 2 Chin Ups "3 x 10, 1 x failure" becomes a flat 4 x 8.
- Scaled week 16 still says "MAXING NEXT WEEK!" although its lifts are capped at 85%.
- Rename keys do not use the alias table, so "Back Squat" and "Squats" share history but not a week-on rename; both groupings are in the file under `names`.

