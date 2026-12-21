// The sessions the Swift tests replay step by step: timing, ticking, editing, adding and renaming.
import { HOUR, MINUTE, SECOND, pageWith } from './setup.mjs';
import { dayLog } from './logs.mjs';
import { scenario } from './scenario.mjs';

/** Each scenario is named for the behavior it pins down. `after` is the time since the step before, 5 s when not given. */
export function scenariosSection() {
  const w = pageWith('w').api;
  const maxes = { maxes: { clean: '185', squat: '300', bench: '205', deadlift: '365' }, bw: '168' };
  const find = (api, test) => { for (let wi = 0; wi < 16; wi++) for (let di = 0; di < 3; di++) { const i = api.P[wi].days[di].ex.findIndex(test); if (i >= 0) return [wi, di, 'p' + i]; } throw new Error('no such exercise'); };
  const eachLeg = find(w, x => (x.sets || []).some(s => /each leg/.test(s.r)));
  const amap = find(w, x => (x.sets || []).some(s => s.r === 'AMAP'));
  const toFailure = find(w, x => (x.sets || []).some(s => s.r === 'max'));
  const repsAt = (api, [wi, di, key], test) => api.P[wi].days[di].ex[+key.slice(1)].sets.findIndex(s => test(s.r));
  const allDone = api => { const ex = {}; api.P[0].days[0].ex.forEach((x, i) => { if (x.k !== 'run' && x.k !== 'text') ex['p' + i] = { sets: api.initSets(x).map(() => ['100', '5', 1]) }; }); return dayLog(api, 0, 0, { ex }); };
  return [
    scenario('time a set, rest, end the rest', 'w', { settings: maxes }, [
      { do: { start: ['p3', 0] } },
      { do: { start: ['p3', 0] } },
      { do: { bar: 'tSave' }, after: 45 * SECOND },
      { do: { rest: 90 } },
      { do: { bar: 'tEnd' }, after: 2 * MINUTE },
      { do: { bar: 'tStart' } },
      { do: { removeLog: 0 } },
    ]),
    scenario('ticking without a timer starts a rest, and the next tick ends it', 'w', { settings: maxes }, [
      { do: { tick: ['p3', 0] } },
      { do: { tick: ['p3', 1] }, after: MINUTE },
      { do: { bar: 'tNext' }, after: 30 * SECOND },
      { do: { bar: 'tSave' }, after: 20 * SECOND },
    ]),
    scenario('saving a different set ends the one being timed', 'w', {}, [
      { do: { start: ['p3', 0] } },
      { do: { start: ['p3', 1] }, after: 10 * SECOND },
      { do: { tick: ['p4', 0] }, after: 10 * SECOND },
    ]),
    scenario('sets and rests over 30 minutes are not logged', 'w', {}, [
      { do: { start: ['p3', 0] } },
      { do: { bar: 'tSave' }, after: 30 * MINUTE + 1 },
      { do: { bar: 'tEnd' }, after: 30 * MINUTE + 1 },
      { do: { start: ['p3', 1] } },
      { do: { bar: 'tSave' }, after: 30 * MINUTE },
      { do: { bar: 'tEnd' }, after: 30 * MINUTE },
    ]),
    scenario('stopping the timer logs nothing', 'w', {}, [
      { do: { start: ['p3', 2] } },
      { do: { bar: 'tCancel' }, after: 20 * SECOND },
      { do: { bar: 'tStart' } },
      { do: { bar: 'tCancel' } },
    ]),
    scenario('next set goes on from the last timed set and wraps', 'w', {}, [
      { do: { tick: ['p7', 0] } },
      { do: { bar: 'tNext' } },
      { do: { bar: 'tSave' } },
      { do: { tick: ['p6', 3] } },
      { do: { bar: 'tEnd' } },
    ]),
    scenario('nothing left to time', 'w', { sessions: { w0d0: allDone(w) } }, [
      { do: { bar: 'tStart' } },
      { do: { tick: ['p7', 0] }, after: 2 * SECOND },
      { do: { bar: 'tStart' }, after: 2 * SECOND },
    ]),
    scenario('a timer left running on another day', 'w', {}, [
      { do: { start: ['p3', 0] } },
      { do: { view: [0, 1] } },
      { do: { tick: ['p1', 0] }, after: 30 * SECOND },
      { do: { start: ['p1', 1] }, after: 30 * SECOND },
      { do: { view: [0, 0] } },
      { do: { bar: 'tSave' }, after: 30 * SECOND },
      { do: { bar: 'tNext' } },
    ]),
    scenario('unticking keeps what was logged', 'w', { settings: maxes }, [
      { do: { tick: ['p3', 0] } },
      { do: { tick: ['p3', 0] } },
      { do: { tick: ['p3', 0] } },
    ]),
    scenario('typing, adding and removing sets', 'w', {}, [
      { do: { edit: ['p3', 1, 'w', '182.5'] } },
      { do: { edit: ['p3', 1, 'r', '5'] } },
      { do: { edit: ['p3', 1, 'note', 'slow off the floor'] } },
      { do: { addSet: 'p3' } },
      { do: { removeSet: ['p3', 0] } },
      { do: { start: ['p3', 1] } },
      { do: { removeSet: ['p3', 1] } },
      { do: { addSet: 'p7' } },
      { do: { edit: ['p7', 1, 'r', '25'] } },
      { do: { removeSet: ['p7', 0] } },
      { do: { removeSet: ['p7', 0] } },
      { do: { addSet: 'p7' } },
    ]),
    scenario('a rep total copies last time when ticked empty', 'w', { view: [1, 0], sessions: { w0d0: dayLog(w, 0, 0, { ex: { p7: { sets: [['10', '40', 1], ['', '35', 1]] } } }) } }, [
      { do: { tick: ['p7', 0] } },
      { do: { addSet: 'p7' } },
      { do: { tick: ['p7', 1] } },
      { do: { addSet: 'p7' } },
      { do: { tick: ['p7', 2] } },
    ]),
    scenario('a rep total with no earlier session stays empty', 'w', {}, [
      { do: { tick: ['p7', 0] } },
    ]),
    scenario('runs and the warm-up', 'w', { view: [0, 2] }, [
      { do: { toggleDone: 'p0' } },
      { do: { toggleDone: 'p0' } },
      { do: { count: ['p9', 1] } },
      { do: { count: ['p9', 1] } },
      { do: { count: ['p9', -1] } },
      { do: { count: ['p9', -1] } },
      { do: { count: ['p9', -1] } },
    ]),
    scenario('a run count sets the date, an undone warm-up does not', 'w', { view: [0, 2], sessions: { w0d2: dayLog(w, 0, 2, { ex: { p0: { done: true } } }) } }, [
      { do: { toggleDone: 'p0' } },
      { do: { count: ['p9', -1] } },
    ]),
    scenario('added exercises and injury swaps', 'w', {}, [
      { do: { addExercise: { name: '  Face Pulls ', sets: '4', reps: ' 12 ' } } },
      { do: { addExercise: { name: 'Stretch', sets: '', reps: '' } } },
      { do: { addExercise: { name: 'Carries', sets: '99', reps: '40 yd' } } },
      { do: { addExercise: { name: 'Nothing planned', sets: '-2', reps: '5' } } },
      { do: { addExercise: { name: 'Typed sets', sets: 'many', reps: '5' } } },
      { do: { addExercise: { name: '   ', sets: '3', reps: '5' } } },
      { do: { addSwap: 0 } },
      { do: { tick: ['a#0', 0] } },
      { do: { addSet: 'a#3' } },
      { do: { tick: ['a#3', 0] } },
      { do: { start: ['a#1', 2] } },
      { do: { removeExercise: 'a#1' } },
      { do: { bar: 'tSave' } },
      { do: { tick: ['a#4', 1] } },
      { do: { renameDay: ['a#0', 'Band Pull Aparts'] } },
    ]),
    scenario('the date, and notes', 'w', {}, [
      { do: { date: '2026-12-01' } },
      { do: { tick: ['p4', 0] } },
      { do: { dayNote: 'Slept badly, kept it light.' } },
      { do: { exNote: ['p5', 'left knee'] } },
      { do: { today: true } },
      { do: { date: '' } },
      { do: { start: ['p4', 1] } },
    ]),
    scenario('reps come from the plan: each leg, as many as possible, to failure', 'w', { settings: maxes, view: [eachLeg[0], eachLeg[1]] }, [
      { do: { tick: [eachLeg[2], repsAt(w, eachLeg, r => /each leg/.test(r))] } },
      { do: { view: [amap[0], amap[1]] } },
      { do: { tick: [amap[2], repsAt(w, amap, r => r === 'AMAP')] } },
      { do: { view: [toFailure[0], toFailure[1]] } },
      { do: { tick: [toFailure[2], repsAt(w, toFailure, r => r === 'max')] } },
    ]),
    scenario('scaled: a fixed warm-up weight and bodyweight percent', 'e', { settings: { bw: '140' }, view: [0, 1] }, [
      { do: { tick: ['p0', 0] } },
      { do: { edit: ['p0', 1, 'w', '5'] } },
      { do: { tick: ['p0', 1] } },
    ]),
    scenario('the weight typed on one set carries to the next percent', 'w', { settings: maxes }, [
      { do: { edit: ['p3', 0, 'w', '160'] } },
      { do: { tick: ['p3', 0] } },
      { do: { tick: ['p3', 1] } },
      { do: { tick: ['p3', 2] } },
    ]),
    scenario('a set already saved cannot be timed, and starting a set ends a rest', 'w', {}, [
      { do: { tick: ['p3', 0] } },
      { do: { start: ['p3', 0] } },
      { do: { start: ['p3', 1] }, after: 40 * SECOND },
    ]),
    scenario('a timer forgotten for more than three hours is dropped', 'w', {}, [
      { do: { start: ['p3', 0] } },
      { do: { stale: true }, after: 3 * HOUR },
      { do: { stale: true }, after: 1 },
      { do: { tick: ['p3', 0] } },
      { do: { stale: true }, after: 3 * HOUR + 1 },
    ]),
    scenario('rename for one day', 'e', { probes: [[0, 0], [1, 0]] }, [
      { do: { renameDay: ['p3', 'Box Squat'] } },
      { do: { tick: ['p3', 0] } },
      { do: { renameDay: ['p3', '  Low   Box\tSquat  '] } },
      { do: { renameDay: ['p3', 'x'.repeat(70)] } },
      { do: { renameDay: ['p3', '   '] } },
      { do: { renameDay: ['p3', 'Squat'] } },
      { do: { renameDay: ['p4', 'Good Mornings'] } },
      { do: { renameUndo: 'p4' } },
    ]),
    scenario('rename from this week on', 'e', { view: [2, 0], probes: [[0, 0], [1, 0], [2, 0], [3, 0], [9, 0]] }, [
      { do: { renameDay: ['p2', 'Tempo Squats'] } },
      { do: { renameWeekOn: ['p2', 'Goblet Squats'] } },
      { do: { tick: ['p2', 0] } },
      { do: { renameDay: ['p2', 'Squats'] } },
      { do: { renameUndo: 'p2' } },
      { do: { renameDay: ['p2', 'Goblet Squats'] } },
      { do: { renameWeekOn: ['p2', '   '] } },
      { do: { renameUndo: 'p2' } },
      { do: { renameWeekOn: ['p2', 'Front Squats'] } },
      { do: { renameWeekOn: ['p2', 'Squats'] } },
    ]),
  ];
}
