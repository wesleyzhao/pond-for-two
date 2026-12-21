#!/usr/bin/env node
// Fails when a bundled program file carries anything personal: the paper-sheet numbers
// ("sheetLog") or the web app's scaled title and week-1 note, which name people (docs/PLAN.md, P1).
// They are found by their wording ("Your version of <name>'s summer program", "<name> · Summer program"),
// so this file needs no name itself. That is narrower than checking for the names: a name that
// turned up in some other wording would pass. scripts/check_public.py catches the shapes of
// private data across the tree, but a bare first name has no shape, so review a new bundle by eye.
//
//   node tools/lift/check-bundle.mjs [file ...]     default: the two bundled program files
import fs from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const RESOURCES = join(HERE, '../../ios/Packages/PondKit/Sources/LiftCore/Resources');

/** Text that must not appear anywhere in a bundled program, compared without regard to case. */
export const FORBIDDEN = ['sheetlog', 'your version of', 'summer program'];

/** The forbidden words found in `text`, each once, in the order of `FORBIDDEN`. */
export function forbiddenIn(text) {
  const lower = text.toLowerCase();
  return FORBIDDEN.filter(word => lower.includes(word));
}

/** The bundled program files, in a fixed order. */
export function bundledFiles() {
  return ['program-full.json', 'program-scaled.json'].map(name => join(RESOURCES, name));
}

function main() {
  const files = process.argv.length > 2 ? process.argv.slice(2) : bundledFiles();
  let bad = 0;
  for (const file of files) {
    const found = forbiddenIn(fs.readFileSync(file, 'utf8'));
    if (found.length) { bad++; console.error(`${file}: contains ${found.join(', ')}`); }
  }
  if (bad) process.exit(1);
  console.log(`${files.length} file(s) carry no sheet numbers and none of the personal title or note`);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === fs.realpathSync(process.argv[1])) main();
