// Builds logged days in the shape the page stores them, for use as a case's input.

let lastId = 0;
const newId = () => 't' + (++lastId).toString(36);

/** An exercise record as the page stores it: its planned rows, with `spec.sets` ([weight, reps, done, note]) laid over them. */
function exerciseLog(api, e, spec = {}) {
  const base = api.initSets(e).map(s => ({ ...s, id: newId() }));
  const rows = (spec.sets || []).map((v, i) => {
    const row = base[i] || { id: newId(), pi: base.length ? base[base.length - 1].pi : null, w: '', r: '', done: false, note: '' };
    return { ...row, w: v[0] ?? '', r: v[1] ?? '', done: !!v[2], note: v[3] ?? '' };
  });
  const out = { note: spec.note || '', c: spec.c || 0, done: !!spec.done, sets: rows.concat(base.slice(rows.length)) };
  if (spec.nm !== undefined) out.nm = spec.nm;
  return out;
}

/** A day as the page stores it. `spec.ex` maps exercise keys to `exerciseLog` specs; `spec.add` lists added exercises. */
export function dayLog(api, w, d, spec = {}) {
  const add = (spec.add || []).map(a => ({ id: a.id, for: a.for || '', e: { k: 'sr', n: a.name, sets: Array.from({ length: a.sets }, () => ({ r: a.reps || '' })) } }));
  const items = [...api.P[w].days[d].ex.map((e, i) => ['p' + i, e]), ...add.map(a => ['a' + a.id, a.e])];
  const ex = {};
  for (const [key, s] of Object.entries(spec.ex || {})) ex[key] = exerciseLog(api, items.find(i => i[0] === key)[1], s);
  return { date: spec.date || '', note: spec.note || '', ex, add, log: spec.log || [], u: 1 };
}
