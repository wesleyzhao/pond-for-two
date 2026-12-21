// Which earlier session the page finds for an exercise, and what it shows of it.
import { pageWith, plain } from './setup.mjs';
import { dayLog } from './logs.mjs';

/** What `lastTime` finds, with the summary the page shows for it and the earlier set at each position. */
function lastTimeCase(name, who, sessions, w, d, lookFor, settings = {}) {
  const { api } = pageWith(who, { sessions, settings, view: [w, d] });
  const found = api.lastTime(w, d, lookFor);
  let expect = null;
  if (found) {
    const html = api.renderLast(found, w);
    const part = cls => { const m = html.match(new RegExp(`<div class="${cls}">(.*?)</div>`)); return m ? plain(m[1]) : ''; };
    expect = {
      w: found.w, d: found.d, key: found.it.added ? 'a#' + sessions[api.key(found.w, found.d)].add.findIndex(a => a.id === found.it.added.id) : found.it.key,
      date: found.s.date || '', shown: html !== '', body: part('lws'), notes: part('lwn').replace(/^“|”$/g, ''),
      previous: Array.from({ length: (found.x.sets || []).length + 1 }, (_, i) => { const s = api.prevSetVal(found, i); return s ? [s.w, s.r] : null; }),
    };
  }
  return { name, who, settings, sessions, w, d, lookFor, expect };
}

/** One case per rule of the search: which weeks and days are tried, what counts as data, which names match. */
export function lastTimeSection() {
  const w = pageWith('w').api, e = pageWith('e').api;
  const squat = { sets: [['150', '8', 1], ['180', '5', 1], ['210', '6', 1], ['210', '6', 1]], note: 'felt good' };
  const week0 = { w0d0: dayLog(w, 0, 0, { date: '2026-12-07', ex: { p0: { done: true }, p3: squat, p7: { sets: [['10', '40', 1], ['', '35', 1]] } } }) };
  const empty = { w1d0: dayLog(w, 1, 0, { ex: { p3: {} } }) };
  const added = id => ({ id, name: 'squat', sets: 2, reps: '5' });
  const cases = [
    lastTimeCase('the same day of the week before', 'w', week0, 1, 0, 'Squat'),
    lastTimeCase('another day of the week before', 'w', week0, 1, 1, 'Squat'),
    lastTimeCase('plural and the back squat alias reach the same lift', 'w', week0, 2, 0, 'Back Squat'),
    lastTimeCase('plural name', 'w', week0, 2, 0, 'Squats'),
    lastTimeCase('nothing before week 1', 'w', week0, 0, 0, 'Squat'),
    lastTimeCase('a name with no letters or digits finds nothing', 'w', week0, 1, 0, '---'),
    lastTimeCase('a different lift finds nothing', 'w', week0, 1, 0, 'Deadlift'),
    lastTimeCase('a week whose record is empty is skipped', 'w', { ...week0, ...empty }, 2, 0, 'Squats'),
    lastTimeCase('the nearest week wins', 'w', { ...week0, w1d0: dayLog(w, 1, 0, { ex: { p3: { sets: [['155', '8', 1]] } } }) }, 2, 0, 'Squats'),
    lastTimeCase('the same day number is tried first, then the others in order', 'w',
      { w0d0: dayLog(w, 0, 0, { add: [added('x1')], ex: { ax1: { sets: [['50', '5', 1]] } } }), w0d1: dayLog(w, 0, 1, { add: [added('x2')], ex: { ax2: { sets: [['60', '5', 1]] } } }),
        w0d2: dayLog(w, 0, 2, { add: [added('x3')], ex: { ax3: { sets: [['70', '5', 1]] } } }) }, 1, 2, 'Squat'),
    lastTimeCase('day 2 looks at day 2, then 1, then 3', 'w',
      { w0d0: dayLog(w, 0, 0, { add: [added('x1')], ex: { ax1: { sets: [['50', '5', 1]] } } }), w0d2: dayLog(w, 0, 2, { add: [added('x3')], ex: { ax3: { sets: [['70', '5', 1]] } } }) }, 1, 1, 'Squat'),
    lastTimeCase('an exercise note alone counts as data', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p3: { note: 'skipped, sore knee' } } }) }, 1, 0, 'Squat'),
    lastTimeCase('a set note alone counts as data', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p3: { sets: [['', '', 0, 'bar felt heavy']] } } }) }, 1, 0, 'Squat'),
    lastTimeCase('a run count', 'w', { w0d2: dayLog(w, 0, 2, { date: '2026-12-11', ex: { p9: { c: 12 } } }) }, 1, 2, '15-10s'),
    lastTimeCase('a finished warm-up', 'w', week0, 1, 0, 'Dynamic Warm-Up'),
    lastTimeCase('a warm-up with only a note shows no body', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p0: { note: 'short on time' } } }) }, 1, 0, 'Dynamic Warm-Up'),
    lastTimeCase('a rep total', 'w', week0, 1, 0, 'Abs'),
    lastTimeCase('weights only, reps only and a gap', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p3: { sets: [['150', '', 1], ['', '5', 1], ['', '', 0], ['210', '6', 1], ['', '', 0]] } } }) }, 1, 0, 'Squat'),
    lastTimeCase('reps only shows no unit', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p1: { sets: [['', '5', 1], ['', '5', 1]] } } }) }, 1, 0, 'Squat Jumps'),
    lastTimeCase('notes are joined and cut at 140 characters', 'w',
      { w0d0: dayLog(w, 0, 0, { ex: { p3: { note: 'a'.repeat(100), sets: [['150', '8', 1, 'b'.repeat(30)], ['180', '5', 1, 'c'.repeat(30)]] } } }) }, 1, 0, 'Squat'),
    lastTimeCase('text with markup characters comes through as typed', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p3: { note: '<b>"5 & 5"</b>', sets: [['1<2', "3'", 1]] } } }) }, 1, 0, 'Squat'),
    lastTimeCase('an added exercise with the same name counts', 'w', { w0d1: dayLog(w, 0, 1, { add: [added('x1')], ex: { ax1: { sets: [['95', '5', 1]] } } }) }, 1, 0, 'Squat'),
    lastTimeCase('a day rename is found under the new name', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p3: { ...squat, nm: 'Box Squat' } } }) }, 1, 0, 'Box Squat'),
    lastTimeCase('a day rename hides the day from the old name', 'w', { w0d0: dayLog(w, 0, 0, { ex: { p3: { ...squat, nm: 'Box Squat' } } }) }, 1, 0, 'Squat'),
    lastTimeCase('a rename from a week on is found under the new name', 'w', week0, 1, 0, 'Box Squat', { names: { squat: { n: 'Box Squat', from: 0 } } }),
    lastTimeCase('a rename from a later week leaves earlier weeks under the old name', 'w', week0, 2, 0, 'Box Squat', { names: { squat: { n: 'Box Squat', from: 1 } } }),
    lastTimeCase('two exercises share a name and the first has no data', 'w',
      { w0d0: dayLog(w, 0, 0, { add: [added('x1')], ex: { p3: {}, ax1: { sets: [['95', '5', 1]] } } }) }, 1, 0, 'Squat'),
    lastTimeCase('glute ham raises and glute hams are one lift', 'w', { w0d2: dayLog(w, 0, 2, { ex: { p6: { sets: [['', '8', 1]] } } }) }, 4, 2, 'Glute Hams'),
    lastTimeCase('scaled: one name stands in for several lifts', 'e', { w2d1: dayLog(e, 2, 1, { ex: { p2: { sets: [['', '10', 1]] } } }) }, 3, 1, 'Assisted Pull Ups'),
    lastTimeCase('a week older than the one before is headed by its number', 'w', week0, 5, 0, 'Squats'),
  ];
  return cases;
}
