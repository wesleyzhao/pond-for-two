#!/usr/bin/env node
// Writes the program Paddle bundles from docs/design/workout/program.json (docs/PLAN.md, P1 and P3):
//
//   ios/Packages/PondKit/Sources/LiftCore/Resources/program-full.json
//   ios/Packages/PondKit/Sources/LiftCore/Resources/program-scaled.json
//   ios/Packages/PondKit/Tests/LiftCoreTests/Fixtures/rules.json   (the source's settings, limits and alias
//                                                                   table, for the tests that pin the Swift constants)
//
// One file per variant, not one file holding both: a person trains one variant, so the app reads and
// checks only that file (about 95 KB instead of 190 KB), and docs/design/lean.md §7.3 names the files so.
//
// What is left out of the bundle, and why:
//   - (the paper-sheet numbers of the web page are already left out of program.json by build.mjs)
//   - week labels ("May 6"): they match nobody's calendar; weeks are numbered and dated from a start date.
//   - the web app's titles and the scaled week-1 note, which name people: replaced by neutral text.
//   - every field that can be derived from the rest (index, legacyKey, id, planText, repsKind, repsCount,
//     supersetPartnerIndexes, day titles, stats, differsFromFull, fullName): LiftCore derives or counts them.
//
// One exercise per line and no indentation, so the files grep and diff by exercise and stay small.
//
//   node tools/lift/export-program.mjs
//
// Node 18 or later, no packages, no network.
import fs from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { bundledFiles, forbiddenIn } from './check-bundle.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../..');
const SOURCE = join(ROOT, 'docs/design/workout/program.json');
const RULES = join(ROOT, 'ios/Packages/PondKit/Tests/LiftCoreTests/Fixtures/rules.json');

const TITLES = { full: 'Full', scaled: 'Scaled' };
/** Stands in for the scaled week-1 note, which names both people and a button of the web page. */
const SCALED_INTRO = 'The scaled version of the program: same weeks and days, lighter work. Add your maxes in '
  + 'Settings and every set shows a weight. Until then, pick a weight you could lift about 3 more times than the set asks.';

function fail(message) { console.error('export-program: ' + message); process.exit(1); }

/** A planned set with only the fields the source sets. */
function plannedSet(set) {
  const out = { reps: set.reps };
  if (set.percent != null) out.percent = set.percent;
  if (set.percentHigh != null) out.percentHigh = set.percentHigh;
  if (set.fixedWeight != null) out.fixedWeight = set.fixedWeight;
  return out;
}

/** An exercise with its fields in a fixed order and nothing derived. */
function exercise(e) {
  const out = { kind: e.kind, name: e.name, raw: e.raw };
  if (e.cues.length) out.cues = e.cues;
  if (e.supersetWithPrevious) out.supersetWithPrevious = true;
  if (e.supersetWithNext) out.supersetWithNext = true;
  if (e.count != null) out.count = e.count;
  if (e.target != null) out.target = e.target;
  if (e.max != null) { out.max = e.max; out.maxFactor = e.maxFactor; }
  if (e.bodyweightPercent != null) out.bodyweightPercent = e.bodyweightPercent;
  if (e.sets) out.sets = e.sets.map(plannedSet);
  return out;
}

function swap(s) { return { text: s.text, name: s.name, sets: s.sets, reps: s.reps, for: s.for }; }

/** The week's notes, with the one note that names people replaced. */
function weekNotes(variant, week, source) {
  const personal = source.scaling.weekNotes.prependedToWeek1;
  return week.notes.map(note => (note === personal ? SCALED_INTRO : note));
}

/** The text of one bundled file. */
function render(variantId, source) {
  const variant = source.variants[variantId];
  const lines = ['{', `"schemaVersion":1,`, `"variant":${JSON.stringify(variantId)},`, `"title":${JSON.stringify(TITLES[variantId])},`, '"weeks":['];
  variant.weeks.forEach((week, wi) => {
    lines.push(`{"notes":${JSON.stringify(weekNotes(variantId, week, source))},"days":[`);
    week.days.forEach((day, di) => {
      lines.push(`{"notes":${JSON.stringify(day.notes)},"exercises":[`);
      day.exercises.forEach((e, i) => lines.push(JSON.stringify(exercise(e)) + (i < day.exercises.length - 1 ? ',' : '')));
      lines.push('],"swaps":[');
      day.injurySwaps.forEach((s, i) => lines.push(JSON.stringify(swap(s)) + (i < day.injurySwaps.length - 1 ? ',' : '')));
      lines.push(']}' + (di < week.days.length - 1 ? ',' : ''));
    });
    lines.push(']}' + (wi < variant.weeks.length - 1 ? ',' : ''));
  });
  lines.push(']', '}');
  return lines.join('\n') + '\n';
}

/** The rules of the web app that are data, as the tests compare them with the Swift constants. */
function rules(source) {
  const variants = {};
  for (const id of Object.keys(TITLES)) {
    const { exercises, plannedSets, injurySwaps, kinds } = source.variants[id].stats;
    variants[id] = { legacyPerson: source.variants[id].legacyPerson, exercises, plannedSets, injurySwaps, kinds };
  }
  return {
    source: 'docs/design/workout/program.json, written by tools/lift/export-program.mjs',
    maxes: source.settings.maxes.map(m => ({ key: m.key, fallbackMax: m.fallbackMax ?? null })),
    defaults: source.settings.defaults,
    roundOptions: source.settings.roundOptions,
    unitOptions: source.settings.unitOptions,
    restGoalSeconds: source.settings.restGoalSeconds,
    limits: source.limits,
    historyAliases: source.names.historyAliases,
    variants,
  };
}

function main() {
  const source = JSON.parse(fs.readFileSync(SOURCE, 'utf8'));
  if (source.schemaVersion !== 1) fail(`program.json has schemaVersion ${source.schemaVersion}, this script knows 1`);
  const intro = source.scaling.weekNotes.prependedToWeek1;
  if (!source.variants.scaled.weeks[0].notes.includes(intro)) fail('the scaled week-1 note is not where it was; check the neutral rewrite');

  const [fullFile, scaledFile] = bundledFiles();
  const outputs = { full: fullFile, scaled: scaledFile };
  fs.mkdirSync(dirname(fullFile), { recursive: true });
  fs.mkdirSync(dirname(RULES), { recursive: true });
  for (const [id, file] of Object.entries(outputs)) {
    const text = render(id, source);
    const found = forbiddenIn(text);
    if (found.length) fail(`${id} would still contain ${found.join(', ')}`);
    const back = JSON.parse(text);
    const count = back.weeks.flatMap(w => w.days.flatMap(d => d.exercises)).length;
    if (count !== source.variants[id].stats.exercises) fail(`${id} has ${count} exercises, the source says ${source.variants[id].stats.exercises}`);
    fs.writeFileSync(file, text);
    console.log(`${file}: ${Buffer.byteLength(text)} bytes, ${count} exercises`);
  }
  fs.writeFileSync(RULES, JSON.stringify(rules(source), null, 1) + '\n');
  console.log(RULES);
}

main();
