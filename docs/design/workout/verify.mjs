#!/usr/bin/env node
// Independent check of program.json against the web page itself. The page's own script is run in a stubbed
// sandbox (no DOM, no network) once as each person ('w' and 'e'), and what it computes is compared with what a
// reader of program.json would compute from the documented fields alone. program.json leaves out two things of the
// page on purpose (see build.mjs): the paper-sheet numbers, and the scaled week-1 note, which names both people
// and is replaced by neutral text. Both are checked to be left out, not compared.
//
//   node verify.mjs [path-to-workout-web-app] [program.json]
import fs from 'node:fs'; import vm from 'node:vm';
import { dirname, join } from 'node:path'; import { fileURLToPath } from 'node:url';
const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = process.argv[2] || join(HERE, '../../../../workout-web-app');
const FILE = process.argv[3] || join(HERE, 'program.json');
const J = JSON.parse(fs.readFileSync(FILE, 'utf8'));
const html = fs.readFileSync(join(REPO, 'public/index.html'), 'utf8');
const prog = html.match(/<script type="application\/json" id="prog">([\s\S]*?)<\/script>/)[1];
const a = html.indexOf('<script>\n{\nconst WHO='), b = html.indexOf('</script>', a);
const src = html.slice(a + '<script>\n'.length, b);

function boot(who) {
  const store = new Map();
  const mk = id => ({ id, dataset: {}, style: {}, classList: { add() {}, remove() {}, toggle() {} }, hidden: false, value: '', innerHTML: '',
    get textContent() { return id === 'prog' ? prog : '' }, set textContent(v) {},
    querySelector() { return null }, querySelectorAll() { return [] }, addEventListener() {}, scrollIntoView() {}, contains() { return false }, focus() {} });
  const els = {};
  const document = { getElementById: i => els[i] || (els[i] = mk(i)), querySelectorAll: () => [], addEventListener() {}, documentElement: { style: {} }, hidden: false, activeElement: null };
  const ctx = { window: { __lifts: { who }, scrollTo() {} }, document, localStorage: { getItem: k => store.has(k) ? store.get(k) : null, setItem: (k, v) => store.set(k, String(v)), removeItem: k => store.delete(k) },
    navigator: {}, setInterval() {}, setTimeout() { return 0 }, clearTimeout() {}, addEventListener() {}, matchMedia: () => ({ matches: false }), requestAnimationFrame() {}, console, Date, Math, JSON, Object, Array, String, Number, Set, Map, Promise, parseFloat, parseInt, isNaN, out: {} };
  vm.runInNewContext(src.replace(/\}\s*$/, '') + '\n;out.api={get S(){return S},P,target,planText,bwPct,dayTitle,ssPartner,exList,canon,rkey,key,initSets};}', ctx);
  return ctx.out.api;
}

let checks = 0, fails = 0;
const eq = (x, y, m) => { checks++; if (JSON.stringify(x) !== JSON.stringify(y)) { fails++; if (fails <= 20) console.log('FAIL', m, JSON.stringify(x), '!=', JSON.stringify(y)); } };

// Target weight computed only from program.json fields and its documented targetRules.
function targetFromJson(ex, set, st) {
  const step = parseFloat(st.round) || 5, rw = x => Math.round(x / step) * step;
  let w = null, w2 = null;
  if (ex.kind === 'pct') {
    let m = parseFloat(st.maxes[ex.max]);
    const fb = J.settings.maxes.find(r => r.key === ex.max).fallbackMax;
    if (fb && !(m > 0)) m = parseFloat(st.maxes[fb]);
    if (m > 0) { w = rw(m * ex.maxFactor * set.percent / 100); if (set.percentHigh) w2 = rw(m * ex.maxFactor * set.percentHigh / 100); }
  }
  const bw = parseFloat(st.bw);
  if (ex.bodyweightPercent && bw > 0) w = rw(bw * ex.bodyweightPercent / 100);
  if (set.fixedWeight) w = +set.fixedWeight;
  return { w, wt: w != null ? (w2 != null && w2 !== w ? w + '–' + w2 + ' ' + st.unit : w + ' ' + st.unit) : '' };
}
const SETTINGS = [
  { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168', round: '5', unit: 'lb' },           // no clean-pull max: falls back to clean
  { maxes: { clean: '84', cleanpull: '102.5', squat: '137.5', bench: '92.5', deadlift: '166' }, bw: '76.2', round: '2.5', unit: 'kg' },
  { maxes: {}, bw: '', round: '5', unit: 'lb' },
];

for (const [who, vid] of [['w', 'full'], ['e', 'scaled']]) {
  const A = boot(who), V = J.variants[vid];
  eq(J.legacyKeys.person[who], vid, 'person mapping');
  eq(V.weeks.length, A.P.length, vid + ' week count');
  let sets = 0, exs = 0;
  V.weeks.forEach((w, wi) => {
    const pageNotes = A.P[wi].notes.map(n => (vid === 'scaled' && wi === 0 && /^Your version of /.test(n) ? J.scaling.weekNotes.prependedToWeek1 : n));
    if (vid === 'scaled' && wi === 0) eq(pageNotes.filter((n, i) => n !== A.P[wi].notes[i]).length, 1, 'scaled week 1: the one personal note is replaced');
    eq([w.index, w.number, w.label, w.notes], [wi, wi + 1, A.P[wi].t, pageNotes], `${vid} week ${wi + 1} header`);
    eq(w.days.length, 3, `${vid} week ${wi + 1} has 3 days`);
    w.days.forEach((d, di) => {
      const pd = A.P[wi].days[di], k = A.key(wi, di);
      eq([d.legacyKey, d.title, d.notes, d.exercises.length, d.injurySwaps.length], [k, A.dayTitle(wi, di), pd.notes, pd.ex.length, pd.alts.length], `${vid} ${k} header`);
      eq(d.injurySwaps.map(s => [s.text, s.name, s.sets, s.reps, s.for]), pd.alts.map(s => [s.text, s.name, s.sets, s.reps, s.for]), `${vid} ${k} injury swaps`);
      A.S.view = { w: wi, d: di };
      const items = A.exList(wi, di);
      d.exercises.forEach((e, i) => {
        exs++; const pe = pd.ex[i], id = `${vid} ${k} p${i} ${e.name}`;
        eq([e.index, e.legacyKey, e.kind, e.name, e.raw, e.cues], [i, items[i].key, pe.k, pe.n, pe.raw, pe.cue || []], id + ' identity');
        eq(e.planText, A.planText(pe), id + ' planText');
        eq(e.bodyweightPercent ?? null, A.bwPct(pe), id + ' bodyweightPercent');
        eq(e.supersetPartnerIndexes.map(j => d.exercises[j].name), A.ssPartner(items, i).slice().sort((x, y) => d.exercises.findIndex(z => z.name === x) - d.exercises.findIndex(z => z.name === y)), id + ' superset partners');
        eq([e.count ?? null, e.target ?? null, 'sheetLog' in e || 'log' in e], [pe.count ?? null, pe.target ?? null, false], id + ' count/target, and no sheet numbers');
        // what the page would store on first touch: one row per planned set, pi = set.index; one unplanned row for totals; none for run/text
        const init = A.initSets(pe).map(s => s.pi);
        eq(init, e.kind === 'total' ? [null] : (e.sets || []).map(s => s.index), id + ' stored set rows');
        (e.sets || []).forEach((s, pi) => {
          sets++; const ps = pe.sets[pi];
          eq([s.reps, s.percent ?? null, s.percentHigh ?? null, s.fixedWeight ?? null], [ps.r, ps.p ?? null, ps.p2 ?? null, ps.w ?? null], id + ' set ' + pi);
          for (const st of SETTINGS) {
            Object.assign(A.S.settings, { maxes: st.maxes, bw: st.bw, round: st.round, unit: st.unit });
            const t = A.target(pe, ps);
            eq(targetFromJson(e, s, st), { w: t.w, wt: t.wt }, id + ' set ' + pi + ' target with ' + JSON.stringify(st.maxes));
          }
        });
      });
    });
  });
  eq([exs, sets], [V.stats.exercises, V.stats.plannedSets], vid + ' stats');
  // name grouping tables
  const names = [...new Set(V.weeks.flatMap(w => w.days.flatMap(d => d.exercises.map(e => e.name))))];
  for (const [table, fn] of [['historyGroups', A.canon], ['renameGroups', A.rkey]]) {
    const g = {}; names.forEach(n => (g[fn(n)] = g[fn(n)] || []).push(n));
    eq(Object.fromEntries(Object.keys(g).sort().map(k => [k, g[k].sort()])), Object.fromEntries(Object.keys(J.names[table][vid]).sort().map(k => [k, J.names[table][vid][k]])), `${vid} ${table}`);
  }
}
// structure the port relies on
eq(J.variants.full.weeks.every((w, wi) => w.days.every((d, di) => d.exercises.length === J.variants.scaled.weeks[wi].days[di].exercises.length)), true, 'variants line up by position');
eq(J.variants.full.weeks.every(w => w.days.length === 3 && w.days.every(d => d.exercises.length >= 7)), true, 'no empty days');
console.log(fails ? `${fails} of ${checks} checks FAILED` : `all ${checks} checks passed`);
process.exit(fails ? 1 : 0);
