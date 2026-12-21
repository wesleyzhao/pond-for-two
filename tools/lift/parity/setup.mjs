// What every parity section starts from: the web page, the sample log, a fixed clock and a fixed
// time zone, so the fixture is the same on every run and on every machine.
import fs from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { boot, readPage } from '../page.mjs';

// parity.mjs imports this module first, so the zone is set before any section makes a date.
process.env.TZ = 'UTC';

const HERE = dirname(fileURLToPath(import.meta.url));
export const ROOT = join(HERE, '../../..');
const REPO = process.argv[2] || process.env.LIFT_WEB_APP || join(ROOT, '../workout-web-app');
export const SOURCE = JSON.parse(fs.readFileSync(join(ROOT, 'docs/design/workout/program.json'), 'utf8'));
export const PAGE = readPage(REPO, SOURCE.source.sha256);
export const SAMPLE = JSON.parse(fs.readFileSync(join(REPO, 'tests/fixtures/sample-days.json'), 'utf8'));

export const PEOPLE = ['w', 'e'];
export const T0 = Date.UTC(2026, 11, 21, 17, 0, 0);
export const SECOND = 1000, MINUTE = 60 * SECOND, HOUR = 60 * MINUTE;
export const clone = x => JSON.parse(JSON.stringify(x));
export const text = v => (v == null ? null : String(v));
export const unescape = s => s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&');
export const plain = html => unescape(html.replace(/<[^>]*>/g, ''));
export const isoDay = ms => new Date(ms).toISOString().slice(0, 10);

/** A small seeded generator, so the random cases are the same on every run. */
export function seeded(seed) {
  let a = seed >>> 0;
  const next = () => { a = (a + 0x6D2B79F5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  return { next, int: n => Math.floor(next() * n), pick: list => list[Math.floor(next() * list.length)], chance: p => next() < p };
}

/** A page with the given settings and log loaded. */
export function pageWith(who, { settings = {}, sessions = {}, view = [0, 0], now = T0 } = {}) {
  const page = boot(PAGE, who);
  const state = page.api.blank();
  Object.assign(state.settings, clone(settings));
  state.sessions = clone(sessions);
  state.view = { w: view[0], d: view[1] };
  page.api.S = state;
  page.clock.now = now;
  return page;
}
