#!/usr/bin/env node
// Writes ios/Packages/PondKit/Tests/LiftCoreTests/Fixtures/parity.json: inputs and what the workout web
// page itself answers for them. The Swift tests replay the inputs and compare, so they need no Node.
//
//   node tools/lift/parity.mjs [path-to-workout-web-app]      default: $LIFT_WEB_APP or ../workout-web-app
//
// Every expected value comes from the page's own functions and event listeners (see page.mjs). The page's
// set ids are random, so recorded days name a set by its place ("p3#0": exercise p3, first row) and an
// added exercise by its place in the day's list ("a#0"). The Swift tests rewrite their own results the same way.
//
// The cases are in parity/, one kind of question per file. Node 18 or later, no packages, no network.
// The output is the same on every run.
import fs from 'node:fs';
import { dirname, join } from 'node:path';
import { PAGE, ROOT, SOURCE } from './parity/setup.mjs';
import { programSection, targetsSection } from './parity/plan.mjs';
import { displaySection, namesSection } from './parity/names.mjs';
import { lastTimeSection } from './parity/last-time.mjs';
import { suggestSection } from './parity/suggest.mjs';
import { scenariosSection } from './parity/scenarios.mjs';
import { loggedSection } from './parity/logged.mjs';
import { csvSection, durationSection } from './parity/csv.mjs';
import { deviationsSection } from './parity/deviations.mjs';

const OUT = join(ROOT, 'ios/Packages/PondKit/Tests/LiftCoreTests/Fixtures/parity.json');

const sections = {
  program: programSection(),
  names: namesSection(),
  targets: targetsSection(),
  display: displaySection(),
  lastTime: lastTimeSection(),
  suggest: suggestSection(),
  scenarios: scenariosSection(),
  logged: loggedSection(),
  csv: csvSection(),
  durations: durationSection(),
  deviations: deviationsSection(),
};

/** One case per line, so a change to one case is one line of diff. */
function render(all) {
  const lines = ['{', `"source":${JSON.stringify({ repo: SOURCE.source.repo, commit: SOURCE.source.commit, sha256: PAGE.sha256 })},`];
  const names = Object.keys(all);
  names.forEach((name, n) => {
    const value = all[name], comma = n < names.length - 1 ? ',' : '';
    if (Array.isArray(value)) {
      lines.push(`"${name}":[`);
      value.forEach((item, i) => lines.push(JSON.stringify(item) + (i < value.length - 1 ? ',' : '')));
      lines.push(']' + comma);
    } else {
      lines.push(`"${name}":{`);
      const keys = Object.keys(value);
      keys.forEach((key, i) => lines.push(`${JSON.stringify(key)}:${JSON.stringify(value[key])}` + (i < keys.length - 1 ? ',' : '')));
      lines.push('}' + comma);
    }
  });
  lines.push('}');
  return lines.join('\n') + '\n';
}

const output = render(sections);
JSON.parse(output);
fs.mkdirSync(dirname(OUT), { recursive: true });
fs.writeFileSync(OUT, output);
const count = Object.fromEntries(Object.entries(sections).map(([k, v]) => [k, Array.isArray(v) ? v.length : Object.keys(v).length]));
console.log(`${OUT}: ${Buffer.byteLength(output)} bytes`, JSON.stringify(count));
