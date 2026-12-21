// Plays a list of steps (taps and typing) on the page and records its whole state after each one.
import { SECOND, T0, isoDay, pageWith } from './setup.mjs';
import { recordDays, recordNext, recordTimer } from './record.mjs';

/** One step of a scenario: what the person does. Each kind is delivered to the page's own listener. */
function act(page, step) {
  const { api } = page, S = api.S;
  const k = api.key(S.view.w, S.view.d);
  const exKey = place => (place.startsWith('a#') ? 'a' + S.sessions[k].add[+place.slice(2)].id : place);
  const row = ([place, index]) => { const key = exKey(place); const it = api.exList(S.view.w, S.view.d).find(i => i.key === key); return { exKey: key, sid: api.viewSets(k, it)[index].id }; };
  const [[kind, arg]] = Object.entries(step.do);
  switch (kind) {
    case 'view': S.view = { w: arg[0], d: arg[1] }; api.render(); break;
    case 'tick': { const r = row(arg); page.click({ dataset: { done: r.sid }, ...r }); break; }
    case 'start': { const r = row(arg); page.click({ dataset: { start: r.sid }, ...r }); break; }
    case 'edit': { const r = row(arg); page.type({ dataset: { f: arg[2] }, value: arg[3], ...r }); break; }
    case 'removeSet': { const r = row(arg); page.click({ dataset: { rm: r.sid }, ...r }); break; }
    case 'addSet': page.click({ dataset: { addset: exKey(arg) } }); break;
    case 'bar': page.bar(arg); break;
    case 'rest': page.chip(arg); break;
    case 'toggleDone': page.click({ dataset: { tdone: exKey(arg) } }); break;
    case 'count': page.click({ dataset: { cnt: String(arg[1]), k: exKey(arg[0]) } }); break;
    case 'addExercise': page.field('aName', arg.name); page.field('aSets', arg.sets); page.field('aReps', arg.reps); page.click({ id: 'aGo' }); break;
    case 'addSwap': page.click({ dataset: { alt: String(arg) } }); break;
    case 'removeExercise': page.click({ dataset: { rmex: exKey(arg) } }); break;
    case 'removeLog': page.click({ dataset: { rmlog: String(arg) } }); break;
    case 'date': page.type({ id: 'dDate', value: arg }); break;
    case 'today': page.click({ id: 'dToday' }); break;
    case 'dayNote': page.type({ id: 'dNote', value: arg }); break;
    case 'exNote': page.type({ dataset: { exnoteT: exKey(arg[0]) }, value: arg[1] }); break;
    case 'renameDay': page.renameField(exKey(arg[0]), arg[1]); page.click({ dataset: { rnday: exKey(arg[0]) } }); break;
    case 'renameWeekOn': page.renameField(exKey(arg[0]), arg[1]); page.click({ dataset: { rnall: exKey(arg[0]) } }); break;
    case 'renameUndo': page.click({ dataset: { rnundo: exKey(arg) } }); break;
    case 'stale': api.staleTimer(); break;
    default: throw new Error('unknown step ' + kind);
  }
}

/** Plays a scenario on the page and records the whole state after every step. */
export function scenario(name, who, { settings = {}, sessions = {}, view = [0, 0], probes = [] }, steps) {
  const page = pageWith(who, { settings, sessions, view });
  const { api } = page;
  let now = T0;
  const recorded = steps.map(step => {
    now += step.after ?? 5 * SECOND;
    page.clock.now = now;
    page.clearToast();
    act(page, step);
    const S = api.S;
    const names = {};
    for (const [w, d] of probes) names[api.key(w, d)] = api.exList(w, d).map(it => api.dispName(it, api.key(w, d)));
    return { do: step.do, at: now, today: isoDay(now), view: [S.view.w, S.view.d], toast: page.toast(), days: recordDays(S.sessions), timer: recordTimer(S), rest: S.settings.rest, next: recordNext(page), names };
  });
  return { name, who, settings, sessions, view, steps: recorded };
}
