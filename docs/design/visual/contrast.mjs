// Measures WCAG contrast for every text/background pair and every meaningful shape in the design,
// in both appearances. Tokens are read from pond.css so the numbers follow the stylesheet.
// Usage: node contrast.mjs          (exit code 1 if any pair fails)
// Thresholds: text 4.5, large text (20 pt semibold or larger, or 22 pt+) 3.0, shapes and glyphs 3.0.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const css = readFileSync(join(dirname(fileURLToPath(import.meta.url)), 'pond.css'), 'utf8');
const block = (re) => Object.fromEntries([...css.match(re)[1].matchAll(/--([\w-]+):\s*(#[0-9A-Fa-f]{6})\b/g)].map((m) => [m[1], m[2]]));
const light = block(/:root\s*\{([\s\S]*?)\n\}/);
const dark = { ...light, ...block(/html\[data-theme="dark"\]\s*\{([\s\S]*?)\n\}/) };

const lin = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
const lum = (hex) => { const n = parseInt(hex.slice(1), 16); return 0.2126 * lin(n >> 16) + 0.7152 * lin((n >> 8) & 255) + 0.0722 * lin(n & 255); };
const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };

const hex2 = (n) => Math.round(n).toString(16).padStart(2, '0').toUpperCase();
/** Colour a at opacity alpha over colour b. */
const blend = (a, b, alpha) => { const x = parseInt(a.slice(1), 16), y = parseInt(b.slice(1), 16); return '#' + [16, 8, 0].map((s) => hex2(((x >> s) & 255) * alpha + ((y >> s) & 255) * (1 - alpha))).join(''); };

const APPS = ['pond', 'ripple', 'deepend', 'paddle'];
const T = 4.5, L = 3.0, S = 3.0;

// [foreground, background, threshold, where]. A name is a token; a #hex is a literal used in pond.css.
function pairs(t, isDark) {
  const white = '#FFFFFF';
  const p = [
    ['label', 'bg', T, 'body text on the canvas'],
    ['label', 'bg2', T, 'body text on a card'],
    ['label', 'fill', T, 'secondary button, chip, InstaDuck tile'],
    ['label', 'card-grouped', T, 'row title in a settings sheet'],
    ['label2', 'bg', T, 'secondary text on the canvas'],
    ['label2', 'bg2', T, 'secondary text on a card'],
    ['label2', 'bg-grouped', T, 'section header and footer in a settings sheet'],
    ['label2', 'card-grouped', T, 'row subtitle in a settings sheet'],
    ['label2', 'fill', T, 'secondary text on Fill (neutral state half)'],
    ['label2', 'fill2', T, 'glyph and text on FillOnCard (hourglass disc, segmented control)'],
    ['label', 'fill2', T, 'segmented control label'],
    ['field-line', 'bg2', S, 'number field edge on a card'],
    ['field-line', 'bg', S, 'number field edge on the canvas'],
    ['like', 'bg', S, 'heart on the canvas'],
    ['like', 'bg2', S, 'heart on a card'],
    ['attention', 'bg', S, 'Pond button dot on the canvas'],
    ['attention', 'fill', S, 'count badge on the InstaDuck tile'],
    ['on-attention', 'attention', T, 'count inside a badge'],
    ['bg', 'label', T, 'InstaDuck disc glyph and primary button (monochrome)'],
  ];
  for (const a of APPS) {
    p.push(
      [white, `${a}-fill`, T, `${a}: label on a filled button, disc, Start capsule, today pill`],
      [`${a}-accent`, 'bg', T, `${a}: tinted text and glyphs on the canvas`],
      [`${a}-accent`, 'bg2', T, `${a}: tinted text and glyphs on a card`],
      [`${a}-accent`, `${a}-wash`, T, `${a}: tinted text and glyphs on its wash`],
      [`${a}-onwash`, `${a}-wash`, T, `${a}: name and eyebrow on its wash`],
      ['label', `${a}-wash`, T, `${a}: body text on its wash`],
      ['label2', `${a}-wash`, T, `${a}: secondary text on its wash`],
      [`${a}-fill`, 'bg', S, `${a}: filled shape against the canvas`],
      [`${a}-fill`, 'bg2', S, `${a}: filled shape against a card`],
      [`${a}-fill`, `${a}-wash`, S, `${a}: filled disc or Start capsule on its wash`],
      ['like', `${a}-wash`, S, `${a}: heart on its wash`],
      ['attention', `${a}-wash`, S, `${a}: badge on its tile`],
      ['field-line', `${a}-wash`, S, `${a}: number field edge on its wash (next set row)`],
    );
  }
  p.push(
    [white, 'paddle-fill', L, 'Paddle rest bar: time (28 pt bold)'],
    ['paddle-fill', white, T, 'Paddle rest bar: Skip label on its white capsule'],
    [white, blend(white, t['paddle-fill'], 0.20), S, 'Paddle rest bar: white progress against its track (white at 20% on the bar)'],
    ['destructive', 'card-grouped', T, 'Leave this space (destructive row in a settings sheet)'],
    ['label', 'kbd', T, 'keypad bar: Done and the clock on the keyboard colour'],
    ['label', blend(t.bg, isDark ? '#FFFFFF' : '#000000', 0.92), T, 'chip on a photo: label on Background at 92% over the worst photo'],
    ['deepend-accent', isDark ? '#1C1C1E' : '#F5F5F7', T, 'Deep End alert buttons (system alert)'],
  );
  return p;
}

// Ripple's camera cover is always dark (visual.md 11.5): dark tokens on black, whatever the phone's appearance.
function cameraPairs(t) {
  const white = '#FFFFFF', black = '#000000';
  return [
    [white, black, T, 'camera: timing line, title, close glyph on black'],
    ['label2', black, T, 'camera: hint line and body text on black'],
    ['label2', 'fill', T, 'camera: caption placeholder and counter on Fill'],
    ['label', 'fill', T, 'camera: caption text and Retake label on Fill'],
    [white, 'ripple-fill', T, 'camera: Post and Open Settings label on RippleFill'],
    ['ripple-fill', black, S, 'camera: Post button against black'],
    ['ripple-accent', 'fill', S, 'camera: caret in the caption field'],
    [white, blend(black, white, 0.55), L, 'camera: "Now you" (28 pt bold) on its 55% black capsule over the worst photo'],
    [white, black, S, 'camera: shutter ring against black'],
  ];
}

let fails = 0, n = 0;
for (const [name, t] of [['light', light], ['dark', dark]]) {
  console.log(`\n${name}`);
  for (const [f, b, min, where] of pairs(t, name === 'dark')) {
    const fh = f.startsWith('#') ? f : t[f], bh = b.startsWith('#') ? b : t[b];
    if (!fh || !bh) throw new Error(`unknown token ${f} or ${b}`);
    const r = ratio(fh, bh); const ok = r >= min; n++; if (!ok) fails++;
    console.log(`${ok ? 'ok  ' : 'FAIL'} ${r.toFixed(2).padStart(5)} >= ${min.toFixed(1)}  ${fh} on ${bh}  ${where}`);
  }
}
console.log('\ncamera cover (dark tokens, both appearances)');
for (const [f, b, min, where] of cameraPairs(dark)) {
  const fh = f.startsWith('#') ? f : dark[f], bh = b.startsWith('#') ? b : dark[b];
  const r = ratio(fh, bh); const ok = r >= min; n++; if (!ok) fails++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${r.toFixed(2).padStart(5)} >= ${min.toFixed(1)}  ${fh} on ${bh}  ${where}`);
}
console.log(`\n${n} pairs, ${fails} fail`);
process.exit(fails ? 1 : 0);
