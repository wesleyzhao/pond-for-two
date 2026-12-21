// What the page does where docs/PLAN.md decides otherwise.
import { boot } from '../page.mjs';
import { PAGE, pageWith } from './setup.mjs';
import { dayLog } from './logs.mjs';
import { scenario } from './scenario.mjs';

/** Places where docs/PLAN.md decides against the page. The page's answer is recorded so the Swift tests can show the difference. */
export function deviationsSection() {
  const w = pageWith('w').api;
  const benchPress = { w0d1: dayLog(w, 0, 1, { ex: { p1: { sets: [['135', '8', 1], ['155', '5', 1]] } } }) };
  const bench = pageWith('w', { sessions: benchPress, view: [2, 1] }).api.lastTime(2, 1, 'Bench');

  // The same lift sits at a different place in each day, so each step names it by where it is that day.
  const e = pageWith('e').api;
  const squats = (wi, di) => { const i = e.P[wi].days[di].ex.findIndex(x => x.n === 'Squats'); if (i < 0) throw new Error(`no Squats in w${wi}d${di}`); return 'p' + i; };
  const early = squats(2, 0), late = squats(5, 0);

  const twoRenames = scenario('a second rename from a later week', 'e', { view: [2, 0], probes: [[1, 0], [2, 0], [4, 0], [5, 0], [9, 0]] }, [
    { do: { renameWeekOn: [early, 'Goblet Squats'] } },
    { do: { view: [5, 0] } },
    { do: { renameWeekOn: [late, 'Box Squats'] } },
  ]);
  const undoLater = scenario('use original name, from a later week', 'e', { view: [2, 0], probes: [[1, 0], [2, 0], [4, 0], [5, 0], [9, 0]] }, [
    { do: { renameWeekOn: [early, 'Goblet Squats'] } },
    { do: { view: [5, 0] } },
    { do: { renameUndo: late } },
  ]);
  const typedOriginal = scenario('the original name typed from a later week', 'e', { view: [2, 0], probes: [[1, 0], [2, 0], [4, 0], [5, 0], [9, 0]] }, [
    { do: { renameWeekOn: [early, 'Goblet Squats'] } },
    { do: { view: [5, 0] } },
    { do: { renameWeekOn: [late, 'Squats'] } },
  ]);
  const names = s => s.steps[s.steps.length - 1].names;

  // The page's ids are random, so they are not written down (the file must be the same on every run):
  // only how many rows there are and how many ids two openings of the same exercise share.
  const first = boot(PAGE, 'w'), again = boot(PAGE, 'w');
  const squat = first.api.P[0].days[0].ex[3];
  const firstIds = first.api.initSets(squat).map(s => s.id), againIds = again.api.initSets(squat).map(s => s.id);
  return {
    benchPressToBench: { sessions: benchPress, w: 2, d: 1, lookFor: 'Bench', pageFinds: bench ? [bench.w, bench.d] : null },
    twoRenames: { steps: twoRenames.steps.map(s => s.do), pageShows: names(twoRenames) },
    undoFromLaterWeek: { steps: undoLater.steps.map(s => s.do), pageShows: names(undoLater) },
    originalTypedFromLaterWeek: { steps: typedOriginal.steps.map(s => s.do), pageShows: names(typedOriginal) },
    setIds: { rows: firstIds.length, distinct: new Set(firstIds).size, sharedBetweenTwoOpenings: firstIds.filter(id => againIds.includes(id)).length },
  };
}
