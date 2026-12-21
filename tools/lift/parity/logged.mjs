// Which days the page counts as logged.
import { MINUTE, T0, pageWith } from './setup.mjs';
import { dayLog } from './logs.mjs';

/** Whether the page counts a day as logged. */
export function loggedSection() {
  const w = pageWith('w').api;
  const cases = {
    'nothing stored': null,
    'an empty day': dayLog(w, 0, 2, {}),
    'weights typed but nothing ticked': dayLog(w, 0, 2, { ex: { p1: { sets: [['225', '5', 0]] }, p0: { note: 'late start' } }, note: 'tired' }),
    'a ticked set': dayLog(w, 0, 2, { ex: { p1: { sets: [['', '', 1]] } } }),
    'the warm-up done': dayLog(w, 0, 2, { ex: { p0: { done: true } } }),
    'a run counted': dayLog(w, 0, 2, { ex: { p9: { c: 1 } } }),
    'a timer entry only': dayLog(w, 0, 2, { log: [{ t: 'break', a: T0, b: T0 + MINUTE, ex: 'p1', sid: 'gone', lab: 'Deadlift · set 1' }] }),
  };
  return Object.entries(cases).map(([name, day]) => {
    const sessions = day ? { w0d2: day } : {};
    return { name, sessions, logged: pageWith('w', { sessions }).api.dayHas(0, 2) };
  });
}
