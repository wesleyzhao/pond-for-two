// How far apart two colours are, for full colour vision and after a deutan (red-green)
// simulation. Prints, for each pair of arguments: the two colours with their hue in degrees,
// then the CIE76 colour difference in Lab ("normal") and the same after the simulation
// ("deutan"). Simulation: Machado, Oliveira and Fernandes 2009, deuteranomaly at severity 1.0.
// Usage: node deutan.mjs '#07766F' '#3B7420' ['#FF3045' '#C8430D' ...]
const M = [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]];
const lin = (c) => { c /= 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
const rgb = (h) => { const n = parseInt(h.slice(1), 16); return [n >> 16, (n >> 8) & 255, n & 255].map(lin); };
const sim = ([r, g, b]) => M.map((m) => Math.min(1, Math.max(0, m[0] * r + m[1] * g + m[2] * b)));
const lab = ([r, g, b]) => {
  const X = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047, Y = 0.2126 * r + 0.7152 * g + 0.0722 * b, Z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
  const f = (t) => (t > 0.008856 ? Math.cbrt(t) : 7.787 * t + 16 / 116);
  return [116 * f(Y) - 16, 500 * (f(X) - f(Y)), 200 * (f(Y) - f(Z))];
};
const dE = (a, b) => Math.hypot(...a.map((v, i) => v - b[i]));
export const difference = (h1, h2) => ({ normal: dE(lab(rgb(h1)), lab(rgb(h2))).toFixed(1), deutan: dE(lab(sim(rgb(h1))), lab(sim(rgb(h2)))).toFixed(1) });
export const hue = (h) => {
  const n = parseInt(h.slice(1), 16), r = (n >> 16) / 255, g = ((n >> 8) & 255) / 255, b = (n & 255) / 255;
  const mx = Math.max(r, g, b), d = mx - Math.min(r, g, b);
  if (!d) return 0;
  const H = mx === r ? ((g - b) / d) % 6 : mx === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return Math.round((H * 60 + 360) % 360);
};
const args = process.argv.slice(2);
for (let i = 0; i + 1 < args.length; i += 2) console.log(args[i], hue(args[i]), args[i + 1], hue(args[i + 1]), difference(args[i], args[i + 1]));
