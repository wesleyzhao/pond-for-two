#!/usr/bin/env node
// Extracts the complete Sprint Football Summer program (full + scaled variant) and the rules that are data
// from the workout-web-app web app into one JSON file. Reads the source repo, never writes to it.
//
//   node build.mjs [path-to-workout-web-app] [output.json]
//
// Everything is taken from the built page (public/index.html), which is checked to be byte-identical to the
// concatenation of parts/p*.txt. The scaled variant is produced by running the page's own scaling function
// (sliced out of the page text), not by a re-implementation. The script throws if any check fails.
//
// Two things of the page are deliberately not copied, because they are about people rather than the program:
// the paper-sheet numbers some exercises of the full variant carry (the page's "log" field), and the first
// names in the scaled variant's title and week-1 note, which are replaced by neutral text (NEUTRAL_INTRO).
import { readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = process.argv[2] || join(HERE, '../../../../workout-web-app');
const OUT = process.argv[3] || join(HERE, 'program.json');

const fail = m => { throw new Error('CHECK FAILED: ' + m); };
const check = (c, m) => { if (!c) fail(m); };
const same = (a, b) => JSON.stringify(sortKeys(a)) === JSON.stringify(sortKeys(b));
function sortKeys(v) {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === 'object') return Object.fromEntries(Object.keys(v).sort().map(k => [k, sortKeys(v[k])]));
  return v;
}

/* ---------- 1. source ---------- */
const partNames = readdirSync(join(REPO, 'parts')).filter(n => /^p\d+\.txt$/.test(n)).sort();
const joined = Buffer.concat(partNames.map(n => readFileSync(join(REPO, 'parts', n))));
const built = readFileSync(join(REPO, 'public/index.html'));
check(joined.equals(built), 'public/index.html is not the concatenation of parts/p*.txt');
const sha256 = createHash('sha256').update(built).digest('hex');
const info = JSON.parse(readFileSync(join(REPO, 'public/build-info.json'), 'utf8'));
check(info.bytes === built.length && sha256.startsWith(info.sha256), 'public/build-info.json does not match public/index.html');
let commit = '';
try { commit = execFileSync('git', ['-C', REPO, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim(); } catch (e) {}

const html = built.toString('utf8');
const lineOf = i => html.slice(0, i).split('\n').length;
const need = (re, what) => { const m = html.match(re); if (!m) fail('source no longer contains ' + what); return m; };
const has = (snippet, what) => check(html.includes(snippet), 'source no longer contains ' + what + ': ' + snippet);

const progM = need(/<script type="application\/json" id="prog">([\s\S]*?)<\/script>/, 'the program JSON literal');
const SRC_FULL = JSON.parse(progM[1]);

// The page's scaling function is the one function of the form function for<Name>(src) before 'const P=WHO'.
const feM = need(/function (for[A-Z][A-Za-z]*)\(src\)/, 'the scaling function');
const feA = feM.index, feB = html.indexOf('const P=WHO');
check(feA > 0 && feB > feA, 'the scaling function is not where it was');
const scale = new Function(html.slice(feA, feB) + ';return ' + feM[1])();
const SRC_SCALED = scale(JSON.parse(JSON.stringify(SRC_FULL)));
check(same(SRC_FULL, JSON.parse(progM[1])), 'the scaling function changed its input');

// The scaled week-1 note of the page names both people; this neutral text stands in for it everywhere in the
// output (tools/lift/export-program.mjs bundles the same text).
const NEUTRAL_INTRO = 'The scaled version of the program: same weeks and days, lighter work. Add your maxes in '
  + 'Settings and every set shows a weight. Until then, pick a weight you could lift about 3 more times than the set asks.';
const introNote = SRC_SCALED[0].notes[0], runNote = SRC_SCALED[0].notes[SRC_SCALED[0].notes.length - 1];
check(/^Your version of/.test(introNote) && /^Runs: /.test(runNote), 'scaled week notes changed');
/** A copy of a source program without the paper-sheet numbers and with the personal note replaced. */
function withoutPersonalData(P) {
  const copy = JSON.parse(JSON.stringify(P));
  for (const w of copy) {
    w.notes = w.notes.map(n => (n === introNote ? NEUTRAL_INTRO : n));
    for (const d of w.days) for (const e of d.ex) delete e.log;
  }
  return copy;
}
const OUT_FULL = withoutPersonalData(SRC_FULL), OUT_SCALED = withoutPersonalData(SRC_SCALED);

// Two small pure helpers of the page, run as they are so derived fields match what the page shows.
const planText = new Function(need(/function planText\(e\)\{[^\n]*\}\n/, 'planText')[0] + ';return planText')();
const bwPct = new Function(need(/function bwPct\(e\)\{[^\n]*\}\n/, 'bwPct')[0] + ';return bwPct')();

/* ---------- 2. convert to the readable shape ---------- */
function repsInfo(r) {
  if (/^\d+$/.test(r)) return { repsKind: 'count', repsCount: +r };
  if (/^\d+ each leg$/.test(r)) return { repsKind: 'eachLeg', repsCount: +r.split(' ')[0] };
  if (r === 'AMAP') return { repsKind: 'amap', repsCount: null };
  if (r === 'max') return { repsKind: 'toFailure', repsCount: null };
  if (r === '') return { repsKind: 'none', repsCount: null };
  fail('unknown reps value ' + JSON.stringify(r));
}
const EX_KEYS = { text: [], run: ['count'], sr: ['sets', 'bw'], pct: ['sets', 'max', 'f'], total: ['target'] };
const COMMON = ['k', 'n', 'raw', 'cue', 'ssP', 'ssN', 'log'];

function convExercise(variant, wi, di, e, i, list, fullEx) {
  check(EX_KEYS[e.k], `unknown kind ${e.k}`);
  for (const k of Object.keys(e)) check(COMMON.includes(k) || EX_KEYS[e.k].includes(k), `unexpected field ${k} on ${e.k} exercise "${e.n}" (w${wi}d${di})`);
  check(typeof e.n === 'string' && e.n && typeof e.raw === 'string' && e.raw, 'exercise without name/raw');
  const o = { index: i, legacyKey: 'p' + i, id: `${variant}.w${wi}d${di}.p${i}`, kind: e.k, name: e.n, raw: e.raw, planText: planText(e), cues: e.cue ? [...e.cue] : [] };
  o.supersetWithPrevious = e.ssP === true;
  o.supersetWithNext = e.ssN === true;
  // Same rule as the page's ssPartner(): linked to the previous exercise if this one has ssP or the previous has ssN,
  // and to the next if this one has ssN or the next has ssP.
  const sp = new Set();
  if (e.ssP && i > 0) sp.add(i - 1);
  if (e.ssN && list[i + 1]) sp.add(i + 1);
  if (list[i + 1] && list[i + 1].ssP) sp.add(i + 1);
  if (i > 0 && list[i - 1].ssN) sp.add(i - 1);
  o.supersetPartnerIndexes = [...sp].sort((a, b) => a - b);
  if (e.k === 'run') { check(Number.isInteger(e.count) && e.count > 0, 'run without count'); o.count = e.count; }
  if (e.k === 'total') { check(Number.isInteger(e.target) && e.target > 0, 'total without target'); o.target = e.target; }
  if (e.k === 'pct') {
    check(['clean', 'cleanpull', 'squat', 'bench', 'deadlift'].includes(e.max) && typeof e.f === 'number' && e.f > 0, 'pct without max/f');
    o.max = e.max; o.maxFactor = e.f;
  }
  const bp = bwPct(e);
  if (bp) { o.bodyweightPercent = bp; o.bodyweightPercentSource = e.bw ? 'field' : 'cue'; }
  if (e.k === 'sr' || e.k === 'pct') {
    check(Array.isArray(e.sets) && e.sets.length > 0, `"${e.n}" has no sets`);
    o.sets = e.sets.map((s, pi) => {
      for (const k of Object.keys(s)) check(['r', 'p', 'p2', 'w'].includes(k), 'unexpected set field ' + k);
      check(typeof s.r === 'string', 'set without reps string');
      const t = { index: pi, reps: s.r, ...repsInfo(s.r) };
      if (e.k === 'pct') { check(typeof s.p === 'number' && s.p > 0 && s.p <= 100, 'pct set without percent'); t.percent = s.p; if (s.p2 != null) { check(s.p2 > s.p, 'p2 not above p'); t.percentHigh = s.p2; } }
      else check(s.p == null && s.p2 == null, 'percent on a non-pct set');
      if (s.w != null) { check(typeof s.w === 'string' && parseFloat(s.w) > 0, 'bad fixed weight'); t.fixedWeight = s.w; }
      return t;
    });
  } else check(e.sets === undefined, 'sets on a ' + e.k + ' exercise');
  if (fullEx) {
    const a = JSON.parse(JSON.stringify(fullEx)); delete a.log;
    o.differsFromFull = !same(a, e);
    if (fullEx.n !== e.n) o.fullName = fullEx.n;
  }
  return o;
}
// Inverse of convExercise, used only to prove nothing was lost.
function backExercise(o) {
  const e = { k: o.kind, n: o.name, raw: o.raw };
  if (o.cues.length) e.cue = o.cues;
  if (o.supersetWithPrevious) e.ssP = true;
  if (o.supersetWithNext) e.ssN = true;
  if (o.count != null) e.count = o.count;
  if (o.target != null) e.target = o.target;
  if (o.max) { e.max = o.max; e.f = o.maxFactor; }
  if (o.bodyweightPercentSource === 'field') e.bw = o.bodyweightPercent;
  if (o.sets) e.sets = o.sets.map(s => { const t = { r: s.reps }; if (s.percent != null) t.p = s.percent; if (s.percentHigh != null) t.p2 = s.percentHigh; if (s.fixedWeight != null) t.w = s.fixedWeight; return t; });
  return e;
}
function convProgram(variant, P, FULL) {
  check(Array.isArray(P) && P.length === 16, variant + ': expected 16 weeks');
  return P.map((w, wi) => {
    check(same(Object.keys(w).sort(), ['days', 'notes', 't']), 'unexpected week fields');
    check(typeof w.t === 'string' && w.t && Array.isArray(w.notes) && Array.isArray(w.days) && w.days.length === 3, `${variant} week ${wi + 1}: expected a label, notes and 3 days`);
    return { index: wi, number: wi + 1, label: w.t, notes: [...w.notes], days: w.days.map((d, di) => {
      check(same(Object.keys(d).sort(), ['alts', 'ex', 'notes']), 'unexpected day fields');
      check(d.ex.length > 0, `${variant} week ${wi + 1} day ${di + 1} is empty`);
      return { index: di, number: di + 1, legacyKey: `w${wi}d${di}`,
        // Same as the page's dayTitle(): the first three percent-of-max lifts of the day.
        title: d.ex.filter(e => e.k === 'pct').map(e => e.n).slice(0, 3).join(', '),
        notes: [...d.notes],
        exercises: d.ex.map((e, i) => convExercise(variant, wi, di, e, i, d.ex, FULL ? FULL[wi].days[di].ex[i] : null)),
        injurySwaps: d.alts.map((a, ai) => {
          check(same(Object.keys(a).sort(), ['for', 'name', 'reps', 'sets', 'text']), 'unexpected injury swap fields');
          check(a.name && Number.isInteger(a.sets) && a.sets > 0 && typeof a.reps === 'string', 'bad injury swap');
          return { index: ai, text: a.text, name: a.name, sets: a.sets, reps: a.reps, for: a.for };
        }) };
    }) };
  });
}
const backProgram = weeks => weeks.map(w => ({ t: w.label, notes: w.notes, days: w.days.map(d => ({ notes: d.notes, ex: d.exercises.map(backExercise), alts: d.injurySwaps.map(a => ({ text: a.text, name: a.name, sets: a.sets, reps: a.reps, for: a.for })) })) }));

const fullWeeks = convProgram('full', OUT_FULL, null);
const scaledWeeks = convProgram('scaled', OUT_SCALED, OUT_FULL);
check(same(backProgram(fullWeeks), OUT_FULL), 'full variant does not round-trip to the source literal (without the sheet numbers)');
check(same(backProgram(scaledWeeks), OUT_SCALED), 'scaled variant does not round-trip to the scaling function\'s output (neutral note)');
check(!JSON.stringify([fullWeeks, scaledWeeks]).includes(introNote), 'the personal note survived');

function stats(weeks) {
  const s = { weeks: weeks.length, days: 0, exercises: 0, plannedSets: 0, injurySwaps: 0, kinds: { text: 0, run: 0, sr: 0, pct: 0, total: 0 }, minExercisesPerDay: 99, maxExercisesPerDay: 0 };
  for (const w of weeks) for (const d of w.days) {
    s.days++; s.injurySwaps += d.injurySwaps.length; s.minExercisesPerDay = Math.min(s.minExercisesPerDay, d.exercises.length); s.maxExercisesPerDay = Math.max(s.maxExercisesPerDay, d.exercises.length);
    for (const e of d.exercises) { s.exercises++; s.kinds[e.kind]++; s.plannedSets += (e.sets || []).length; }
  }
  return s;
}
const stFull = stats(fullWeeks), stScaled = stats(scaledWeeks);
// Pinned so a changed source is noticed instead of silently producing a different program.
check(same(stFull, { weeks: 16, days: 48, exercises: 465, plannedSets: 1643, injurySwaps: 136, kinds: { text: 26, run: 65, sr: 220, pct: 99, total: 55 }, minExercisesPerDay: 7, maxExercisesPerDay: 13 }), 'full variant counts changed: ' + JSON.stringify(stFull));
check(same(stScaled, { weeks: 16, days: 48, exercises: 465, plannedSets: 1548, injurySwaps: 136, kinds: { text: 26, run: 65, sr: 245, pct: 74, total: 55 }, minExercisesPerDay: 7, maxExercisesPerDay: 13 }), 'scaled variant counts changed: ' + JSON.stringify(stScaled));
for (const [wi, w] of fullWeeks.entries()) for (const [di, d] of w.days.entries()) {
  const sd = scaledWeeks[wi].days[di];
  check(sd.exercises.length === d.exercises.length, 'variants differ in exercise count');
  check(same(sd.injurySwaps, d.injurySwaps) && same(sd.notes, d.notes), 'variants differ in injury swaps or day notes');
}

/* ---------- 3. rules that are data ---------- */
// One-rep-max rows of the settings sheet (labels, order, who sees them) read from the page markup.
const maxRows = [...html.matchAll(/<div class="cellr"(?: data-only="(\w)")?><label for="m_(\w+)">([^<]+)<\/label><input class="v"[^>]*placeholder="([^"]*)">/g)]
  .map(m => ({ key: m[2], label: m[3], placeholder: m[4], variants: m[1] === 'w' ? ['full'] : ['full', 'scaled'] }));
check(same(maxRows.map(r => r.key), ['clean', 'cleanpull', 'squat', 'bench', 'deadlift', 'bw']), 'settings max rows changed');
has("if(e.max==='cleanpull'&&!(v>0))v=parseFloat(m.clean)", 'clean pull falls back to clean');
const maxes = maxRows.filter(r => r.key !== 'bw').map(r => ({ ...r, default: '', ...(r.key === 'cleanpull' ? { fallbackMax: 'clean' } : {}) }));
const bodyweight = { ...maxRows.find(r => r.key === 'bw'), default: '' };
const used = v => [...new Set(v.flatMap(w => w.days.flatMap(d => d.exercises.filter(e => e.max).map(e => e.max))))].sort();
check(same(used(fullWeeks), ['bench', 'clean', 'cleanpull', 'deadlift', 'squat']) && same(used(scaledWeeks), ['bench', 'deadlift', 'squat']), 'max keys used by the program changed');

const opts = id => [...need(new RegExp(`<select id="${id}">(.*?)</select>`), id)[1].matchAll(/<option value="([^"]*)">/g)].map(m => m[1]);
const blankM = need(/settings:\{maxes:\{\},bw:'',round:'(\d+(?:\.\d+)?)',unit:'(\w+)',rest:(\d+),u:0\}/, 'default settings');
const restChips = JSON.parse(need(/'<span>Rest goal<\/span>'\+(\[[\d,]+\])\.map/, 'rest goal chips')[1]);
has('const MAXLOG=30*60000', 'timer log cap'); has('Date.now()-T.a>3*3600000', 'stale timer limit');
has("parseInt($('aSets').value)||3", 'add exercise default sets'); has('Math.min(sets,20)', 'add exercise set cap');
has('function roundW(x){const r=parseFloat(S.settings.round)||5;return Math.round(x/r)*r}', 'rounding rule');
has('maxlength="60"', 'rename length limit');

const AL = new Function('return ' + need(/const AL=(\{[^}]*\});/, 'history alias table')[1])();
has("const norm=n=>String(n||'').toLowerCase().replace(/[^a-z0-9]/g,'');", 'history name normaliser');
has("const canon=n=>{let s=norm(n).replace(/s$/,'');return AL[s]||s};", 'history canonical name');
has("const rkey=n=>String(n||'').toLowerCase().replace(/[^a-z0-9]/g,'').replace(/s$/,'')||('='+String(n||''));", 'rename key');
const canon = n => { const s = String(n || '').toLowerCase().replace(/[^a-z0-9]/g, '').replace(/s$/, ''); return AL[s] || s; };
const rkey = n => String(n || '').toLowerCase().replace(/[^a-z0-9]/g, '').replace(/s$/, '') || ('=' + String(n || ''));

// Which program names the page treats as the same lift for "last week" (canonical key) and which share one
// "this week on" rename slot (rename key). Listed per variant so the port can test its own matcher against it.
function nameGroups(weeks, fn) {
  const g = {};
  for (const w of weeks) for (const d of w.days) for (const e of d.exercises) { const k = fn(e.name); (g[k] = g[k] || new Set()).add(e.name); }
  return Object.fromEntries(Object.entries(g).sort(([a], [b]) => a < b ? -1 : 1).map(([k, v]) => [k, [...v].sort()]));
}

// Scaled variant: what the page's scaling function does, in its own order (first match wins after the sheet log is dropped).
const RULES = [
  ['clean-to-kb-swings', e => e.k === 'pct' && e.max === 'clean', 'Percent lift on the clean max (Cleans, Hang Cleans) becomes sets-and-reps "KB Swings", min(original set count, 5) sets of 12. New object: original cues and superset flags are not carried over.'],
  ['cleanpull-to-hip-thrusts', e => e.k === 'pct' && e.max === 'cleanpull', 'Percent lift on the clean-pull max becomes sets-and-reps "Hip Thrusts" 4 x 10.'],
  ['cap-percent-at-85', e => e.k === 'pct', 'Other percent lifts keep max and factor. A set above 85% (or with a high end above 85%) becomes 85%, loses its high end, and 1 rep becomes 2. Then an AMAP set at 85% or more becomes 3 reps. raw is rewritten to match.'],
  ['3-pos-clean-to-goblet-squat', e => e.n === '3 pos clean', '"3 pos clean" becomes "Goblet Squat", same set count x 10; the bodyweight percent is dropped.'],
  ['neck-to-glute-bridges', e => e.n === '4 way Neck', '"4 way Neck" becomes "Glute Bridges" 2 x 15.'],
  ['pull-up-sets-to-assisted', e => e.k === 'sr' && ['Weighted Pull Ups', 'Unweighted Pull Ups', 'Chin Ups'].includes(e.n), 'Sets-and-reps pull-up variants become "Assisted Pull Ups", same set count, every set min(8, first set reps); a final "to failure" set becomes a normal set.'],
  ['pull-up-total-to-assisted', e => e.k === 'total' && ['Pull Ups', 'Chin Ups', 'Negative Pull Ups'].includes(e.n), 'Rep-total pull-up variants become total "Assisted Pull Ups" with target max(5, round(target x 0.5 / 5) x 5).'],
  ['dips-to-bench-dips', e => e.n === 'Dips', '"Dips" becomes "Bench Dips": a total keeps being a total with target max(5, round(target x 0.6 / 5) x 5); sets-and-reps becomes same set count x 10.'],
  ['glute-ham-to-hamstring-curls', e => e.n === 'Glute Ham Raises' || e.n === 'Glute Hams', 'Renamed "Hamstring Curls"; sets unchanged.'],
  ['abs-target-70-percent', e => e.k === 'total' && (e.n === 'Abs' || e.n === 'MB Abs'), 'Target becomes max(5, round(target x 0.7 / 5) x 5) using JavaScript doubles (175 gives 120, not 125).'],
  ['bb-lunge-35-percent-bodyweight', e => e.n === 'BB Lunge', 'Cue becomes "use 35% BW", so the bodyweight percent is 35 instead of 60.'],
  ['build-up-cue', e => e.n === 'Goodmornings' || e.n === 'Weighted Hypers', 'Cue added: "start with the empty bar or no weight and build up slowly".'],
  ['jump-cue', e => ['Squat Jumps', 'Lunge Jumps', 'Tuck Jumps', 'Box Jumps', 'Long Jumps', 'Single Leg Vertical Jumps'].includes(e.n), 'Cue added: "land softly; fewer sets is fine while you build up".'],
  ['shoulder-series-2.5', e => e.k === 'sr' && e.n === '3 way shoulder series', 'Fixed weight of every set becomes 2.5; cue becomes "warm-up, 2.5 lbs".'],
];
const ruleCount = RULES.map(() => ({ matched: 0, changed: 0 }));
let changedTotal = 0, sheetLogs = 0;
const subs = {};
SRC_FULL.forEach((w, wi) => w.days.forEach((d, di) => d.ex.forEach((e, i) => {
  const x = SRC_SCALED[wi].days[di].ex[i], a = JSON.parse(JSON.stringify(e)); if (a.log) sheetLogs++; delete a.log;
  const ch = !same(a, x); if (ch) changedTotal++;
  const r = RULES.findIndex(R => R[1](e));
  check(r >= 0 || !ch, `scaled exercise changed with no matching rule: ${e.n}`);
  if (r >= 0) { ruleCount[r].matched++; if (ch) ruleCount[r].changed++; }
  if (e.n !== x.n) { const k = `${e.k}|${e.n}|${x.k}|${x.n}`; subs[k] = (subs[k] || 0) + 1; }
})));
check(changedTotal === 172 && sheetLogs === 21, 'scaled diff counts changed');
check(ruleCount.reduce((a, c) => a + c.changed, 0) === changedTotal, 'rule counts do not add up');

/* ---------- 4. write ---------- */
const out = {
  schemaVersion: 1,
  name: 'Sprint Football Summer',
  description: '16 weeks, 3 days a week. Two variants with identical week/day/exercise positions: "full" (the original sheet) and "scaled" (the lighter version the web app derives at load time).',
  source: {
    repo: 'workout-web-app', commit, file: 'public/index.html', bytes: built.length, sha256,
    programLiteralLines: [lineOf(progM.index), lineOf(progM.index + progM[0].length)],
    scaledByFunction: 'the function for<Name>(src) of the page', scaledFunctionLines: [lineOf(feA), lineOf(feB) - 1],
  },
  legacyKeys: {
    day: 'w{week.index}d{day.index}, both zero-based (w0d1 = week 1 day 2). Also the server document id.',
    exercise: 'p{exercise.index} inside a day; exercises a user added are a{randomId}.',
    plannedSet: 'pi = set.index inside exercise.sets; null on total exercises and on extra sets of exercises with no planned sets.',
    person: { w: 'full', e: 'scaled' },
  },
  settings: {
    maxes, bodyweight,
    defaults: { round: blankM[1], unit: blankM[2], restSeconds: +blankM[3] },
    roundOptions: opts('m_round'), unitOptions: opts('m_unit'), restGoalSeconds: restChips,
    rounding: 'target = Math.round(value / step) * step, step = parseFloat(round) or 5 when unparseable',
    unitIsLabelOnly: true,
  },
  targetRules: [
    'pct exercise: base = max[exercise.max] x exercise.maxFactor; set target = round(base x percent / 100); with percentHigh a second value, shown as a range.',
    'The clean-pull max falls back to the clean max when empty or not above 0.',
    'bodyweightPercent (any kind): target = round(bodyweight x bodyweightPercent / 100) and replaces a percent-of-max target.',
    'fixedWeight on a set replaces every other target and is used as written.',
    'No usable max or bodyweight: no target weight.',
  ],
  limits: { timerLogCapMinutes: 30, staleTimerHours: 3, addExerciseDefaultSets: 3, addExerciseMaxSets: 20, renameMaxLength: 60 },
  names: {
    historyNormalise: 'lowercase, remove everything except a-z and 0-9, remove one trailing "s", then apply historyAliases',
    historyAliases: AL,
    renameKey: 'original program name: lowercase, remove everything except a-z and 0-9, remove one trailing "s"; if that leaves nothing, "=" + the name. No aliases.',
    renameAllowedFor: ['scaled'],
    // Which program names each alias actually catches. An alias with an empty list never fires in this program.
    historyAliasHits: Object.fromEntries(Object.keys(AL).map(a => [a, [...new Set([...SRC_FULL, ...SRC_SCALED].flatMap(w => w.days.flatMap(d => d.ex.map(e => e.n))).filter(n => String(n).toLowerCase().replace(/[^a-z0-9]/g, '').replace(/s$/, '') === a))].sort()])),
    historyAliasNote: 'The page strips one trailing "s" before the alias lookup, so the alias key "benchpress" can never match: "Bench Press" (weeks 1-2) canonicalises to "benchpres" and is not linked to "Bench" (weeks 3-16). Decide in the port whether to fix this.',
    historyGroups: { full: nameGroups(fullWeeks, canon), scaled: nameGroups(scaledWeeks, canon) },
    renameGroups: { full: nameGroups(fullWeeks, rkey), scaled: nameGroups(scaledWeeks, rkey) },
  },
  scaling: {
    note: 'Documentation of how "scaled" was derived from "full". The scaled weeks below are the output of the page\'s own function; do not re-derive them. Each exercise matches at most one rule, the first in this order.',
    everyExercise: `The page drops its paper-sheet numbers (${sheetLogs} exercises of its full variant have them); this file leaves them out of both variants.`,
    rules: RULES.map((R, i) => ({ order: i + 1, id: R[0], effect: R[2], matched: ruleCount[i].matched, changed: ruleCount[i].changed })),
    exercisesChanged: changedTotal,
    substitutions: Object.entries(subs).map(([k, count]) => { const [fullKind, fullName, scaledKind, scaledName] = k.split('|'); return { fullKind, fullName, scaledKind, scaledName, count }; }).sort((a, b) => a.fullName < b.fullName ? -1 : a.fullName > b.fullName ? 1 : 0),
    weekNotes: { removedWhenContaining: 'cut weight', prependedToWeek1: NEUTRAL_INTRO, prependedToWeek1Note: 'The page\'s own note names both people; this neutral text stands in for it.', appendedToEveryWeekWithARun: runNote },
  },
  variants: {
    full: { id: 'full', title: 'Sprint Football Summer', legacyPerson: 'w', stats: stFull, weeks: fullWeeks },
    scaled: { id: 'scaled', title: (need(/eb\.textContent='[A-Z][a-z]+ \\u00b7 Summer program'/, 'scaled title'), 'Scaled \u00b7 Summer program'), legacyPerson: 'e', derivedFrom: 'full', stats: stScaled, weeks: scaledWeeks },
  },
};
// Pretty at the top, one line per exercise / injury swap / rule so the file greps and diffs well.
const ONE_LINE = new Set(['exercises', 'injurySwaps', 'rules', 'substitutions', 'maxes', 'notes']);
function pretty(v, ind, key) {
  if (v === null || typeof v !== 'object') return JSON.stringify(v);
  const pad = ' '.repeat(ind + 1), end = ' '.repeat(ind);
  if (Array.isArray(v)) {
    if (!v.length) return '[]';
    if (ONE_LINE.has(key) || v.every(x => x === null || typeof x !== 'object')) return ONE_LINE.has(key) ? '[\n' + v.map(x => pad + JSON.stringify(x)).join(',\n') + '\n' + end + ']' : JSON.stringify(v);
    return '[\n' + v.map(x => pad + pretty(x, ind + 1)).join(',\n') + '\n' + end + ']';
  }
  const ks = Object.keys(v); if (!ks.length) return '{}';
  return '{\n' + ks.map(k => pad + JSON.stringify(k) + ': ' + pretty(v[k], ind + 1, k)).join(',\n') + '\n' + end + '}';
}
const text = pretty(out, 0) + '\n';
check(same(JSON.parse(text), JSON.parse(JSON.stringify(out))), 'serialiser changed the data');
writeFileSync(OUT, text);
console.log('wrote', OUT, Buffer.byteLength(text), 'bytes');
console.log('full  ', JSON.stringify(stFull));
console.log('scaled', JSON.stringify(stScaled));
console.log('scaling rules', out.scaling.rules.map(r => `${r.id}:${r.changed}/${r.matched}`).join(' '));
