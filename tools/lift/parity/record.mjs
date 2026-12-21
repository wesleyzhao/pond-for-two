// Writes down the page's days and timer with every set named by its place.
//
// The page's set ids are random, so a recorded day names a set "p3#0" (exercise p3, first row) and an
// added exercise "a#0" (first in the day's list). The Swift tests rewrite their own results the same way.

/** A day as the page stores it, with ids replaced by places. */
function recordDay(s) {
  const place = new Map((s.add || []).map((a, i) => [a.id, i]));
  const exKey = k => (k && k[0] === 'a' && place.has(k.slice(1)) ? 'a#' + place.get(k.slice(1)) : k);
  const setAt = new Map();
  const ex = {};
  for (const [k, x] of Object.entries(s.ex || {})) {
    const nk = exKey(k);
    ex[nk] = { note: x.note || '', c: x.c || 0, done: !!x.done, sets: (x.sets || []).map((t, i) => {
      setAt.set(k + '|' + t.id, nk + '#' + i);
      return { id: nk + '#' + i, pi: t.pi ?? null, w: t.w, r: t.r, done: !!t.done, note: t.note || '' };
    }) };
    if (x.nm) ex[nk].nm = x.nm;
  }
  const log = (s.log || []).map(l => ({ t: l.t, a: l.a, b: l.b, ex: exKey(l.ex), sid: setAt.get(l.ex + '|' + l.sid) ?? '?', lab: l.lab, ...(l.note ? { note: l.note } : {}) }));
  const add = (s.add || []).map((a, i) => ({ id: '#' + i, for: a.for || '', e: a.e }));
  return { date: s.date || '', note: s.note || '', ex, add, log };
}

/** Every stored day, by place, in key order. */
export function recordDays(sessions) {
  return Object.fromEntries(Object.keys(sessions).sort().map(k => [k, recordDay(sessions[k])]));
}

/** "p3#1" for the set with this id on that day, or "?" when the day has no such set. */
function setPlace(sessions, dayKey, sid) {
  const day = sessions[dayKey];
  if (!day || !sid) return '?';
  const recorded = recordDay(day);
  const keys = Object.keys(day.ex || {});
  for (let i = 0; i < keys.length; i++) {
    const at = (day.ex[keys[i]].sets || []).findIndex(t => t.id === sid);
    if (at >= 0) return Object.keys(recorded.ex)[i] + '#' + at;
  }
  return '?';
}

/** The page's timer, with the set it times named by place. */
export function recordTimer(S) {
  const T = S.timer;
  if (T.mode === 'idle') return T.k && T.sid ? { mode: 'idle', k: T.k, set: setPlace(S.sessions, T.k, T.sid) } : { mode: 'idle' };
  return { mode: T.mode, a: T.a, k: T.k, set: setPlace(S.sessions, T.k, T.sid), lab: T.lab };
}

/** The set the page would time next on the day in view, by place, or null. */
export function recordNext(page) {
  const { api } = page, S = api.S, k = api.key(S.view.w, S.view.d);
  const next = api.nextSet();
  if (!next) return null;
  const addAt = (S.sessions[k]?.add || []).findIndex(a => next.it.added && a.id === next.it.added.id);
  return (next.it.added ? 'a#' + addAt : next.it.key) + '#' + next.sets.indexOf(next.st);
}
