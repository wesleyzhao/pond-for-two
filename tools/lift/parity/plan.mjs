// What the program asks for: every exercise as the page reads it, and target weights under many settings.
import { PEOPLE, clone, pageWith, text } from './setup.mjs';

/** Every exercise of both variants: the plan text, superset partners, the rows first stored, and the day's subtitle. */
export function programSection() {
  const out = {};
  for (const who of PEOPLE) {
    const { api } = pageWith(who);
    out[who] = [];
    api.P.forEach((week, w) => week.days.forEach((day, d) => {
      api.S.view = { w, d };
      const items = api.exList(w, d);
      out[who].push({ title: api.dayTitle(w, d), exercises: items.map((it, i) => {
        const rows = api.initSets(it.e).map(s => s.pi);
        if (rows.some((pi, at) => pi !== null && pi !== at)) throw new Error('planned rows are not 0..n-1');
        return [api.planText(it.e), api.ssPartner(items, i), rows.length && rows[0] === null ? null : rows.length];
      }) });
    }));
  }
  return out;
}

const TARGET_SETTINGS = [
  { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168', round: '5', unit: 'lb' },
  { maxes: { clean: '84', cleanpull: '102.5', squat: '137.5', bench: '92.5', deadlift: '166' }, bw: '76.2', round: '2.5', unit: 'kg' },
  { maxes: {}, bw: '', round: '5', unit: 'lb' },
  { maxes: { clean: '185.5 lb', cleanpull: '0', squat: ' 302.5', bench: '1e2', deadlift: '-5' }, bw: 'abc', round: '1', unit: 'lb' },
  { maxes: { clean: '', cleanpull: '225', squat: '.5', bench: '205,5', deadlift: '365.' }, bw: '150.4', round: '10', unit: 'kg' },
  { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168', round: 'x', unit: 'lb' },
  { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168', round: '0', unit: 'lb' },
  { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168', round: '0.1', unit: 'lb' },
  { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168', round: '-5', unit: '' },
  { maxes: { clean: '+185', squat: '3e2kg', bench: '--205', deadlift: '0x10' }, bw: '1.5e2', round: '1e1', unit: 'lb' },
];

/** Target weight and text for one planned set of every distinct kind of exercise, under each of the settings above. */
export function targetsSection() {
  const out = {};
  for (const who of PEOPLE) {
    const { api } = pageWith(who);
    const seen = new Set(), at = [], sets = [];
    api.P.forEach((week, w) => week.days.forEach((day, d) => day.ex.forEach((e, i) => (e.sets || []).forEach((ps, pi) => {
      const kind = JSON.stringify([e.k, e.max, e.f, api.bwPct(e), ps]);
      if (seen.has(kind)) return;
      seen.add(kind); at.push([w, d, i, pi]); sets.push([e, ps]);
    }))));
    out[who] = {
      at,
      text: sets.map(([e, ps]) => api.target(e, ps).txt),
      bySettings: TARGET_SETTINGS.map(settings => {
        Object.assign(api.S.settings, { maxes: {}, bw: '', round: '5', unit: 'lb' }, clone(settings));
        const targets = sets.map(([e, ps]) => api.target(e, ps));
        return { settings, weight: targets.map(t => text(t.w)), weightText: targets.map(t => t.wt) };
      }),
    };
  }
  const { api } = pageWith('w');
  const reps = ['', '8', '1', '5 each leg', 'AMAP', 'max', '8-10', 'amap', '12 each side'];
  const added = { k: 'sr', n: 'Added', sets: reps.map(r => ({ r })) };
  return { ...out, addedText: reps.map((r, i) => [r, api.target(added, added.sets[i]).txt]), noPlan: api.target(added, null), twoRules: twoRules() };
}

// No exercise of the program has a percent of a max together with a bodyweight percent or a fixed
// weight, so which rule wins is asked of exercises made by hand, in the page's own shape.
const TWO_RULES = [
  { k: 'pct', n: 'Squat', max: 'squat', bw: 50, sets: [{ r: '5', p: 70 }] },
  { k: 'pct', n: 'Squat', max: 'squat', bw: 50, sets: [{ r: '5', p: 70, p2: 80 }] },
  { k: 'pct', n: 'Squat', max: 'squat', sets: [{ r: '5', p: 70, w: '45' }] },
  { k: 'pct', n: 'Squat', max: 'squat', sets: [{ r: '5', p: 70, p2: 80, w: '45' }] },
  { k: 'pct', n: 'Squat', max: 'squat', bw: 50, sets: [{ r: '5', p: 70, w: '45' }] },
  { k: 'pct', n: 'Front Squat', max: 'squat', f: 0.7, bw: 55, sets: [{ r: '3', p: 85, w: '42.5' }] },
  { k: 'sr', n: 'Weighted Dips', bw: 60, sets: [{ r: '8', w: '45' }] },
];

/** The page's target for each hand-made exercise, under settings with and without a max and a bodyweight. */
function twoRules() {
  const { api } = pageWith('w');
  const settings = [TARGET_SETTINGS[0], TARGET_SETTINGS[1], TARGET_SETTINGS[2],
    { ...TARGET_SETTINGS[0], bw: '' }, { ...TARGET_SETTINGS[0], bw: '0' }, { ...TARGET_SETTINGS[0], maxes: {} }];
  return TWO_RULES.map(exercise => ({
    exercise,
    bySettings: settings.map(these => {
      Object.assign(api.S.settings, { maxes: {}, bw: '', round: '5', unit: 'lb' }, clone(these));
      const target = api.target(exercise, exercise.sets[0]);
      return { settings: these, weight: text(target.w), weightText: target.wt, text: target.txt };
    }),
  }));
}
