# Pond mockups

The pictures `docs/design/visual.md` refers to, and what makes them.

| File | What it is |
|---|---|
| `pond.css` | The tokens of the spec as CSS variables, and one class per component |
| `lib.mjs` | Glyphs (each drawn to match the SF Symbol it is named after), drawn stand-ins for photos, and the shared pieces of a screen |
| `build.mjs` | One function per screen; writes `html/` |
| `render.mjs` | Builds, then renders every screen to `png/` with Chromium |
| `contrast.mjs` | Reads the colours from `pond.css` and measures every text and shape pair in light and dark |
| `deutan.mjs` | Prints how far apart two colours are, for full colour vision and after a red-green simulation |
| `html/`, `png/` | The built pages and their pictures, 393 x 852 at scale 1 |

To render again, from this folder: `node render.mjs` (all screens), `node render.mjs 03 12` (the
ones whose names start so), `node render.mjs --scale 2` (twice the pixels), `node render.mjs --dt
--out png-dt` (one Dynamic Type size up, into a folder that is not kept), and `node contrast.mjs`
(must end "0 fail"), and `node deutan.mjs '#07766F' '#3B7420'` (the numbers quoted in section 3 of the spec). It needs Node 20 or later with the `playwright` package and its Chromium,
and these fonts installed: Inter and Inter Display (for SF Pro), Bitstream Charter (for New
York), JetBrains Mono (for SF Mono). The wordmark font is read from
`ios/Pond/Resources/Fonts/Cookie-Regular.ttf`. Nothing here is part of the app or of
`scripts/check.sh`.

`docs/design/visual.md` is the design and these pictures illustrate it: where the two disagree,
the page wins and the picture gets fixed here.
