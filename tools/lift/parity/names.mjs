// What exercises are called: the keys history and renames go by, and the name shown under rename settings.
import { PEOPLE, pageWith } from './setup.mjs';
import { dayLog } from './logs.mjs';

/** The history key and the rename key of every program name and of some awkward ones. */
export function namesSection() {
  const { api } = pageWith('w');
  const names = new Set();
  for (const who of PEOPLE) pageWith(who).api.P.forEach(w => w.days.forEach(d => d.ex.forEach(e => names.add(e.n))));
  ['', ' ', 's', 'S', 'ss', 'Bench Press', 'bench  PRESS!', 'BENCH', 'Back Squats', 'Glute Ham Raise', 'DB incline bench', 'Curls - Your Choice',
    '=', 'a-b_c', 'Press', 'Pres', '3 x 10', '100s', 'Abs', 'ABS', 'Face Pulls'].forEach(n => names.add(n));
  const unicode = ['Ünïcode Lünges', '深蹲', 'Café Curls', 'Приседания'];
  return {
    ascii: [...names].sort().map(n => [n, api.canon(n), api.rkey(n)]),
    unicode: unicode.map(n => [n, api.canon(n), api.rkey(n)]),
  };
}

/** How the page names every exercise of some days under rename settings, with the superset lines that use those names. */
function displayCase(name, who, settings, sessions, days) {
  const { api } = pageWith(who, { settings, sessions });
  const shown = {};
  for (const [w, d] of days) {
    api.S.view = { w, d };
    const k = api.key(w, d), items = api.exList(w, d);
    shown[k] = items.map((it, i) => [api.dispName(it, k), api.dayName(it, k) !== '', api.weekName(it, k) !== '', api.ssPartner(items, i)]);
  }
  return { name, who, settings, sessions, shown };
}

/** Renames in every shape the page has stored them, over days where the renamed lifts appear. */
export function displaySection() {
  const w = pageWith('w').api;
  const days = [[0, 0], [1, 0], [2, 0], [2, 1], [2, 2], [3, 1], [5, 0]];
  return [
    displayCase('no renames', 'w', {}, {}, days),
    displayCase('a rename from week 3 on', 'w', { names: { squat: { n: 'Goblet Squat', from: 2 } } }, {}, days),
    displayCase('an old rename stored as plain text applies to every week', 'w', { names: { squat: 'Goblet Squat', dbrow: 'Cable Row' } }, {}, days),
    displayCase('a cleared rename, a rename with no week and one with the week as text', 'w',
      { names: { squat: '', dbrow: { n: 'Cable Row' }, squatjump: { n: 'Pogo Jumps', from: '2' }, ab: { n: '', from: 0 }, curl: { from: 1 } } }, {}, days),
    displayCase('a day name beats a week name, and an empty day name is no name', 'w', { names: { squat: { n: 'Goblet Squat', from: 0 } } },
      { w2d0: dayLog(w, 2, 0, { ex: { p2: { nm: 'Squats' }, p3: { nm: '' } } }), w2d2: dayLog(w, 2, 2, { ex: { p4: { nm: 'Pogo Jumps' }, p3: { nm: 'Zercher Squat' } } }) }, days),
    displayCase('an added exercise takes a day name but never a week name', 'w', { names: { squat: { n: 'Goblet Squat', from: 0 } } },
      { w0d0: dayLog(w, 0, 0, { add: [{ id: 'x1', name: 'Squat', sets: 2 }, { id: 'x2', name: 'Plank', sets: 1 }], ex: { ax2: { nm: 'Side Plank' } } }) }, days),
    displayCase('names that is not a table is ignored', 'w', { names: 'Goblet Squat' }, {}, [[0, 0]]),
  ];
}
