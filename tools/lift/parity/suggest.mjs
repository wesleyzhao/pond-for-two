// Weight suggestions and reps placeholders for every row of an exercise, and what a tick stores.
import { PEOPLE, pageWith, seeded, text, unescape } from './setup.mjs';
import { dayLog } from './logs.mjs';

/** Placeholders and suggestions for every row of one exercise, and what ticking each open row would store. */
function suggestCase(name, who, settings, sessions, w, d, key) {
  const page = pageWith(who, { settings, sessions, view: [w, d] });
  const { api } = page, k = api.key(w, d);
  const items = api.exList(w, d), idx = items.findIndex(i => i.key === key), it = items[idx];
  const sets = api.viewSets(k, it), lt = api.lastTime(w, d, api.dispName(it, k));
  const html = api.renderEx(k, it, items, idx);
  const placeholders = f => [...html.matchAll(new RegExp(`data-f="${f}" value="[^"]*" placeholder="([^"]*)"`, 'g'))].map(m => unescape(m[1]));
  const wph = placeholders('w'), rph = placeholders('r');
  const sum = html.match(/<p class="ptxt">(\d+) of/);
  // Everything is asked before anything is ticked: a tick changes the rows the questions are asked of.
  const rows = sets.map((st, si) => {
    const ps = st.pi != null ? (it.e.sets || [])[st.pi] : null;
    const sug = api.suggestW(it.e, sets, si, api.target(it.e, ps), lt);
    return { day: text(api.daySuggest(it.e, sets, si)), last: text(api.lastW(it.e, sets, si, lt)), sug: sug ? [String(sug.v), sug.src] : null, wph: wph[si], rph: rph[si], ticked: null };
  });
  const open = sets.map(st => (st.done ? null : st.id));
  open.forEach((id, si) => {
    if (id == null) return;
    const before = JSON.stringify(api.S);
    page.click({ dataset: { done: id }, exKey: key, sid: id });
    const after = api.S.sessions[k].ex[key].sets[si];
    rows[si].ticked = [after.w, after.r];
    api.S = JSON.parse(before);
  });
  return { name, who, settings, sessions, w, d, key, rows, repsDone: sum ? +sum[1] : null };
}

/** Hand-picked cases for each rule, then 100 seeded random ones. */
export function suggestSection() {
  const w = pageWith('w').api;
  const squat300 = { maxes: { squat: '300' } };
  const today = sets => ({ w1d0: dayLog(w, 1, 0, { ex: { p3: { sets } } }) });
  const lastWeek = sets => ({ w0d0: dayLog(w, 0, 0, { ex: { p3: { sets } } }) });
  const cases = [
    suggestCase('targets from a max, nothing logged', 'w', squat300, {}, 1, 0, 'p3'),
    suggestCase('no max and no history', 'w', {}, {}, 1, 0, 'p3'),
    suggestCase('an earlier set above target scales the later percents', 'w', squat300, today([['160', '8', 1]]), 1, 0, 'p3'),
    suggestCase('an earlier set exactly on target falls through to the target', 'w', squat300, today([['150', '8', 1]]), 1, 0, 'p3'),
    suggestCase('an earlier set with no max scales by percent', 'w', {}, today([['100', '8', 1]]), 1, 0, 'p3'),
    suggestCase('the nearest ticked set is used, unticked and weightless ones are passed over', 'w', {}, today([['100', '8', 1], ['125', '5', 0], ['', '6', 1], ['0', '6', 1]]), 1, 0, 'p3'),
    suggestCase('same percent repeats the weight', 'w', {}, today([['100', '8', 1], ['120', '5', 1], ['145', '6', 1]]), 1, 0, 'p3'),
    suggestCase('last week by position and percent', 'w', {}, lastWeek([['100', '8', 1], ['120', '5', 1], ['140', '6', 1], ['140', '6', 1], ['140', '6', 1], ['145', '6', 1], ['145', '6', 1]]), 2, 0, 'p2'),
    suggestCase('last week: the lower median at a percent, and the nearest percent scaled', 'w', {}, lastWeek([['100', '8', 1], ['', '5', 1], ['140', '6', 1], ['150', '6', 1], ['145', '6', 1], ['155', '6', 0]]), 2, 0, 'p2'),
    suggestCase('last week: a tie between percents prefers the higher', 'w', {}, lastWeek([['100', '8', 1], ['', '', 0], ['140', '6', 1]]), 3, 0, 'p2'),
    suggestCase('last week typed with a unit is offered as typed', 'w', {}, lastWeek([['100 lb', '8', 1], ['120.50', '5', 1]]), 1, 0, 'p3'),
    suggestCase('sets-and-reps: the same position, then the last weight past the end', 'w', {},
      { w0d0: dayLog(w, 0, 0, { ex: { p4: { sets: [['85', '6', 1], ['', '6', 1], ['95', '6', 1]] } } }), w1d0: dayLog(w, 1, 0, { ex: { p4: { sets: [['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0]] } } }) }, 1, 0, 'p4'),
    suggestCase('sets-and-reps: last time shorter than today', 'w', {},
      { w0d0: dayLog(w, 0, 0, { ex: { p4: { sets: [['85', '6', 1], ['90', '6', 1]] } } }), w1d0: dayLog(w, 1, 0, { ex: { p4: { sets: [['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0], ['', '', 0]] } } }) }, 1, 0, 'p4'),
    suggestCase('a rep total copies last time by position', 'w', {}, { w0d0: dayLog(w, 0, 0, { ex: { p7: { sets: [['10', '40', 1], ['', '35', 1]] } } }), w1d0: dayLog(w, 1, 0, { ex: { p7: { sets: [['', '', 0], ['', '', 0], ['', '', 0]] } } }) }, 1, 0, 'p7'),
    suggestCase('a rep total with no history', 'w', {}, {}, 1, 0, 'p7'),
    suggestCase('a rep total counts whole reps of ticked sets only', 'w', {}, { w1d0: dayLog(w, 1, 0, { ex: { p7: { sets: [['', '40', 1], ['', '30.9', 1], ['', '25', 0], ['', 'ten', 1], ['', '0x10', 1], ['', ' 7 reps', 1], ['', '-3', 1]] } } }) }, 1, 0, 'p7'),
    suggestCase('a fixed plan weight is the suggestion', 'w', {}, { w0d1: dayLog(w, 0, 1, { ex: { p0: { sets: [['10', '15', 1]] } } }) }, 0, 1, 'p0'),
    suggestCase('bodyweight percent with history', 'w', { bw: '168' }, {}, 5, 0, 'p0'),
    suggestCase('a pct lift whose last time was a different kind', 'e', { maxes: { squat: '200' } }, {}, 1, 0, 'p2'),
  ];

  // Random cases: a lift, some history for it, part of today's session, and random settings.
  const rng = seeded(20261220);
  const pages = Object.fromEntries(PEOPLE.map(who => [who, pageWith(who).api]));
  const weights = (api, e, ps) => {
    const t = ps ? api.target(e, ps).w : null;
    const roll = rng.next();
    if (roll < 0.3 && t != null) return String(t);
    if (roll < 0.75) return String(20 + 5 * rng.int(56));
    if (roll < 0.85) return '';
    return rng.pick(['132.5', '0', 'bw', '45 lb', '-20', '1e2', ' 95 ']);
  };
  const logFor = (api, e) => {
    const plan = e.sets || [], count = e.k === 'total' ? 1 + rng.int(3) : Math.max(1, plan.length + rng.int(3) - 1);
    const filled = rng.int(count + 1);
    return { sets: Array.from({ length: count }, (_, i) => (i < filled
      ? [weights(api, e, plan[Math.min(i, plan.length - 1)]), rng.chance(0.8) ? String(1 + rng.int(12)) : '', rng.chance(0.8)]
      : ['', '', 0])) };
  };
  for (let n = 0; n < 100; n++) {
    const who = rng.pick(PEOPLE), api = pages[who];
    const w = 1 + rng.int(15), d = rng.int(3);
    const day = api.P[w].days[d].ex;
    const liftable = day.map((e, i) => [e, i]).filter(([e]) => e.k !== 'run' && e.k !== 'text');
    const pcts = liftable.filter(([e]) => e.k === 'pct');
    const [e, i] = rng.pick(rng.chance(0.6) && pcts.length ? pcts : liftable);
    const settings = { maxes: {}, bw: rng.chance(0.5) ? '168' : '', round: rng.pick(['5', '5', '2.5', '1', '10']), unit: rng.pick(['lb', 'kg']) };
    if (rng.chance(0.6)) settings.maxes = { clean: '185', cleanpull: rng.chance(0.5) ? '225' : '', squat: '300', bench: '205', deadlift: '365' };
    Object.assign(api.S.settings, { maxes: {}, bw: '', round: '5', unit: 'lb' }, settings);
    const sessions = {};
    const earlier = [];
    for (let pw = 0; pw < w; pw++) for (let pd = 0; pd < 3; pd++) api.P[pw].days[pd].ex.forEach((pe, pi) => { if (api.canon(pe.n) === api.canon(e.n)) earlier.push([pw, pd, pi, pe]); });
    for (let h = 0; h < 2 && earlier.length; h++) {
      if (!rng.chance(0.7)) continue;
      const [pw, pd, pi, pe] = rng.pick(earlier);
      sessions[api.key(pw, pd)] = dayLog(api, pw, pd, { date: rng.chance(0.5) ? '2026-12-0' + (1 + rng.int(9)) : '', ex: { ['p' + pi]: logFor(api, pe) } });
    }
    if (rng.chance(0.8)) sessions[api.key(w, d)] = dayLog(api, w, d, { ex: { ['p' + i]: logFor(api, e) } });
    cases.push(suggestCase('random ' + (n + 1), who, settings, sessions, w, d, 'p' + i));
  }
  return cases;
}
