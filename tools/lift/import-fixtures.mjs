#!/usr/bin/env node
// Copies the web app's sample log into the two forms LiftImport reads, for the Swift tests.
//
//   node tools/lift/import-fixtures.mjs [path to the workout-web-app checkout]
//
// The sample is made-up data that the web app's own tests use: one logged day, no names.
// web-rows.json is what the web API answers ({ docs: [{ id, j, u }] });
// web-backup.json is what the page's "Download backup" writes ({ app, v, saved, settings, sessions }).

import fs from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../..');
const REPO = process.argv[2] || process.env.LIFT_WEB_APP || join(ROOT, '../workout-web-app');
const OUT = join(ROOT, 'ios/Packages/PondKit/Tests/LiftCoreTests/Fixtures');

const sample = JSON.parse(fs.readFileSync(join(REPO, 'tests/fixtures/sample-days.json'), 'utf8'));
const ids = Object.keys(sample).sort((a, b) => (a === 'settings' ? -1 : b === 'settings' ? 1 : a.localeCompare(b)));

const rows = { docs: ids.map(id => ({ id, j: sample[id].j, u: sample[id].u })) };
const documents = Object.fromEntries(ids.map(id => [id, JSON.parse(sample[id].j)]));
const { settings, ...sessions } = documents;
// The page stamps a backup with the time it was saved; a fixed time keeps the file the same on every run.
const backup = { app: 'sfs', v: 1, saved: '2026-12-20T00:00:00.000Z', settings, sessions };

fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(join(OUT, 'web-rows.json'), JSON.stringify(rows) + '\n');
fs.writeFileSync(join(OUT, 'web-backup.json'), JSON.stringify(backup, null, 1) + '\n');
console.log(`${OUT}: web-rows.json and web-backup.json, ${ids.length} documents each`);
