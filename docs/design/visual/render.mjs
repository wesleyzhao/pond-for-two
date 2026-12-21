// Builds the HTML, then renders every screen to PNG at 393 x 852.
// Usage: node render.mjs [--scale 1|2] [--out png] [--dt] [name-prefix ...]
//   --scale  device scale factor (default 1; the PNGs in the repository are 1x)
//   --out    output folder, relative to this file (default png)
//   --dt     one Dynamic Type size up: every font size and line height times 19/17
import { mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';
import { names } from './build.mjs';

const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const here = dirname(fileURLToPath(import.meta.url));

const args = process.argv.slice(2);
const take = (flag, dflt) => { const i = args.indexOf(flag); if (i < 0) return dflt; const v = args[i + 1]; args.splice(i, 2); return v; };
const scale = Number(take('--scale', '1'));
const outDir = join(here, take('--out', 'png'));
const dt = args.includes('--dt'); if (dt) args.splice(args.indexOf('--dt'), 1);
mkdirSync(outDir, { recursive: true });

const browser = await chromium.launch();
const context = await browser.newContext({ viewport: { width: 393, height: 852 }, deviceScaleFactor: scale });
const page = await context.newPage();
for (const name of names) {
  if (args.length && !args.some((p) => name.startsWith(p))) continue;
  await page.goto(pathToFileURL(join(here, 'html', name + '.html')).href);
  await page.evaluate(() => document.fonts.ready);
  if (dt) await page.evaluate(() => {
    const k = 19 / 17;
    const els = [...document.querySelectorAll('.screen *')].filter((e) => !e.closest('.statusbar') && !e.closest('.kb') && !e.closest('svg') && !e.closest('.wordmark') && !e.closest('.zoom'));
    const m = els.map((e) => { const c = getComputedStyle(e); return [e, parseFloat(c.fontSize), c.lineHeight]; });
    for (const [e, fs, lh] of m) { e.style.fontSize = fs * k + 'px'; if (lh.endsWith('px')) e.style.lineHeight = parseFloat(lh) * k + 'px'; }
  });
  // text wider than its box shows up here first
  const clipped = await page.evaluate(() =>
    [...document.querySelectorAll('.screen *')]
      .filter((e) => e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).overflow === 'visible' && e.children.length === 0 && e.textContent.trim() && !e.closest('.kb') && !e.closest('.zoom'))
      .map((e) => e.textContent.trim().slice(0, 40)));
  if (clipped.length) console.log('  overflow in', name, clipped);
  await page.screenshot({ path: join(outDir, name + '.png') });
  console.log('rendered', name);
}
await browser.close();
