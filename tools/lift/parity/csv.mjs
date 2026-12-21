// The page's CSV export, and how it prints a length of time.
import { SAMPLE, SECOND, T0, pageWith } from './setup.mjs';
import { dayLog } from './logs.mjs';

/** The CSV the page exports. The "Week of" column is blanked: Paddle drops the sheet's fixed labels (P3). */
function csvCase(name, who, settings, sessions) {
  const { api } = pageWith(who, { settings, sessions });
  api.P.forEach(week => { week.t = ''; });
  return { name, who, settings, sessions, csv: api.csv() };
}

/** An empty log, the web app's sample day, a log with every kind of row, and the scaled program. */
export function csvSection() {
  const w = pageWith('w').api, e = pageWith('e').api;
  const sample = Object.fromEntries(Object.entries(SAMPLE).filter(([id]) => id !== 'settings').map(([id, row]) => [id, JSON.parse(row.j)]));
  const entry = (t, a, seconds, ex, sid, lab, note) => ({ t, a, b: a + seconds * SECOND, ex, sid, lab, ...(note ? { note } : {}) });
  const timed = dayLog(w, 0, 0, { date: '2026-12-21', ex: { p3: { sets: [['150', '8', 1], ['180', '5', 1]] } } });
  const [first, second] = timed.ex.p3.sets;
  timed.log = [entry('set', T0, 45, 'p3', first.id, 'Squat · set 1'), entry('break', T0 + 45 * SECOND, 125, 'p3', first.id, 'Squat · set 1'),
    entry('set', T0 + 200 * SECOND, 3725, 'p3', first.id, 'Squat · set 1'), entry('break', T0 + 300 * SECOND, 59.5, 'p3', second.id, 'Squat · set 2'),
    entry('set', T0 + 400 * SECOND, 30, 'p9', 'gone', 'Removed · set 1', 'ended when Squat · set 2 was saved')];
  const mixed = {
    w2d0: dayLog(w, 2, 0, { date: '2026-12-28', note: 'Good day, "really" good,\nsecond line', ex: {
      p2: { note: 'belt on, from set 3', sets: [['150', '5', 1, 'easy'], ['', '', 0], ['', '4', 0], ['205', '', 0, 'missed, 1 rep']] },
      p3: { note: 'only a note' }, p6: { sets: [['', '40', 1], ['', '', 0, 'stopped']] }, p4: { nm: 'Back, Extensions', sets: [['25', '10', 1]] } } }),
    w0d2: dayLog(w, 0, 2, { ex: { p0: { done: true }, p8: { note: 'skipped' }, p9: { c: 12, note: 'two short' }, p1: { sets: [['225', '5', 1]] } } }),
    w0d0: timed,
    w10d1: dayLog(w, 10, 1, { date: '2027-02-20', add: [{ id: 'x1', name: 'Face Pulls', sets: 2, reps: '12', for: 'for shoulders' }], ex: { ax1: { sets: [['30', '12', 1], ['30', '', 0]] } } }),
    w99d0: { date: '', note: 'outside the program', ex: {}, add: [], log: [] },
    notaday: { date: '', note: 'not a day', ex: {}, add: [], log: [] },
  };
  return [
    csvCase('an empty log', 'w', {}, {}),
    csvCase('the sample day with maxes', 'w', { maxes: { clean: '185', squat: '300' }, bw: '168' }, sample),
    csvCase('several days: notes, runs, timings, an added exercise, quoting', 'w', { maxes: { squat: '300', clean: '185' }, unit: 'kg', round: '2.5', names: { hangclean: { n: 'Power Cleans', from: 2 } } }, mixed),
    csvCase('scaled program', 'e', { maxes: { squat: '200' } }, { w0d0: dayLog(e, 0, 0, { ex: { p2: { sets: [['35', '12', 1]] }, p3: { sets: [['100', '8', 1]] } } }) }),
  ];
}

/** How the page prints a length of time. */
export function durationSection() {
  const { api } = pageWith('w');
  return [0, 1, 499, 500, 999, 1500, 59499, 59500, 60000, 61000, 599999, 3599499, 3599500, 3600000, 3725000, 86400000, -1, -5000].map(ms => [ms, api.fmt(ms)]);
}
