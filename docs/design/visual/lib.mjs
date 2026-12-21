// Shared pieces for the Pond mockups: glyphs (each keyed by the SF Symbol it stands for), stand-in photos,
// device chrome and the components named in docs/design/visual.md.

// ---------- glyphs: inline SVG stand-ins, each keyed by the SF Symbol it matches ----------
const pol = (r, deg) => [12 + r * Math.cos((deg * Math.PI) / 180), 12 + r * Math.sin((deg * Math.PI) / 180)];
const fx = (n) => n.toFixed(2);

function gearPath() {
  const pts = [];
  for (let i = 0; i < 8; i++) {
    const a = i * 45;
    pts.push(pol(7.3, a - 15), pol(9.7, a - 8.5), pol(9.7, a + 8.5), pol(7.3, a + 15));
  }
  return 'M' + pts.map((p) => `${fx(p[0])} ${fx(p[1])}`).join('L') + 'Z';
}
function aperturePath() {
  // six blades: each line runs along one edge of the inner hexagon and on to the rim
  const R = 9.6, r = 4.3;
  let d = '';
  for (let k = 0; k < 6; k++) {
    const v0 = pol(r, k * 60 + 60), v1 = pol(r, k * 60);
    const dx = v1[0] - v0[0], dy = v1[1] - v0[1];
    const len = Math.hypot(dx, dy), ux = dx / len, uy = dy / len;
    // from v0, travel along u until |p - c| = R
    const ox = v0[0] - 12, oy = v0[1] - 12;
    const b = ox * ux + oy * uy, c = ox * ox + oy * oy - R * R;
    const t = -b + Math.sqrt(b * b - c);
    d += `M${fx(v0[0])} ${fx(v0[1])}L${fx(v0[0] + ux * t)} ${fx(v0[1] + uy * t)}`;
  }
  return d;
}

const GLYPH = {
  // Pond's own mark (asset "pond.mark"): a ring cut by the icon's waterline, with the icon's three ripples below it.
  'pond.mark': '<circle cx="12" cy="12" r="9.6"/><path d="M2.6 12.6h18.8"/><path d="M7 16h3.6M13.4 16h3.6M10.2 19h3.6" stroke-width="1.6"/>',
  'pond.mark.fill': '<path class="f" d="M1.9 12.6a10.1 10.1 0 0 0 20.2 0z"/><path d="M2.4 11.800a9.600 9.600 0 0 1 19.200 0" /><path class="k" d="M7 16h3.6M13.4 16h3.6M10.2 19h3.6" stroke-width="1.6"/>',
  'minus': '<path d="M6 12h12"/>',
  'doc.on.clipboard': '<rect x="5" y="4.500" width="14" height="16.500" rx="2.200"/><rect x="8.500" y="2.800" width="7" height="3.600" rx="1.200"/><path d="M8.500 11h7M8.500 14.500h7M8.500 18h4"/>',
  'key': '<circle cx="8" cy="12" r="4.200"/><path d="M12.200 12h9M18 12v3M21.200 12v2.200"/>',
  'checkmark.seal': '<circle cx="12" cy="12" r="9.600"/><path d="M7.600 12.400 10.700 15.500 16.400 9"/>',
  'heart': '<path d="M12 20.3C5.6 15.9 3.1 12.5 3.1 9.2c0-2.6 2-4.6 4.4-4.6 1.8 0 3.4 1 4.5 2.7 1.1-1.7 2.7-2.7 4.5-2.7 2.4 0 4.4 2 4.4 4.6 0 3.3-2.5 6.7-8.9 11.1z"/>',
  'heart.fill': '<path class="f" d="M12 21C5.2 16.3 2.4 12.7 2.4 9.1c0-3 2.3-5.2 5.1-5.2 1.8 0 3.4.9 4.5 2.4 1.1-1.5 2.7-2.4 4.5-2.4 2.8 0 5.1 2.2 5.1 5.2 0 3.6-2.8 7.2-9.6 11.9z"/>',
  'bubble': '<path d="M12 3.6c-5 0-9 3.5-9 7.9 0 2.4 1.2 4.6 3.2 6l-.7 3.4 3.9-1.8c.8.2 1.7.3 2.6.3 5 0 9-3.5 9-7.9s-4-7.9-9-7.9z"/>',
  'bookmark': '<path d="M6.6 3.7h10.8v16.9L12 16.2l-5.4 4.4z"/>',
  'ellipsis': '<circle class="f" cx="5" cy="12" r="1.7"/><circle class="f" cx="12" cy="12" r="1.7"/><circle class="f" cx="19" cy="12" r="1.7"/>',
  'ellipsis.circle': '<circle cx="12" cy="12" r="9.6"/><circle class="f" cx="7.7" cy="12" r="1.25"/><circle class="f" cx="12" cy="12" r="1.25"/><circle class="f" cx="16.3" cy="12" r="1.25"/>',
  'chevron.down': '<path d="M5.5 9l6.5 6.5L18.5 9"/>',
  'chevron.left': '<path d="M14.5 4.5 7 12l7.5 7.5"/>',
  'chevron.right': '<path d="M9.5 4.5 17 12l-7.5 7.5"/>',
  'chevron.up.chevron.down': '<path d="M8 9.5 12 5.5l4 4M8 14.5l4 4 4-4"/>',
  'sparkles': '<path d="M9.5 5.5c.5 3.4 1.6 4.5 5 5-3.4.5-4.5 1.6-5 5-.5-3.4-1.6-4.5-5-5 3.4-.5 4.5-1.6 5-5z"/><path d="M17.5 3.2c.2 1.6.7 2.1 2.3 2.3-1.6.2-2.1.7-2.3 2.3-.2-1.6-.7-2.1-2.3-2.3 1.6-.2 2.1-.7 2.3-2.3zM17 15.5c.2 1.8.8 2.4 2.6 2.6-1.8.2-2.4.8-2.6 2.6-.2-1.8-.8-2.4-2.6-2.6 1.8-.2 2.4-.8 2.6-2.6z"/>',
  'chevron.up.chevron.down': '<path d="M7.500 9.300 12 4.800l4.500 4.500M7.500 14.700 12 19.200l4.500-4.500"/>',
  'house': '<path d="M3.2 11.2 12 3.4l8.8 7.800M5.400 9.600v9.800c0 .6.4 1 1 1h3.700v-5.800h3.800v5.800h3.700c.6 0 1-.4 1-1V9.600"/>',
  'house.fill': '<path class="f" d="M12 2.6 2.2 11.2h2.2v8.4c0 .6.5 1 1 1h4.3v-6h4.6v6h4.3c.6 0 1-.4 1-1v-8.4h2.2z"/>',
  'magnifyingglass': '<circle cx="10.5" cy="10.5" r="6.6"/><path d="M15.4 15.4 20.6 20.6"/>',
  'map': '<path d="M3.5 6.3 9 4.2l6 2.1 5.5-2.1v13.5L15 19.8l-6-2.1-5.5 2.1zM9 4.2v13.5M15 6.3v13.5"/>',
  'circle.circle': '<circle cx="12" cy="12" r="9.7"/><circle cx="12" cy="12" r="4.3"/>',
  'circle.circle.fill': '<circle class="f" cx="12" cy="12" r="10.6"/><circle class="k" cx="12" cy="12" r="5.2"/>',
  'gearshape': `<path d="${gearPath()}"/><circle cx="12" cy="12" r="3.1"/>`,
  'camera.aperture': `<circle cx="12" cy="12" r="9.6"/><path d="${aperturePath()}"/>`,
  'camera.fill': '<path class="f" d="M8.3 5.4 9.4 3.8c.3-.4.7-.6 1.2-.6h2.8c.5 0 .9.2 1.2.6l1.1 1.6h3c1.4 0 2.5 1.1 2.5 2.5v9.4c0 1.4-1.1 2.5-2.5 2.5H5.3c-1.4 0-2.5-1.1-2.5-2.5V7.9c0-1.4 1.1-2.5 2.5-2.5z"/><circle cx="12" cy="12.6" r="3.6" style="stroke:var(--gk, #fff)"/>',
  'camera': '<path d="M8.3 5.9 9.4 4.3c.3-.4.7-.6 1.2-.6h2.8c.5 0 .9.2 1.2.6l1.1 1.6h3c1.4 0 2.5 1.1 2.5 2.5v8.4c0 1.4-1.1 2.5-2.5 2.5H5.3c-1.4 0-2.5-1.1-2.5-2.5V8.4c0-1.4 1.1-2.5 2.5-2.5z"/><circle cx="12" cy="12.6" r="3.6"/>',
  'calendar': '<rect x="3.5" y="4.8" width="17" height="15.7" rx="3"/><path d="M3.5 9.6h17M8 3v3.2M16 3v3.2"/><circle class="f" cx="8" cy="13.3" r="1"/><circle class="f" cx="12" cy="13.3" r="1"/><circle class="f" cx="16" cy="13.3" r="1"/><circle class="f" cx="8" cy="16.9" r="1"/><circle class="f" cx="12" cy="16.9" r="1"/>',
  'lock.fill': '<path d="M8.1 10.6V8a3.9 3.9 0 0 1 7.8 0v2.6" stroke-width="2"/><rect class="f" x="5.2" y="10.2" width="13.6" height="10.4" rx="2.4"/>',
  'flame.fill': '<path class="f" fill-rule="evenodd" d="M13.3 1.6c.5 3.3-1.5 5-3.2 7-.7-1-.9-2.100-.7-3.300C7 7.600 5.500 10.700 5.500 14.300c0 4.200 2.900 7.700 6.500 7.700s6.500-3.300 6.500-7.300c0-5.200-3.400-8.800-5.200-13.100zM12 19.800c-1.600 0-2.800-1.300-2.800-3 0-2 1.600-3.200 2.700-5.200 1.400 1.800 2.900 3.200 2.900 5.200 0 1.700-1.200 3-2.800 3z"/>',
  'bubble.left.and.bubble.right': '<path d="M9.2 4c-3.6 0-6.4 2.3-6.4 5.3 0 1.6.9 3 2.2 4l-.4 2.6 2.8-1.5c.6.1 1.2.2 1.8.2 3.6 0 6.4-2.4 6.4-5.3S12.800 4 9.2 4z"/><path d="M17.6 9.9c2.100.7 3.600 2.300 3.600 4.200 0 1.400-.7 2.600-1.900 3.400l.4 2.400-2.600-1.400c-.5.1-1 .2-1.600.2-1.900 0-3.600-.8-4.600-2"/>',
  'dumbbell': '<path d="M8.6 12h6.8"/><rect x="5.7" y="6.3" width="2.9" height="11.4" rx="1.3"/><rect x="15.4" y="6.3" width="2.9" height="11.4" rx="1.3"/><path d="M3 9.6v4.8M21 9.6v4.8"/>',
  'photo.on.rectangle': '<rect x="2.8" y="4" width="14.6" height="11.6" rx="2.2"/><path d="M6.8 15.600v2.200c0 1.200 1 2.200 2.200 2.200h10c1.200 0 2.200-1 2.200-2.200v-7c0-1.200-1-2.200-2.200-2.200h-1.600"/><circle class="f" cx="7" cy="7.9" r="1.3"/><path d="m3.400 13.300 3.300-3 2.500 2.100 3.300-3.400 4.600 4.700"/>',
  'checkmark': '<path d="M5 12.800 9.600 17.400 19 7"/>',
  'checkmark.circle.fill': '<circle class="f" cx="12" cy="12" r="10.4"/><path class="k" d="M7.400 12.400 10.600 15.600 16.600 8.900" stroke-width="2"/>',
  'checkmark.circle': '<circle cx="12" cy="12" r="9.6"/><path d="M7.600 12.400 10.700 15.500 16.400 9"/>',
  'circle': '<circle cx="12" cy="12" r="9.6"/>',
  'clock.arrow.circlepath': '<path d="M4.600 7.800A8.600 8.600 0 1 1 3.400 12.500"/><path d="M4.200 3.600v4.600h4.600"/><path d="M12 7.600V12l3 2"/>',
  'clock': '<circle cx="12" cy="12" r="9.400"/><path d="M12 6.800V12l3.400 2.200"/>',
  'line.3.horizontal': '<path d="M4 7.500h16M4 12h16M4 16.500h16"/>',
  'square.and.arrow.up': '<path d="M8.500 9.500H7.200c-1.200 0-2.200 1-2.200 2.200v6.600c0 1.200 1 2.200 2.200 2.200h9.600c1.200 0 2.200-1 2.200-2.200v-6.600c0-1.200-1-2.200-2.200-2.200h-1.300M12 14.500v-11M8.500 6.500 12 3l3.500 3.500"/>',
  'doc.on.doc': '<rect x="8.500" y="3" width="11" height="14" rx="2.200"/><path d="M8.500 7H6.700c-1.200 0-2.200 1-2.200 2.200v9.600c0 1.200 1 2.200 2.200 2.200h7.100c1.200 0 2.200-1 2.200-2.200V17"/>',
  'timer': '<circle cx="12" cy="13.300" r="7.700"/><path d="M12 13.300V8.900M9.800 2.800h4.400M12 2.800v2.700"/>',
  'plus': '<path d="M12 5v14M5 12h14"/>',
  'xmark': '<path d="M6 6l12 12M18 6 6 18"/>',
  'eye': '<path d="M2.500 12S6 5.800 12 5.800 21.500 12 21.500 12 18 18.200 12 18.200 2.500 12 2.500 12z"/><circle cx="12" cy="12" r="3"/>',
  'arrow.up.circle.fill': '<circle class="f" cx="12" cy="12" r="10.400"/><path class="k" d="M12 16.800V7.600M8 11.400l4-4 4 4" stroke-width="2"/>',
  'hourglass': '<path d="M6.500 3.500h11M6.500 20.500h11M7.800 3.500v2.600c0 2.300 4.200 3.900 4.200 5.900s-4.200 3.600-4.200 5.900v2.600M16.200 3.500v2.600c0 2.300-4.200 3.900-4.200 5.900s4.200 3.600 4.200 5.900v2.600"/>',
  'iphone': '<rect x="6.500" y="2.500" width="11" height="19" rx="2.800"/><path d="M10.500 5.200h3"/>',
  'bell': '<path d="M5.800 16.600c1-1.200 1.500-2.700 1.500-5.300 0-3 2-5.300 4.700-5.300s4.700 2.300 4.700 5.300c0 2.600.5 4.100 1.500 5.300zM10 19.300c.4.800 1.100 1.300 2 1.300s1.600-.5 2-1.300M12 3.800V6"/>',
  'face.smiling': '<circle cx="12" cy="12" r="9.600"/><circle class="f" cx="8.800" cy="10" r="1.100"/><circle class="f" cx="15.200" cy="10" r="1.100"/><path d="M8 14.300c1 1.400 2.400 2.100 4 2.100s3-.7 4-2.100"/>',
  'mic': '<rect x="9" y="2.800" width="6" height="11" rx="3"/><path d="M5.800 11.500a6.200 6.200 0 0 0 12.400 0M12 17.800v3"/>',
  'shift': '<path d="M12 4 4.500 12.200h3.700v6.300h7.600v-6.300h3.700z"/>',
  'delete.left': '<path d="M8.600 5.500h9.600c1.300 0 2.300 1 2.300 2.300v8.400c0 1.300-1 2.300-2.300 2.300H8.600c-.7 0-1.300-.3-1.700-.8L2.500 12l4.400-5.700c.4-.5 1-.8 1.700-.8zM11 9.500l5 5M16 9.500l-5 5"/>',
  'person.badge.plus': '<circle cx="10" cy="8" r="3.600"/><path d="M3 20c.4-3.800 3.200-6.200 7-6.200 1.300 0 2.500.3 3.500.8"/><path d="M18.200 13.600v6.400M15 16.800h6.400"/>',
  'link': '<path d="M10.200 13.800a3.600 3.600 0 0 0 5.100 0l3-3a3.600 3.600 0 0 0-5.100-5.100l-1.100 1.100"/><path d="M13.800 10.200a3.600 3.600 0 0 0-5.100 0l-3 3a3.600 3.600 0 0 0 5.100 5.100l1.100-1.100"/>',
  'circle.lefthalf.filled': '<circle cx="12" cy="12" r="9.600"/><path class="f" d="M12 2.400a9.600 9.600 0 0 0 0 19.200z"/>',
  'exclamationmark.circle': '<circle cx="12" cy="12" r="9.600"/><path d="M12 7v6.200"/><circle class="f" cx="12" cy="16.600" r="1.100"/>',
  'squareshape.split.3x3': '<rect x="3.500" y="3.500" width="17" height="17" rx="1.500"/><path d="M9.200 3.500v17M14.800 3.500v17M3.500 9.200h17M3.500 14.800h17"/>',
  'pencil': '<path d="M4 20l1-4.200L16.600 4.200a1.800 1.800 0 0 1 2.600 0l.6.600a1.800 1.800 0 0 1 0 2.600L8.200 19z"/><path d="M14.800 6l3.200 3.200"/>',
  'arrow.down.circle': '<circle cx="12" cy="12" r="9.600"/><path d="M12 7.200v9.200M8 12.600l4 4 4-4"/>',
  'person.2': '<circle cx="9" cy="8.500" r="3.300"/><path d="M2.800 19.500c.3-3.400 2.800-5.600 6.200-5.600s5.900 2.200 6.200 5.600z"/><path d="M15.300 5.600a3.300 3.300 0 0 1 0 5.800M17.800 14.300c2 .8 3.200 2.600 3.400 5.200h-2.500"/>',
};

export function icon(name, size = 24, extra = '') {
  const body = GLYPH[name];
  if (!body) throw new Error('no glyph ' + name);
  return `<svg class="g" data-sf="${name}" width="${size}" height="${size}" viewBox="0 0 24 24" ${extra}>${body}</svg>`;
}

// ---------- stand-in photos: drawn scenes, all invented ----------
const SCENES = {
  selfieJuno: `
    <rect width="300" height="400" fill="#CFE0D2"/><rect x="0" y="0" width="300" height="130" fill="#BDD3C3"/>
    <path d="M70 250c-14-80 6-170 80-170s94 90 80 170c-4 26-30 40-80 40s-76-14-80-40z" fill="#2A2320"/>
    <path d="M30 400c0-72 52-104 120-104s120 32 120 104z" fill="#B8456A"/>
    <rect x="128" y="236" width="44" height="74" rx="18" fill="#D9A27E"/>
    <ellipse cx="150" cy="186" rx="60" ry="70" fill="#E8B48F"/>
    <path d="M90 176c4-50 30-72 60-72s56 22 60 72c-30-6-46-24-60-44-14 20-30 38-60 44z" fill="#2A2320"/>
    <path d="M120 196c6-5 14-5 20 0M160 196c6-5 14-5 20 0" stroke="#2A2320" stroke-width="3.500" fill="none" stroke-linecap="round"/>
    <path d="M132 224c10 9 26 9 36 0" stroke="#9C4A3A" stroke-width="3.500" fill="none" stroke-linecap="round"/>`,
  selfieMiles: `
    <rect width="300" height="400" fill="#E9D9B9"/><rect x="190" y="0" width="110" height="400" fill="#DCC9A2"/>
    <path d="M26 400c0-74 54-106 124-106s124 32 124 106z" fill="#2F4C73"/>
    <rect x="128" y="238" width="44" height="74" rx="18" fill="#A9724F"/>
    <ellipse cx="150" cy="188" rx="60" ry="70" fill="#BC835D"/>
    <path d="M88 178c-4-54 26-82 62-82s66 28 62 82c-8-28-24-42-62-42s-54 14-62 42z" fill="#1F1A17"/>
    <circle cx="126" cy="194" r="17" fill="none" stroke="#1F1A17" stroke-width="4"/><circle cx="174" cy="194" r="17" fill="none" stroke="#1F1A17" stroke-width="4"/><path d="M143 194h14" stroke="#1F1A17" stroke-width="4"/>
    <path d="M132 230c10 8 26 8 36 0" stroke="#6E3528" stroke-width="3.500" fill="none" stroke-linecap="round"/>`,
  desk: `
    <defs><linearGradient id="dk1" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#DDB78A"/><stop offset="1" stop-color="#AE7D4E"/></linearGradient></defs>
    <rect width="300" height="400" fill="url(#dk1)"/>
    <g stroke="#8F6238" stroke-opacity=".22" stroke-width="1.4" fill="none"><path d="M-10 62Q150 40 310 72"/><path d="M-10 152Q140 172 310 140"/><path d="M-10 250Q160 230 310 262"/><path d="M-10 342Q150 362 310 330"/><path d="M-10 200Q120 190 310 212"/></g>
    <g transform="rotate(-9 230 70)"><rect x="146" y="-32" width="220" height="150" rx="12" fill="#3A2A1A" opacity=".28"/><rect x="140" y="-40" width="220" height="150" rx="12" fill="#C9CCD1"/><rect x="153" y="-30" width="194" height="92" rx="4" fill="#25272C"/>
      <g fill="#3A3D44"><rect x="158" y="-24" width="184" height="12" rx="2"/><rect x="158" y="-8" width="184" height="12" rx="2"/><rect x="158" y="8" width="184" height="12" rx="2"/><rect x="158" y="24" width="184" height="12" rx="2"/><rect x="158" y="40" width="184" height="16" rx="2"/></g>
      <rect x="214" y="70" width="72" height="32" rx="5" fill="#B5B8BE"/></g>
    <ellipse cx="114" cy="250" rx="68" ry="66" fill="#5C3D1F" opacity=".30"/>
    <circle cx="104" cy="236" r="63" fill="#F4F0E7"/><circle cx="104" cy="236" r="52" fill="#E4DDCF"/>
    <rect x="138" y="220" width="52" height="26" rx="13" fill="#FBF9F4" transform="rotate(-24 150 234)"/>
    <circle cx="104" cy="236" r="45" fill="#FBF9F4"/><circle cx="104" cy="236" r="38" fill="#8B5A33"/>
    <path d="M104 254c-13-9-18-16-18-23 0-5 4-9 9-9 4 0 7 2 9 5 2-3 5-5 9-5 5 0 9 4 9 9 0 7-5 14-18 23z" fill="#EACBA2" opacity=".92"/>
    <g transform="rotate(7 220 330)"><rect x="172" y="270" width="130" height="170" rx="4" fill="#3A2A1C" opacity=".25"/><rect x="166" y="262" width="130" height="170" rx="4" fill="#F7F0DC"/><g stroke="#C5BA9C" stroke-width="1.6"><path d="M180 290h100M180 308h100M180 326h80M180 344h96M180 362h60"/></g>
      <rect x="250" y="248" width="9" height="120" rx="4.500" fill="#2E5E8C" transform="rotate(20 254 308)"/></g>
    <polygon points="0,0 130,0 0,190" fill="#FFF6D8" opacity=".24"/>`,
  market: `
    <defs><linearGradient id="mk1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#BFD9EE"/><stop offset="1" stop-color="#E9F1F5"/></linearGradient></defs>
    <rect width="300" height="400" fill="url(#mk1)"/>
    <rect x="0" y="40" width="300" height="150" fill="#C9B79C"/><g fill="#A8967B"><rect x="20" y="60" width="50" height="70"/><rect x="100" y="60" width="50" height="70"/><rect x="180" y="60" width="50" height="70"/><rect x="255" y="60" width="50" height="70"/></g>
    <g><rect x="-10" y="120" width="320" height="64" fill="#F4EFE4"/><g fill="#C8402F"><rect x="-10" y="120" width="32" height="64"/><rect x="54" y="120" width="32" height="64"/><rect x="118" y="120" width="32" height="64"/><rect x="182" y="120" width="32" height="64"/><rect x="246" y="120" width="32" height="64"/></g>
      <path d="M-10 184q16 16 32 0t32 0 32 0 32 0 32 0 32 0 32 0 32 0 32 0 32 0v-6H-10z" fill="#F4EFE4"/></g>
    <rect x="0" y="190" width="300" height="70" fill="#3B3226"/>
    <g><rect x="10" y="236" width="132" height="92" rx="4" fill="#B98A55"/><rect x="10" y="236" width="132" height="14" fill="#A0733F"/>
      <g fill="#F28C28"><circle cx="34" cy="252" r="19"/><circle cx="72" cy="248" r="19"/><circle cx="110" cy="252" r="19"/><circle cx="52" cy="276" r="19"/><circle cx="92" cy="278" r="19"/><circle cx="126" cy="280" r="17"/><circle cx="26" cy="288" r="17"/></g>
      <g fill="#FFB25C" opacity=".8"><circle cx="28" cy="246" r="6"/><circle cx="66" cy="242" r="6"/><circle cx="104" cy="246" r="6"/><circle cx="46" cy="270" r="6"/><circle cx="86" cy="272" r="6"/></g></g>
    <g><rect x="158" y="236" width="132" height="92" rx="4" fill="#B98A55"/><rect x="158" y="236" width="132" height="14" fill="#A0733F"/>
      <g fill="#B8232F"><circle cx="182" cy="254" r="18"/><circle cx="220" cy="250" r="18"/><circle cx="258" cy="254" r="18"/><circle cx="200" cy="278" r="18"/><circle cx="240" cy="280" r="18"/><circle cx="274" cy="284" r="15"/></g>
      <g fill="#E8626B" opacity=".7"><circle cx="176" cy="248" r="5"/><circle cx="214" cy="244" r="5"/><circle cx="252" cy="248" r="5"/></g></g>
    <g><rect x="40" y="318" width="220" height="90" rx="4" fill="#C79A63"/><rect x="40" y="318" width="220" height="14" fill="#AA7D45"/>
      <g fill="#8DBE3F"><circle cx="66" cy="340" r="16"/><circle cx="100" cy="336" r="16"/><circle cx="134" cy="340" r="16"/><circle cx="168" cy="336" r="16"/><circle cx="202" cy="340" r="16"/><circle cx="236" cy="338" r="16"/><circle cx="84" cy="364" r="16"/><circle cx="120" cy="366" r="16"/><circle cx="156" cy="364" r="16"/><circle cx="192" cy="366" r="16"/><circle cx="226" cy="366" r="16"/></g></g>
    <rect x="196" y="206" width="76" height="30" rx="3" fill="#F7F1E1"/><g stroke="#5A4A36" stroke-width="3" stroke-linecap="round"><path d="M206 216h40M206 226h56"/></g>
    <polygon points="300,0 300,210 150,0" fill="#FFF8E0" opacity=".18"/>`,
  plants: `
    <rect width="300" height="400" fill="#EDE4D3"/>
    <rect x="30" y="20" width="240" height="210" fill="#F9F6EE"/><rect x="40" y="30" width="105" height="190" fill="#BFE0F2"/><rect x="155" y="30" width="105" height="190" fill="#CDE7F5"/>
    <path d="M40 150q40-40 105-20v90H40z" fill="#9CC8A0" opacity=".8"/><path d="M155 160q50-30 105-6v66H155z" fill="#8DBE93" opacity=".8"/>
    <rect x="0" y="228" width="300" height="20" fill="#D8C7A8"/><rect x="0" y="248" width="300" height="152" fill="#E3D6BF"/>
    <g><path d="M48 250h60l-8 66H56z" fill="#C9683E"/><rect x="44" y="244" width="68" height="14" rx="3" fill="#D97A4E"/>
      <g fill="#3F8F4F"><ellipse cx="60" cy="200" rx="14" ry="46" transform="rotate(-18 60 200)"/><ellipse cx="96" cy="196" rx="14" ry="50" transform="rotate(14 96 196)"/><ellipse cx="78" cy="186" rx="13" ry="56"/></g></g>
    <g><path d="M184 262h74l-9 76h-56z" fill="#F4F0E6"/><rect x="179" y="254" width="84" height="16" rx="3" fill="#FFFFFF"/>
      <g fill="#2F7A45"><circle cx="196" cy="214" r="30"/><circle cx="238" cy="206" r="34"/><circle cx="216" cy="176" r="30"/></g><g fill="#4FA060"><circle cx="206" cy="204" r="14"/><circle cx="240" cy="190" r="14"/></g></g>
    <g><path d="M128 258h40l-5 44h-30z" fill="#5E7FA6"/><g stroke="#4C9A5A" stroke-width="6" stroke-linecap="round" fill="none"><path d="M148 258q-4-40-22-56"/><path d="M148 258q2-44 20-62"/><path d="M148 258q0-30-2-70"/></g></g>
    <polygon points="0,400 0,250 150,250 260,400" fill="#FFF7DC" opacity=".35"/>`,
  street: `
    <defs><linearGradient id="st1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1E2A56"/><stop offset=".45" stop-color="#6D4C7D"/><stop offset=".66" stop-color="#F29E6B"/></linearGradient>
      <radialGradient id="st2" cx=".5" cy=".5" r=".5"><stop offset="0" stop-color="#FFE7A8" stop-opacity=".95"/><stop offset="1" stop-color="#FFE7A8" stop-opacity="0"/></radialGradient></defs>
    <rect width="300" height="400" fill="url(#st1)"/><circle cx="150" cy="252" r="90" fill="url(#st2)"/>
    <rect x="88" y="150" width="52" height="110" fill="#2A2B4A"/><rect x="150" y="172" width="62" height="90" fill="#252745"/>
    <rect x="0" y="86" width="92" height="180" fill="#171A30"/><rect x="204" y="58" width="100" height="210" fill="#13162A"/>
    <g fill="#FFD98A"><rect x="14" y="106" width="10" height="14"/><rect x="38" y="106" width="10" height="14"/><rect x="62" y="134" width="10" height="14"/><rect x="14" y="162" width="10" height="14"/><rect x="38" y="190" width="10" height="14"/><rect x="62" y="218" width="10" height="14"/><rect x="222" y="82" width="10" height="14"/><rect x="250" y="110" width="10" height="14"/><rect x="274" y="82" width="10" height="14"/><rect x="222" y="166" width="10" height="14"/><rect x="250" y="194" width="10" height="14"/><rect x="274" y="138" width="10" height="14"/><rect x="100" y="170" width="8" height="10"/><rect x="118" y="200" width="8" height="10"/><rect x="164" y="190" width="8" height="10"/><rect x="186" y="214" width="8" height="10"/></g>
    <polygon points="0,400 300,400 196,256 104,256" fill="#1A1B27"/><polygon points="0,400 104,256 0,256" fill="#23243A"/><polygon points="300,400 196,256 300,256" fill="#23243A"/>
    <g fill="#F6C98A" opacity=".5"><polygon points="146,270 154,270 158,300 142,300"/><polygon points="140,318 160,318 166,360 134,360"/></g>
    <polygon points="118,256 182,256 230,400 70,400" fill="#F29E6B" opacity=".12"/>
    <path d="M62 380V186q0-16 20-16" stroke="#0D0F1C" stroke-width="5" fill="none" stroke-linecap="round"/><circle cx="84" cy="172" r="30" fill="url(#st2)"/><circle cx="84" cy="172" r="6" fill="#FFF3CF"/>`,
  ramen: `
    <defs><radialGradient id="rm1" cx=".5" cy=".5" r=".6"><stop offset="0" stop-color="#3B332D"/><stop offset="1" stop-color="#1E1A17"/></radialGradient></defs>
    <rect width="300" height="400" fill="url(#rm1)"/>
    <ellipse cx="156" cy="222" rx="122" ry="120" fill="#000" opacity=".35"/>
    <circle cx="150" cy="210" r="118" fill="#EFE9DF"/><circle cx="150" cy="210" r="104" fill="#D9D0C2"/><circle cx="150" cy="210" r="98" fill="#C9853C"/>
    <g stroke="#F4DA94" stroke-width="5" fill="none" stroke-linecap="round"><path d="M92 196q20-22 40 0t40 0 36 0"/><path d="M88 216q22-20 44 0t44 0 34 0"/><path d="M96 236q20-18 40 0t40 0 30 0"/><path d="M106 254q18-14 36 0t36 0"/></g>
    <ellipse cx="118" cy="168" rx="26" ry="20" fill="#FBF6EA"/><ellipse cx="118" cy="168" rx="12" ry="10" fill="#F2A63A"/>
    <ellipse cx="174" cy="158" rx="26" ry="20" fill="#FBF6EA" transform="rotate(20 174 158)"/><ellipse cx="174" cy="158" rx="12" ry="10" fill="#F2A63A"/>
    <rect x="196" y="194" width="42" height="58" rx="4" fill="#1F3B2A" transform="rotate(14 216 222)"/>
    <g fill="#6DB35A"><circle cx="128" cy="262" r="6"/><circle cx="146" cy="272" r="6"/><circle cx="164" cy="264" r="6"/><circle cx="110" cy="246" r="5"/><circle cx="180" cy="278" r="5"/></g>
    <g stroke="#8A5A36" stroke-width="7" stroke-linecap="round"><path d="M238 40 286 180"/><path d="M256 34 300 170"/></g>`,
  park: `
    <defs><linearGradient id="pk1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8CC6F2"/><stop offset="1" stop-color="#E2F2FB"/></linearGradient><linearGradient id="pk2" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8CC465"/><stop offset="1" stop-color="#5E9E45"/></linearGradient></defs>
    <rect width="300" height="400" fill="url(#pk1)"/><circle cx="236" cy="70" r="30" fill="#FFF4C4"/>
    <g fill="#3F7F4A"><ellipse cx="40" cy="204" rx="70" ry="50"/><ellipse cx="150" cy="196" rx="70" ry="44"/><ellipse cx="262" cy="206" rx="70" ry="52"/></g>
    <rect x="0" y="216" width="300" height="184" fill="url(#pk2)"/>
    <path d="M120 400q30-110 46-184h20q10 90 60 184z" fill="#E6D3A8"/>
    <rect x="64" y="150" width="14" height="110" fill="#6B4A2E"/><circle cx="70" cy="126" r="52" fill="#2F6E3C"/><circle cx="46" cy="150" r="30" fill="#3B8048"/><circle cx="98" cy="146" r="32" fill="#3B8048"/>
    <g><rect x="204" y="268" width="80" height="8" rx="3" fill="#7A5334"/><rect x="204" y="252" width="80" height="8" rx="3" fill="#7A5334"/><rect x="210" y="276" width="6" height="24" fill="#4A3220"/><rect x="272" y="276" width="6" height="24" fill="#4A3220"/></g>`,
  sea: `
    <defs><linearGradient id="se1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F7B58F"/><stop offset="1" stop-color="#FBE6C6"/></linearGradient><linearGradient id="se2" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3C8DB5"/><stop offset="1" stop-color="#1C5A80"/></linearGradient></defs>
    <rect width="300" height="400" fill="url(#se1)"/><circle cx="96" cy="150" r="34" fill="#FFF1C9"/>
    <rect x="0" y="190" width="300" height="140" fill="url(#se2)"/>
    <g stroke="#fff" stroke-opacity=".45" stroke-width="3" stroke-linecap="round"><path d="M60 206h70M180 220h60M40 246h46M150 262h90M90 286h60"/></g>
    <path d="M0 322q70-22 150 0t150-4v82H0z" fill="#EBD4A6"/><path d="M0 318q70-22 150 0t150-4" stroke="#fff" stroke-width="5" fill="none" opacity=".8"/>
    <path d="M214 190l18-44v44z" fill="#fff"/><path d="M204 192h40l-8 8h-24z" fill="#5A3C28"/>`,
  gym: `
    <rect width="300" height="400" fill="#34373C"/>
    <g fill="#4A4E55"><circle cx="30" cy="40" r="2"/><circle cx="90" cy="110" r="2"/><circle cx="210" cy="60" r="2"/><circle cx="260" cy="150" r="2"/><circle cx="60" cy="300" r="2"/><circle cx="240" cy="340" r="2"/><circle cx="140" cy="370" r="2"/><circle cx="20" cy="190" r="2"/><circle cx="280" cy="250" r="2"/></g>
    <rect x="-20" y="188" width="340" height="14" rx="7" fill="#C4C7CD"/>
    <ellipse cx="96" cy="206" rx="100" ry="102" fill="#000" opacity=".3"/>
    <circle cx="90" cy="196" r="100" fill="#17181A"/><circle cx="90" cy="196" r="86" fill="#C7372A"/><circle cx="90" cy="196" r="52" fill="#17181A"/><circle cx="90" cy="196" r="24" fill="#B9BCC2"/><circle cx="90" cy="196" r="9" fill="#6E7178"/>
    <rect x="190" y="150" width="20" height="92" rx="4" fill="#17181A"/><rect x="214" y="160" width="14" height="72" rx="4" fill="#2C2E31"/>
    <ellipse cx="240" cy="340" rx="44" ry="30" fill="#EDEDED" opacity=".85"/><ellipse cx="240" cy="336" rx="30" ry="18" fill="#FFFFFF"/>`,
  cat: `
    <rect width="300" height="400" fill="#E7DFD2"/><circle cx="240" cy="70" r="80" fill="#FFF3CC" opacity=".7"/>
    <rect x="0" y="170" width="300" height="230" fill="#6F86A3"/><rect x="0" y="170" width="300" height="80" rx="16" fill="#7F96B3"/><rect x="0" y="300" width="300" height="100" fill="#62799A"/>
    <path d="M150 300q-60 0-60-44 0-46 62-46 70 0 70 50 0 40-72 40z" fill="#E59C4E"/><circle cx="110" cy="222" r="34" fill="#E59C4E"/>
    <path d="M84 204l6-34 22 22zM132 190l12-30 8 36z" fill="#E59C4E"/><g stroke="#B9702C" stroke-width="5" stroke-linecap="round"><path d="M150 222q10 10 8 26M176 220q10 12 8 28M200 230q8 10 4 24"/></g>
    <path d="M220 284q40 6 36-30" stroke="#E59C4E" stroke-width="14" fill="none" stroke-linecap="round"/>
    <g fill="#3A2A1C"><circle cx="100" cy="220" r="3.500"/><circle cx="120" cy="220" r="3.500"/></g>
    <rect x="0" y="320" width="130" height="80" fill="#D9C7A6" opacity=".9"/>`,
};
const VIG = `<radialGradient id="vig" cx=".5" cy=".5" r=".75"><stop offset=".6" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".2"/></radialGradient>`;
/** A drawn stand-in for a photograph. The real app shows the couple's photos here. */
export function photo(name, { vignette = false } = {}) {
  const s = SCENES[name];
  if (!s) throw new Error('no scene ' + name);
  return `<svg class="ph" viewBox="0 0 300 400" preserveAspectRatio="xMidYMid slice">${s}${vignette ? `<defs>${VIG}</defs><rect width="300" height="400" fill="url(#vig)"/>` : ''}</svg>`;
}

// ---------- device chrome ----------
export function statusBar(time, { onDark = false } = {}) {
  return `<div class="statusbar${onDark ? ' on-dark' : ''}"><div class="island"></div><div class="sb-time">${time}</div>
  <div class="sb-right">
    <svg width="18" height="12" viewBox="0 0 18 12" fill="currentColor"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5.500" width="3" height="6.500" rx="1"/><rect x="10" y="3" width="3" height="9" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg>
    <svg width="17" height="12" viewBox="0 0 17 12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M1.500 4.300a10 10 0 0 1 14 0"/><path d="M4.200 7.100a6.200 6.200 0 0 1 8.600 0"/><circle cx="8.500" cy="10.200" r="1.300" fill="currentColor" stroke="none"/></svg>
    <svg width="27" height="13" viewBox="0 0 27 13" fill="none"><rect x=".500" y=".500" width="23" height="12" rx="3.800" stroke="currentColor" opacity=".4"/><rect x="2" y="2" width="20" height="9" rx="2.500" fill="currentColor"/><path d="M25 4.500v4c.9-.3 1.500-1.100 1.500-2s-.6-1.700-1.500-2z" fill="currentColor" opacity=".45"/></svg>
  </div></div>`;
}
export const homeBar = (onDark = false) => `<div class="homebar${onDark ? ' on-dark' : ''}"></div>`;

// ---------- shared components (names match docs/design/visual.md) ----------
export const NAMES = { juno: 'Juno', miles: 'Miles' };
export const avatar = (who, size = 32, cls = '') =>
  `<span class="av ${who} ${cls}" style="width:${size}px;height:${size}px;font-size:${Math.round(size * 0.42)}px">${who === 'juno' ? 'J' : 'M'}</span>`;

/** PondButton: the Pond mark, 25 pt glyph in a 44 pt frame, optional attention dot. Filled while the switcher is open. */
export const pondButton = ({ dot = false, active = false } = {}) =>
  `<div class="ibtn pondbtn" aria-label="Pond">${icon(active ? 'pond.mark.fill' : 'pond.mark', 26)}${dot ? '<i class="dot"></i>' : ''}</div>`;

/** MiniAppBar: title leading, at most one action, Pond button trailing. */
export const miniAppBar = (title, action, { dot = false } = {}) =>
  `<div class="bar"><div class="title2">${title}</div><div class="sp"></div>${action ? `<div class="ibtn">${icon(action, 24)}</div>` : ''}${pondButton({ dot })}</div>`;

/** PushedNav: the stock inline navigation bar. Back shows the parent's name. No Pond button. */
export const navBar = (title, { back = '', trailing = '' } = {}) =>
  `<div class="nav"><div class="lead">${icon('chevron.left', 24, 'style="stroke-width:2.2"')}<span>${back}</span></div><div class="headline">${title}</div><div class="trail">${trailing}</div></div>`;

export const stateHeader = (h, sub) => `<div class="sh"><div class="title1">${h}</div><div class="subhead">${sub}</div></div>`;
export const chip = (text, { tinted = false, glyph = '', cls = '' } = {}) =>
  `<span class="chip${tinted ? ' tinted' : ''} ${cls}">${glyph ? icon(glyph, 14, 'style="stroke-width:2.2"') : ''}${text}</span>`;
export const infoCard = (glyph, h, sub, { tinted = false, sealed = false } = {}) =>
  `<div class="card info${sealed ? ' sealed' : ''}"><div class="disc${tinted ? ' t' : ''}">${icon(glyph, 22)}</div><div><div class="headline">${h}</div><div class="subhead c2">${sub}</div></div></div>`;

// Ripple
export const photoHalf = (scene, selfie, extra = '') => `<div class="half">${photo(scene, { vignette: true })}<div class="inset">${photo(selfie)}</div>${extra}</div>`;
export const stateHalf = (kind, l1, l2) => {
  const glyph = { call: 'camera', sealed: 'lock.fill', wait: 'hourglass' }[kind];
  return `<div class="half state ${kind}"><div class="lk">${icon(glyph, 24)}</div><div class="l1">${l1}</div><div class="l2">${l2}</div></div>`;
};
/** Caption under one half. timing: ['ok'|'late'|'none', text]. heart: 'button' | 'on' | 'from' | ''. */
export const halfCaption = (who, name, { timing = null, caption = '', heart = '', right = false } = {}) => {
  const h = heart === 'button' ? `<div class="ibtn">${icon('heart', 24)}</div>`
    : heart === 'on' ? `<div class="ibtn" style="color:var(--like)">${icon('heart.fill', 24)}</div>`
    : heart === 'from' ? `<span class="from"><span style="color:var(--like)">${icon('heart.fill', 14)}</span>from Miles</span>` : '';
  const t = !timing ? '' : `<div class="timing${timing[0] === 'ok' ? ' ok' : ''}">${timing[0] === 'ok' ? icon('checkmark', 13, 'style="stroke-width:2.6"') : timing[0] === 'late' ? icon('clock', 13, 'style="stroke-width:2"') : ''}<span>${timing[1]}</span></div>`;
  return `<div class="cap1${right ? ' r' : ''}"><div class="who">${avatar(who, 20)}<span>${name}</span><span class="sp"></span>${h}</div>${t}${caption ? `<div class="ctext">${caption}</div>` : ''}</div>`;
};
export const note = (who, name, when, text) =>
  `<div class="note">${avatar(who, 32)}<div><div><span class="who">${name}</span><span class="when">${when}</span></div><div class="tx">${text}</div></div></div>`;
export const notesHeader = (title) =>
  `<div class="sec-title"><div class="title3">${title}</div><div class="footnote c2">Only the two of you</div></div>`;
export const inputBar = (placeholder) =>
  `<div class="bottombar"><div class="inputbar">${avatar('juno', 32)}<div class="field"><span>${placeholder}</span><span style="color:var(--label3)">${icon('arrow.up.circle.fill', 28)}</span></div></div></div>`;

export const toggle = (on = true, cls = '') => `<div class="toggle${on ? '' : ' off'} ${cls}"></div>`;

export function keyboard(sug) {
  const row = (s) => [...s].map((c) => `<div class="k">${c}</div>`).join('');
  return `<div class="kb"><div class="sug">${sug.map((s) => `<div>${s}</div>`).join('')}</div>
    <div class="kr">${row('qwertyuiop')}</div><div class="kr">${row('asdfghjkl')}</div>
    <div class="kr"><div class="k fn" style="width:44px;margin-right:8px">${icon('shift', 22)}</div>${row('zxcvbnm')}<div class="k fn" style="width:44px;margin-left:8px">${icon('delete.left', 24)}</div></div>
    <div class="kr"><div class="k fn" style="width:92px">123</div><div class="k" style="width:190px;font-size:16px">space</div><div class="k fn" style="width:92px">return</div></div>
    <div class="foot">${icon('face.smiling', 27)}${icon('mic', 26)}</div></div>`;
}

export const page = (body, { theme = 'light', cls = '' } = {}) =>
  `<!doctype html><html data-theme="${theme}"><head><meta charset="utf-8"><link rel="stylesheet" href="../pond.css"></head><body><div class="screen ${cls}">${body}</div></body></html>`;
