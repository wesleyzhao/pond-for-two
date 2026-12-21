# Pond: visual design

What Pond's new screens look like, exactly enough to build from. `docs/PLAN.md` decides what
the app does and `docs/design/experience.md` decides screens, flows and wording; this file
decides how they look. Where it differs from either, section 14 says so and why.

The pictures are in [`visual/png`](visual/png) and are made from the sources next to them
([`visual/README.md`](visual/README.md) says how to render them again). They are drawn in HTML,
so three things in them are stand-ins: Inter for SF Pro, Bitstream Charter for New York, and
drawn scenes for photographs. Glyphs are drawn to match the SF Symbol named in section 8.
Every picture is one iPhone screen at 393 x 852 points with the status bar and home indicator
drawn in. The demo couple is Juno and Miles, the phone is Juno's, and every screen shows the
same day: Sunday, December 20, 2026.

The pictures were checked in a browser, not on an iPhone. The app is built with Xcode 27.3 and
`UIDesignRequiresCompatibility: true`, so system bars, sheets, the keyboard and the keypad may
come out a little different from the drawings. Build one root (Ripple's 03 is enough: bar,
StateHeader, PhotoPair, pinned button) in SwiftUI and compare it with the picture before the
mini apps start; where the system's own chrome differs, the system wins and the sizes of
sections 4, 5 and 9 still hold.

Read in this order: how to build from this page (next), tokens (2 to 8), components (9),
screens (10 to 13), then the rules for a new mini app (15).

## How to build from this page

For the engineers and agents who write the SwiftUI.

- **Colours are names.** The tokens of sections 2 and 3 become one Swift file,
  `ios/Pond/Design/Tokens.swift`: one named colour per token, each with its light and its dark
  value, and the tints as `PondTint` values. A view names a token (`PondColor.fill`,
  `tint.wash`). No view holds a hex value, an RGB literal, or black or white at some opacity
  standing in for a token. The few fixed colours this page gives (white on a `fill`, the
  camera's capsule, the shadows) are named in the same file.
- **Type is text styles.** Every row of section 4 is a Dynamic Type text style with a weight
  and a design (`.font(.title2.bold())`). Never a fixed point size. The sizes in the tables
  and the pictures are what the styles come to at the default setting; they are there to
  compare against, not to type in. The one fixed size in the app is InstaDuck's wordmark,
  which is a logo.
- **Every picture is a snapshot target.** Each picture in sections 10 to 13 is the target for
  one rendered snapshot of the real screen: the same state, the demo couple (Juno and Miles,
  on Juno's phone), the same day and the same content. Register the snapshot under the
  picture's file name (`03-ripple-prompt`), render it with `scripts/snapshots_local.sh`, and
  look at the two side by side. A state this page gives only in words gets a snapshot too,
  under a name of its own.
- **When this page and a picture disagree, the page wins.** The pictures are drawings: the
  fonts are stand-ins, the photos are drawn, and a drawing can be a point or two off. The
  words, tokens and sizes written here are the design. Say what differed in the pull request
  so the picture gets fixed.
- **Who builds which component** is the table at the top of section 9.
- Like and Link stay where they are, in InstaDuck's `Theme` (`Theme.like`, `Theme.link`);
  every other row of section 2 and every tint of section 3 is a name in `Tokens.swift`.
- A glyph or control with a written size (the 28-point send button, the 26-point day glyph,
  a 44-point target) keeps that size at every Dynamic Type size. Text never has a fixed size.
- Shell-only pieces (the PondButton, the switcher, Pond settings: 9.4, 9.25 and section 10)
  live in `ios/Pond/Shell`; pieces more than one mini app draws live in `ios/Pond/Components`
  and `ios/Pond/Design`.

## 1. Principles

1. InstaDuck does not change. Pond adds one button to it; every other mini app borrows its
   white canvas, black ink and plain system controls, so the four read as one app.
2. Colour means one thing each. A mini app's tint says "this is Ripple". Orange says "something
   is waiting for you". Red is a heart, or the one row that leaves the space. Green is a switch
   that is on. Nothing else is coloured.
3. Grey means nothing is there yet; a wash of the mini app's tint means today's thing, or
   something your partner made. A lock is drawn only where there is something behind it.
4. One bar, one action, one button. A root screen has a 44-point bar with a title, at most one
   action and the Pond button. A screen has at most one filled button.
5. System controls wherever one does the job: `Toggle`, `Form`, `Picker`, `.alert`, `.sheet`,
   `NavigationStack`, `ProgressView`, text styles. Custom drawing is for the photo pair, the
   tiles and the set table.

6. Words name the person. A string never says he, she, his, her or they about your partner:
   it uses the name ("Miles's photo shows here once it's posted.") or is turned so it needs
   neither ("Both answers show once Miles answers.", "Miles picks separately."). The name is
   the member's name, which exists from the moment the space is made, so there is no "your
   partner" fallback in the mini apps. Clock times always carry AM or PM.

## 2. Colour tokens

Shared colours. Every row is one named colour in `ios/Pond/Design/Tokens.swift` ("How to
build from this page"). Where the last column names a system colour, the token is that system
colour. "Asset" means the token is declared there with the light and the dark value of this
table: a colour set of that name in `ios/Pond/Resources/Assets.xcassets`, or a dynamic colour
built from the two values. Either way the values are written once and views use the name.

| Token | Light | Dark | Used for | SwiftUI |
|---|---|---|---|---|
| Background | `#FFFFFF` | `#000000` | The canvas of every root and pushed screen | `Color(.systemBackground)` |
| Card | `#F2F2F7` | `#1C1C1E` | Cards on the canvas; a neutral photo half | `Color(.secondarySystemBackground)` |
| GroupedBackground | `#F2F2F7` | `#000000` | Settings sheets only | `Form` / `List(.insetGrouped)` draws it |
| GroupedCard | `#FFFFFF` | `#1C1C1E` | Rows in a settings sheet | `Form` draws it |
| Fill | `#EEEEF0` | `#2C2C2E` | Secondary button, neutral chip, the InstaDuck tile | asset `Fill` |
| FillOnCard | `#E4E4E9` | `#3A3A3C` | Discs and tracks drawn on a Card; the empty half of a day thumbnail | asset `FillOnCard` |
| Separator | `#C6C6C8` | `#38383A` | Hairlines (0.5 pt), the note field's edge | `Color(.separator)` |
| FieldLine | `#86868B` | `#7C7C80` | The 1-pt edge of a number field (3:1 on its card) | asset `FieldLine` |
| TextPrimary | `#000000` | `#FFFFFF` | Text | `.primary` |
| TextSecondary | `#636366` | `#AEAEB2` | Secondary text and quiet glyphs. Use this, not `.secondary`: the stock secondary label is about 3.3:1 on Card | asset `TextSecondary` |
| GlyphQuiet | `#AEAEB2` | `#636366` | Disclosure chevrons, a disabled send button, a disabled month arrow. Never text, and never the only mark of a state: it is 1.98:1 on a Card | `Color(.systemGray2)` |
| Like | `#FF3045` | `#FF3B4E` | Hearts, and InstaDuck's own heart dot | `Theme.like` (add the dark value) |
| Destructive | `#D70015` | `#FF6961` | The label of a destructive row or button ("Leave this space on this phone", "Remove exercise"). The stock destructive red is 3.55:1 on white | asset `Destructive`, as `.foregroundStyle` on a `Button(role: .destructive)` |
| Attention | `#C8430D` | `#FF8D52` | The Pond button's dot and the badges on tiles | asset `Attention` |
| OnAttention | `#FFFFFF` | `#2A0F00` | The count inside a badge | asset `OnAttention` |
| SwitcherBackdrop | `#D9D9DE` | `#1C1C1E` | Behind the scaled-back mini app in the switcher | asset `SwitcherBackdrop` |
| Toggle green | `#34C759` | `#30D158` | A switch that is on | `PondColor.toggleOn`, set on the stock `Toggle` by name: left untinted inside a sheet with an accent of its own, the build drew an on switch in neutral grey (14). Never a tint's colour |
| Link | `#0094F5` | `#0094F5` | InstaDuck only, as today | `Theme.link` |

Rules:

- Attention is never a mini app's tint and a tint is never used for a badge.
- Text is TextPrimary or TextSecondary, or a tint role from section 3. GlyphQuiet is for glyphs.
- `Theme.like` has one value today (`#FF3045`). Give it the dark value above.
- Like and Attention are close for people with red-green colour blindness (a colour
  difference of 14 after a deutan simulation, against 30 for full colour vision;
  `visual/deutan.mjs`), so they are never told apart by colour
  alone. A heart is always a heart shape, or InstaDuck's own heart dot sitting on the heart
  button. Attention is always on the Pond button or on a tile. 9.1 gives the two dots different
  sizes, places and VoiceOver words.

## 3. Per-mini-app tint

A tint is four colours with fixed jobs. Every component takes them from the environment
(`\.pondTint`), so a component never names a mini app.

```swift
public struct PondTint { public let accent, fill, wash, onWash: Color }
```

| Role | Job |
|---|---|
| `accent` | Tinted text and glyphs on Background, Card or the wash: "On time", the streak, a selected option's tick, a progress bar, plain buttons |
| `fill` | The background of a filled thing that carries white text or a white glyph: the primary button, the tile's disc, the Start capsule, today's pill, the timer bar |
| `wash` | A quiet surface: the tile, the question panel, the partner's answer, the next set's row |
| `onWash` | The mini app's name and the eyebrow when they sit on the wash |

Body text on a wash is TextPrimary and secondary text is TextSecondary. In light, `accent` and
`fill` are the same colour; in dark they differ, because a colour light enough to read as text
on black is too light to carry white text.

| Mini app | Role | Light | Dark | Asset name |
|---|---|---|---|---|
| Pond (shell, welcome, Pond settings) | accent | `#0A5C90` | `#74BEEF` | `PondAccent` |
| | fill | `#0A5C90` | `#1273AE` | `PondFill` |
| | wash | `#DFEDF6` | `#0C263B` | `PondWash` |
| | onWash | `#083F66` | `#C4E3FA` | `PondOnWash` |
| Ripple (`daily`) | accent | `#07766F` | `#4FD3C9` | `RippleAccent` |
| | fill | `#07766F` | `#097F78` | `RippleFill` |
| | wash | `#DCF1EE` | `#0A2A27` | `RippleWash` |
| | onWash | `#06504B` | `#B5ECE6` | `RippleOnWash` |
| Deep End (`questions`) | accent | `#5448C8` | `#A9A2FF` | `DeepEndAccent` |
| | fill | `#5448C8` | `#675BDB` | `DeepEndFill` |
| | wash | `#ECEAFB` | `#201B49` | `DeepEndWash` |
| | onWash | `#332A8C` | `#D7D3FF` | `DeepEndOnWash` |
| Paddle (`lift`) | accent | `#3B7420` | `#9AD46A` | `PaddleAccent` |
| | fill | `#3B7420` | `#3F7F22` | `PaddleFill` |
| | wash | `#E8F3D8` | `#172B0B` | `PaddleWash` |
| | onWash | `#2A5514` | `#CFEDB3` | `PaddleOnWash` |
| InstaDuck (`instaduck`) | accent, fill | TextPrimary | TextPrimary | none |
| | wash | Fill | Fill | none |
| | onWash | TextPrimary | TextPrimary | none |

InstaDuck has no colour: its disc is black with a white glyph in light and white with a black
glyph in dark, and its tile is the neutral Fill.

The label of the white capsule on the timer bar is `PaddleFill` in both appearances (5.67 and
4.92 on white). There is no extra Paddle colour.

Measured contrast (`node visual/contrast.mjs`, 165 pairs, 0 fail): white on every `fill` is
4.86 or more; `accent` on Background, Card and its own wash is 4.66 or more; `onWash` on its
wash is 7.58 or more; TextSecondary on every surface it sits on is 4.73 or more; a `fill` shape
against its own wash, FieldLine against its surface, Like and Attention against every surface
are 3.0 or more. The tightest pairs are the dark `fill` against the dark wash (3.02 to 3.14),
FieldLine on a light wash (3.03 to 3.15) and Like on a light wash (3.05 to 3.17). The run also
measures Destructive, the timer bar's track, the chip on a photo, and Ripple's camera cover
with dark values on black (section 11, "Camera and review").

How far apart the tints are. Paddle is a leaf green (hue 101), 75 degrees from Ripple's teal
(176) and 145 from Deep End's violet (246). Measured as a colour difference (CIE76, and the
same after a deutan simulation, `node visual/deutan.mjs`): Ripple and Paddle fills 43 and 42, washes 13 and 13; Ripple
and Deep End fills 93 and 61, washes 13 and 6; Paddle and Deep End fills 129 and 102, washes
23 and 19. Two pale washes are never far apart, so a wash is never the only thing that says
which mini app this is: a tile always carries its disc in the `fill`, its glyph and its name,
and a root always carries its title.

Pond's own blue (hue 203) is 27 degrees from Ripple's teal. That is allowed: Pond's tint is
never a tile and never shares a screen with a mini app's tint. It is used on Welcome, on
onboarding and for the controls of Pond settings.

## 4. Type

SF Pro through SwiftUI text styles everywhere, so Dynamic Type works. New York
(`.fontDesign(.serif)`) is used for one thing: the words of a Deep End question and its
answers. SF Mono for the invite code. No SF Rounded. The Cookie wordmark stays in InstaDuck's
header and is used nowhere else. Tracking is the system's except where given.

| Role | Text style | Weight | Design | Tracking | Size at default |
|---|---|---|---|---|---|
| Couple's names in the switcher; "Pond" on Welcome | `.largeTitle` | bold | default | 0 | 34/41 |
| State header ("Waiting for Miles"); "Week 3" | `.title` | bold | default | 0 | 28/34 |
| Bar title ("Ripple"); the day's name in a session; "Yesterday" | `.title2` | bold | default | 0 | 22/28 |
| Section heading ("Notes", "Earlier"); exercise name; tile name; option label | `.title3` | semibold | default | 0 | 20/25 |
| Row title; button label; "This week"; name in an answer card | `.headline` | semibold | default | 0 | 17/22 |
| Body; a set's logged numbers; Earlier question text | `.body` | regular | default | 0 | 17/22 |
| Name and caption under a photo; note text; tile glance; card subtitles | `.subheadline` | regular (names semibold) | default | 0 | 15/20 |
| Meta: times, "On time", footers, plan lines, chips (medium) | `.footnote` | regular | default | 0 | 13/18 |
| Eyebrow: the pack's name | `.footnote` | semibold | default | 0.3, uppercase | 13/18 |
| Table column heads; a set's percentage; bar labels ("Rest", "Next") | `.caption` | regular | default | 0 | 12/16 |
| Day numbers over a thumbnail; weekday initials (semibold) | `.caption` | medium | default | 0 | 12/16 |
| "now" under a week number | `.caption2` | medium | default | 0 | 11/13 |
| Question, unanswered | `.title2` | regular | serif | 0 | 22/28 |
| Question, once answered | `.title3` | regular | serif | 0 | 20/25 |
| Answer text, the editor, the optional line | `.body` | regular | serif | 0, `lineSpacing(3)` | 17/25 |
| Timer | `.title` | bold | default, `monospacedDigit()` | 0 | 28/34 |
| Invite code | `.callout` | regular | monospaced | 0 | 16/21 |

Every number in Paddle, every clock time and every count uses `monospacedDigit()`.

Operand order: Paddle always writes weight first, then reps: "70 × 5" with the multiplication
sign (U+00D7), never "5 × 70". A plan line reads "50% × 8 · 60% × 6 · 6 sets of
75% × 5".

Dynamic Type: every screen was rendered one size up (17 to 19 points) with no clipped or
overlapping text; headers and tile lines wrap to a second line. Do not fix heights of anything
that holds text. Use `minHeight`.

## 5. Spacing and radii

A 4-point grid. The values in use:

| Name | Points | Used for |
|---|---|---|
| hair | 2 | The gap between the two photos of a pair; between a title and its subtitle |
| xs | 4 | Icon to its label in a meta line |
| s | 8 | Between a heading and its content; between chips |
| m | 12 | Between cards; icon to text in a row; the tile grid's gap |
| l | 16 | Screen margin; card padding |
| xl | 24 | Welcome's margin; before a new section |

Screen margin is 16 everywhere except Welcome (24). The photo pair and the next-set row are
full width. A section heading sits 16 to 22 below the content above it and 8 above its own.

| Radius | Points | Used for |
|---|---|---|
| tile | 22 | Switcher tiles |
| card | 16 | Cards, the question panel, answer cards |
| button | 14 | Primary and secondary buttons, option rows |
| small | 12 | Week chips, the selfie inset |
| field | 8 | Number fields, day thumbnails |
| capsule | half the height | Chips, the note field, Start and Skip |
| app | 44 | The scaled-back mini app in the switcher |

All rounded rectangles use `RoundedRectangle(cornerRadius:style: .continuous)`.

Touch targets: every control is at least 44 x 44 points, including the heart, the number
fields (44 tall), Start (64 x 44) and the icon buttons in bars (44 x 44 around a 24-point
glyph).

## 6. Materials and elevation

The design is flat. Surfaces are told apart by colour, not shadow.

| Where | What |
|---|---|
| Canvas | Background. Roots and pushed screens are never grouped grey |
| Cards | Card or a wash, no stroke, no shadow |
| `MiniAppBar`, pushed navigation bar | Background, opaque, no hairline. Content scrolls under the system's own scroll-edge effect only on pushed screens, except the time zone list pushed from Pond settings (section 10, screen 14), whose top edge is cut hard |
| Pinned action bar (a button) | Background, no hairline, in `safeAreaInset(edge: .bottom)` |
| Note input bar | `.bar` material with a 0.5-pt Separator on top, in `safeAreaInset(edge: .bottom)` |
| Timer bar | `PaddleFill`, opaque, runs under the home indicator |
| Settings and import | The system sheet (`.sheet`, large detent), grouped |
| Switcher veil | Background at 94% over a 30-pt blur of the mini app behind (`.regularMaterial` under `Color(.systemBackground).opacity(0.94)`), masked by a vertical gradient: solid down to 60 points below the last row of tiles, clear 50 points further down |
| Shadows | Two only. A tile in light: `y 6, blur 20, black 8%` plus `y 1, blur 2, black 4%`; none in dark. The selfie inset: `y 2, blur 8, black 25%` with a 2.5-pt white edge; the camera's 112 x 150 inset has the same shadow with a 3-pt edge |

## 7. Motion

Durations are for the default setting; every line has its Reduce Motion form
(`@Environment(\.accessibilityReduceMotion)`). Haptics use the existing `Haptics` helpers.

| Transition | Default | Reduce Motion |
|---|---|---|
| Open the switcher | The mini app scales 1 to 0.92 and its corners round 0 to 44, the veil fades in, the header and tiles rise 12 points and fade in. One spring: response 0.32, damping 0.86. `Haptics.soft()` | Cross-fade, 0.2 s, no scale |
| Close the switcher (Pond button, swipe down, tap below the tiles, tap the ringed tile) | The reverse, same spring | Cross-fade, 0.2 s |
| Choose another tile | The veil and tiles fade out in 0.2 s while the chosen mini app, already at 0.92, cross-fades in for the old one and scales to 1 on the same spring. `Haptics.soft()` | Cross-fade, 0.2 s |
| Attention dot appears or goes | Scale 0 to 1, spring response 0.3, damping 0.6 | Fade, 0.15 s |
| Ripple, the call | The two rings round the camera glyph breathe: scale 1 to 1.08 and back, 2.4 s, ease in and out, forever while the round is due | Still |
| Ripple, sending | The "Sending…" chip fades in over 0.2 s; no spinner | Same |
| Ripple, first look at a revealed pair | The sealed half cross-fades to the photo, which starts at blur radius 20 and sharpens to 0 over 0.6 s, ease out. `Haptics.success()`. Later visits show it sharp at once | Cross-fade, 0.2 s; same haptic |
| Deep End, lock in | The editor card cross-fades to the answer card, 0.25 s | Same |
| Deep End, waiting | The hourglass disc's opacity goes 1 to 0.55 and back, 1.6 s, ease in and out, forever | Still |
| Deep End, first look at a revealed pair | Your card, then your partner's, turn over about the horizontal axis (`rotation3DEffect`), 0.5 s each, the second starting 0.15 s after the first. `Haptics.success()` | Both fade in, 0.2 s; same haptic |
| Heart | InstaDuck's own: the glyph swaps to `heart.fill` and bounces (`symbolEffect(.bounce)`), `Haptics.like()` | Swap, no bounce |
| Mini app moves one place (Pond settings, while reordering); the arrows come or go | Rows slide, the system default | Instant |
| Option chosen (pick question, variant) | Background and ring change over 0.15 s, ease out; `Haptics.tap()` | Instant |
| Note arrives or is sent | The row fades in, 0.2 s; the list scrolls to it | Same, scroll without animation |
| Paddle, Start to Done to tick | The control's content swaps with `.contentTransition(.symbolEffect(.replace))`; the wash moves to the next row with `.snappy` (0.25 s) | Instant |
| Timer bar appears or goes | Slides from the bottom edge (`.move(edge: .bottom)`), spring response 0.35, damping 0.9 | Fade, 0.2 s |
| Timer bar's track | Width follows the clock, linear, updated every second | Same |
| Rest over | The bar goes (as above); `Haptics.success()`; the local notification "Rest's over: Bench, set 5" if the phone is locked | Same |
| Push, sheet, alert, keyboard | The system's | The system's |

## 8. Iconography

SF Symbols, regular weight, in `.imageScale(.medium)` at the text style of their neighbour
unless a size is given. No emoji stands for an icon anywhere.

| Glyph | SF Symbol | Where |
|---|---|---|
| Pond mark | custom `pond.mark` | The Pond button |
| Pond mark, filled | custom `pond.mark.fill` | The Pond button while the switcher is open |
| InstaDuck | `photo.on.rectangle` | Tile, settings row |
| Ripple | `camera.aperture` | Tile, settings row |
| Deep End | `bubble.left.and.bubble.right` | Tile, settings row |
| Paddle | `dumbbell` | Tile, settings row |
| Settings | `gearshape` | Switcher header, Paddle's bar, the History screens |
| Ripple history | `calendar` | Ripple's bar |
| Deep End history; "Last week" | `clock.arrow.circlepath` | Deep End's bar; the exercise card |
| Session menu | `ellipsis.circle` | Paddle session |
| Back | system back chevron (`chevron.left`) | Pushed screens |
| Disclosure | `chevron.right` | Rows that push |
| Collapsed | `chevron.down` | A finished exercise |
| Previous and next month | `chevron.left`, `chevron.right` | Ripple history |
| Take the photo | `camera` | The call half |
| Open camera | `camera.fill` | Ripple's primary button |
| Hidden until you act; lock in; locked | `lock.fill` | The sealed half, "Lock in answer", the "has answered" chip, a locked answer, a day that stayed locked |
| Nothing yet | `hourglass` | The waiting half, the waiting card |
| You will be told | `bell` | Ripple's notification card |
| Streak | `flame.fill` | "12 days in a row" |
| Heart | `heart`, `heart.fill` | Under a photo, on an answer, "from Miles" |
| Done, on time, saved, chosen | `checkmark` | "On time", "All saved", a finished week, a logged set in a read-only log, a chosen list row |
| Late | `clock` | "24 min late" |
| No photo | `minus` | A day neither posted; the missed half |
| Set or day done; option chosen | `checkmark.circle.fill` | Set rows, day rows, option rows |
| Set or day not done; option not chosen; a text exercise not done | `circle` | The same places |
| A day that is started | `circle.lefthalf.filled` | The day row |
| Exercise menu | `ellipsis` | The exercise card |
| Superset | `link` | The exercise card's "Superset with" line |
| Add; one more | `plus` | "Add set", "Add exercise", the run counter |
| One fewer | `minus` | The run counter |
| Delete a digit | the keypad's own key | The decimal pad |
| Not joined yet | `person.badge.plus` | The card shown until your partner joins |
| Camera not allowed | `camera` | The camera's no-permission screen |
| Something went wrong, said quietly | `exclamationmark.circle` | A form error, a change that could not be saved |
| Needs a newer Pond | `arrow.down.circle` | The update cards |
| A menu of choices | `chevron.up.chevron.down` | The week in the partner's log |
| A phone | `iphone` | Devices |
| Look only | `eye` | The partner's log |
| Saved on this phone | `iphone` | The saved line while offline |
| Send | `arrow.up.circle.fill` | The note field |
| Close the camera | `xmark` | Ripple's camera |
| Copy | `doc.on.doc` | Invite code |
| Share | `square.and.arrow.up` | Invite code |
| Move up, move down | `arrow.up`, `arrow.down`, `.body` semibold, PondAccent (GlyphQuiet and disabled at the end of the list) | Mini apps in Pond settings, while their order is being changed (46) |

InstaDuck keeps the glyphs it has (`heart`, `bubble`, `bookmark`, `ellipsis`, `sparkles`,
`house`, `house.fill`, `magnifyingglass`, `map`, `line.3.horizontal`, `squareshape.split.3x3`).

`flame.fill` in the pictures is a hand drawing; the app shows the real symbol, which has the
inner flame cut out.

**The Pond mark.** A custom symbol, exported as an SF Symbol template so it takes weight and
scale like the heart beside it. On a 24-unit square, y down:

- `pond.mark`: a circle of radius 9.6 centred at 12, 12; a horizontal line from x 2.6 to 21.4
  at y 12.6 (the waterline of the app icon); below the line three short strokes, two at y 16
  (x 7 to 10.6 and 13.4 to 17) and one at y 19 (x 10.2 to 13.8), the icon's ripples. Stroke 1.8
  for the circle and the waterline, 1.6 for the ripples, round caps, no fill.
- `pond.mark.fill`: the lower part is one filled shape, the half disc of radius 10.1 centred
  at 12, 12.6 lying below y 12.6 (10.1 is the outer edge of the 1.8 stroke, plus the 0.6 the
  centre moves down), with the same three strokes knocked out of it at 1.6. The upper part is
  a stroked arc only: radius 9.6 centred at 12, 11.8, from x 2.4 to x 21.6, stroke 1.8, round
  caps. That leaves a clear band of about 0.8 between the arc's ends and the filled half, so
  the waterline reads as a gap.

Monochrome, TextPrimary. The source drawings are `pond.mark` and `pond.mark.fill` in
[`visual/lib.mjs`](visual/lib.mjs); the two descriptions above are those paths in words.

## 9. Components

Each has a name to build it under. "Tint" means the roles of section 3 from the environment.

### Who builds which component

The shell pull request (8 in PLAN's build order) builds every component below that more than
one mini app uses, with `Tokens.swift`, `PondTint` and the two Pond symbols. They go in
`ios/Pond/Components` and `ios/Pond/Design`, which every mini app may use. A mini app's own
pull request (11a Paddle, 11b Deep End, 11c Ripple) builds the rest, inside its own folder
under `ios/Pond/MiniApps`. Nobody writes a second copy of a shared component: a mini app that
needs one changed changes the shared file.

| Built by | Components |
|---|---|
| Shell (pull request 8) | 9.1 PondButton, 9.2 MiniAppBar, 9.4 Switcher and SwitcherTile, 9.5 StateHeader, 9.6 Buttons, 9.7 InfoCard, 9.7a AskCard, 9.8 Chip, 9.12 Heart, 9.13 Notes, 9.18 OptionRow, 9.25 Settings rows. 9.9 Avatar is there already (`AvatarView`) |
| Ripple (11c) | 9.10 PhotoPair, 9.11 HalfCaption, 9.14 WeekStrip, DayCell and MonthGrid, and the camera cover |
| Deep End (11b) | 9.9 AnswerDots, 9.15 QuestionHeader, 9.16 AnswerEditor, 9.17 AnswerCard, 9.19 EarlierRow |
| Paddle (11a) | 9.20 WeekChips, WeekCard, DayRow and the progress style, 9.21 ExerciseCard and its rows, 9.22 TimerBar, 9.23 ReadOnlyCard, 9.24 SavedLine |
| Nobody | 9.3 PushedNav and 9.26 are the system's own |

### 9.1 PondButton

- Purpose: opens the switcher from any root screen; closes it when it is open.
- Anatomy: the Pond mark, 26 x 26, in a 44 x 44 frame. An optional attention dot: a 10-point
  Attention circle with a 1.5-point Background ring, its centre 11 points in from the frame's
  trailing edge and 12 down from its top.
- The attention dot and InstaDuck's heart dot can sit 44 points apart in the feed. They differ
  in four ways, so colour is not the only one: size (10 against 9 points), place (on the Pond
  mark's rim against the heart's upper right, offset 3 right and 2 up as built), the glyph
  they sit on, and what VoiceOver says ("Pond, something new" against the heart button's own
  "Activity"). Do not restyle the heart dot.
- States: resting (`pond.mark`); attention (dot, when a mini app other than the one on screen
  has a badge); open (`pond.mark.fill`, no dot, shown in the switcher's header in the same
  place).
- Accessibility: label "Pond"; value "Something new" when the dot shows; hint "Shows your mini
  apps"; while open the label is "Close Pond". Trait: button. Identifier `pond.switcher`.
- Used on: every root (01, 03 to 05, 07, 09 to 11, 20, 21, 23, 25, 42 to 44 and their dark
  versions) and the switcher (02, 16). Never on a pushed screen, a sheet or the camera cover.
- In InstaDuck's four roots it goes into the header each screen already draws (01 and 44 show
  two of them):

| Root | Where the 44 x 44 frame goes | What moves |
|---|---|---|
| Feed (`FeedHeader`) | Far trailing, after the heart; the header keeps its 6-point trailing padding | The heart moves 44 points left |
| Profile | Far trailing, after the `line.3.horizontal` menu button; same 6-point trailing padding | The menu button moves 44 points left; the handle truncates at the tail if it must |
| Search | In the `searchBar` row, after the field, 6 points from the trailing edge | The field gets 44 points narrower. While searching, "Cancel" takes this place and the Pond button is not shown; it returns when the search ends |
| Places | In its own 46 x 36 `.regularMaterial` capsule (as the list/map toggle's), after the toggle and 8 points from it, on the same 12-point trailing padding | The toggle moves 54 points left. The "Places" capsule does not move |

### 9.2 MiniAppBar

- Purpose: the top bar of a mini app's root.
- Anatomy: 44 points tall under the status bar, Background, no hairline. Leading: the title,
  `.title2` bold, 16 from the edge. Trailing: at most one action (44 x 44, 24-point glyph,
  TextPrimary), then PondButton; 6 points from the trailing edge.
- States: with or without the action. The title never truncates before the action is dropped;
  at accessibility sizes the title scales to `.title3`.
- Accessibility: the title is a header; the action has a label ("History", "Paddle settings").
  Order: title, action, Pond.
- How it is built: a root hides the system navigation bar and draws this one
  (`.toolbar(.hidden, for: .navigationBar)`, as InstaDuck's roots do), and still sets
  `.navigationTitle("Ripple")` (or its own name). The hidden bar's title is what the system
  back button of a pushed screen shows, so 06 reads "Ripple" and 12 reads "Week 3" with no
  extra code. A pushed screen that pushes again sets its own `.navigationTitle` the same way.
- Used on: 03 to 05, 07, 09 to 11, 17, 18, 20, 21, 23, 25, 28 to 30, 42, 43.
- The actions: Ripple `calendar` (History), Deep End `clock.arrow.circlepath` (History), Paddle
  `gearshape` (Paddle settings). Ripple's and Deep End's settings open from a `gearshape` on
  their History screens.

### 9.3 PushedNav

The stock `NavigationStack` bar, inline title (`.headline`), system back button showing the
parent's title, at most one trailing item. No Pond button. Used on 06, 08, 12, 13, 19, 22, 24,
27, 31 to 34, 40, 45.

### 9.4 Switcher and SwitcherTile

- Purpose: the hallway between mini apps (PLAN E2).
- Anatomy, back to front: SwitcherBackdrop; the current mini app scaled to 0.92 with 44-point
  corners, not interactive; the veil (section 6); the header; the tiles.
- Header: at the bar's height, leading the two avatars (32 points, the second overlapping the
  first by 7 with a 2-point ring), trailing `gearshape` (Pond settings) and PondButton in its
  open state. Below, 6 points down: the couple's names, `.largeTitle` bold, then the days line,
  `.subheadline` TextSecondary, 2 points under it.
- The days line: "1,747 days together" is the number of whole days from the space's
  anniversary to today, in the space's time zone, with the locale's grouping; one day reads
  "1 day together". The date is the one the space already has (`Space.anniversary`), set in
  InstaDuck's Edit profile under "Show our anniversary". Pond adds no date field, and "New
  space" does not ask for one. A space with no anniversary, which every new space is, has no
  days line: the names are the whole header, nothing is drawn in the line's place, and the
  tiles sit 18 below the names. The same when the count would be 0.
- Tiles: 18 points below the days line. Two columns, 12-point gap, 16-point margins, one tile
  per mini app that is on, in the couple's order. A tile: wash, radius 22, padding 14, at least
  158 tall and as tall as the tallest in its row. Top leading: a 40-point `fill` disc with the
  mini app's glyph (22 points, white; InstaDuck: Background on TextPrimary). Top trailing: the
  badge. Bottom leading: the name (`.title3` semibold, `onWash`), then the glance
  (`.subheadline`, TextPrimary, two lines at most), 2 points apart.
- Badge: a count is a capsule 24 tall, at least 24 wide, Attention with the number in
  OnAttention (`.footnote` semibold); a plain "needs you" is a 12-point Attention dot, 6 points
  in. Paddle never has one.
- The tile you came from: a 2-point TextPrimary ring 3 points outside the tile, and a "You were
  here" chip (9.8, Background on the wash) on its own line above the name.
- Below the tiles the veil clears and the lower part of the mini app shows through, sharp. A
  tap there, a swipe down, the Pond button or the ringed tile goes back.
- States: light and dark; one to four tiles (a single tile keeps its column width); a glance
  of one or two lines.
- Accessibility: the header reads "Juno and Miles, 1,747 days together" as one header (the
  names alone when there is no days line). Each
  tile is one button: "Ripple. Miles posted. Your turn. Needs you." ("12 new" for a count; the
  current tile adds "You were here"). The scaled mini app behind is hidden from VoiceOver;
  the escape gesture closes the switcher.
- Used on: 02, 16.

### 9.5 StateHeader

- Purpose: says what state today's round is in, in words, at the top of a root.
- Anatomy: a `.title` bold line and a `.subheadline` TextSecondary line 4 points under it, 16
  margins, 10 below the bar.
- Accessibility: one element, header trait, both lines.
- Used on: 03 to 05, 17, 21, 22, 25, 28, 29.

### 9.6 Buttons

- Primary: `Button` with `.buttonStyle(.borderedProminent)`, `.controlSize(.large)`,
  `.buttonBorderShape(.roundedRectangle(radius: 14))`, `.tint(tint.fill)`, full width, at
  least 50 tall, label `.headline` white, an optional leading glyph. One per screen.
  Disabled: Fill with a TextSecondary label and glyph (43), not the tint at half strength,
  so the label still reads (5.2:1).
- Secondary: the same shape on Fill with a TextPrimary label ("Join with an invite",
  "Retake").
- Plain: `.buttonStyle(.plain)` text in `accent`, `.headline`, 44 tall ("Import from Sprint
  Lift Log").
- Pinned action: a primary button in `safeAreaInset(edge: .bottom)` on Background, 12 above, 16
  at the sides, with an optional centred `.footnote` TextSecondary line 8 below it. Used on 03,
  08, 23, 25, 28. On 07 the same button sits 12 above the keyboard.
- Accessibility: the label is the visible text; the footnote is read after the button.

### 9.7 InfoCard

- Purpose: one calm fact that is not an action.
- Anatomy: a Card (radius 16, padding 14 by 16); a 44-point disc with a 22-point glyph; a
  `.headline` line and a `.subheadline` TextSecondary line.
- States: neutral (disc FillOnCard, glyph TextSecondary: "Miles hasn't answered yet"); tinted
  (disc wash, glyph `accent`: "You'll get a notification when Miles posts"); sealed (the card
  itself is the wash, the disc is the `fill` with a white `lock.fill`: "Miles has answered" /
  "Unlocks when yours is delivered.", 40). Sealed follows the lock rule of 9.10: it is used
  only when something is really behind it. It never has a chevron and is not a button.
- Accessibility: one static element, both lines.
- Used on: 04, 09, 20, 29, 30, 40, 42.

### 9.7a AskCard

- Purpose: a question with two answers that belongs to the page, not over it. Used for the
  notification ask and for the card that offers the invite.
- Anatomy: a Card, radius 16. On top the InfoCard's row (padding 14 by 16): the 44-point disc,
  a `.headline` line, a `.subheadline` TextSecondary line. Under a hairline that runs edge to
  edge, one or two text buttons side by side, each at least 44 tall, `.body` in `accent`, a
  hairline between them; the second (the one that says yes) is semibold.
- States: two buttons ("Not now" | "Turn on", 43); one button ("Share invite", 42, semibold,
  disc neutral). After "Not now" or "Turn on" the card is gone for good.
- Accessibility: the two lines are one element; then the buttons in order.
- Used on: 42, 43.

### 9.8 Chip

- Purpose: a small label for a fact. It is not a control and must not look like one: no
  chevron, no fill colour.
- Anatomy: a capsule at least 26 tall, padding 4 by 10, `.footnote` medium, an optional
  14-point leading glyph.
- States: neutral (Fill, TextPrimary: "Home", and "Sending…" on a card); tinted (wash,
  `onWash`: "Miles has answered"); on a wash (Background, TextPrimary: "Scaled", "You were
  here"); on a photo (Background at 92% opacity, TextPrimary: "Sending…" over your photo; no
  material, so the label is 17:1 or more over any photo).
- Accessibility: static text, joined to its row where it sits in one.
- Used on: 02, 08, 11, 14, 16, 21, 40.

### 9.9 Avatar and AnswerDots

- Avatar: the existing `AvatarView`, used as it is: the person's photo when there is one,
  otherwise the initial on its own gradient. The pictures draw two flat colours only because
  they are drawings. Sizes in use: 20 (under a photo), 22 (answer dots), 28 (answer card), 32
  (notes, settings, switcher), 36 (the partner's log row).
- AnswerDots: two 22-point avatars 4 apart, you first. Filled when that person has answered, a
  1.5-point TextSecondary ring with the initial in TextSecondary when not.
- Accessibility: AnswerDots reads "You answered, Miles hasn't" (or the three other cases).
- Used on: 02 to 05, 09 to 11, 13, 14, 24.

### 9.10 PhotoPair

- Purpose: Ripple's two photos, or what stands in for one.
- Anatomy: two halves side by side, full width, 2 points apart, each 3:4. You are always on
  the left. A half is one of:
  - Photo: the back-camera photo, aspect fill. The front-camera photo is inset at the top
    leading corner, 10 points in: 56 x 75, radius 12, a 2.5-point white edge, the shadow of
    section 6. Every photo half has the inset. Tapping the inset swaps the two.
  - Call (your half while the round is due): wash; a 48-point ring in `accent` with `camera`
    inside and two fainter rings outside it (9 and 18 points out, 45% and 20%); "Your photo"
    (`.subheadline` semibold) and "Not taken yet" (`.footnote` TextSecondary).
  - Sealed (your partner has posted and you may not see it yet): wash; a 48-point `fill` disc
    with a white `lock.fill`; "Miles posted" and one line saying what unlocks it.
  - Waiting (your partner has not posted): Card; a 48-point FillOnCard disc with `hourglass` in
    TextSecondary; "Miles hasn't posted yet" and one line.
  - None (a past day without your photo): Card; the same disc with `minus`; "No photo from
    you".
- The rule: a lock is drawn only on Sealed, where a photo exists. Grey halves hold nothing.
- A state half is laid out from the top so two of them line up: the 48-point disc (the call
  ring is the same 48), 24 below it the first line, 3 below that the second line, which always
  keeps room for two lines. The block is centred in the half as a whole.
- States: the combinations in screens 03, 04, 05, 20, 21, 22. While sending, your photo half
  carries a "Sending…" chip (9.8, on a photo) centred 10 points from its bottom.
- Accessibility: each half is one element. Photo: "Your photo, Desk lunch, again" / "Miles's
  photo, Oranges are back" with the action "Swap front and back". Call: "Your photo. Not taken
  yet." Sealed: "Miles posted 22 minutes ago. Post yours to see it." Waiting: "Miles hasn't
  posted yet."
- Used on: 03, 04, 05, 17, 20, 21, 22, 28, 29.

### 9.11 HalfCaption

- Purpose: who, when and what, under each half.
- Anatomy: two columns matching the halves. First row, at least 44 tall: a 20-point avatar,
  the name ("You" or the partner's name, `.subheadline` semibold), then at the trailing end the
  heart (9.12). Second row: timing, `.footnote`. Third row: the caption, `.subheadline`.
- Timing states: on time (`checkmark` and "On time" in `accent`, semibold); late (`clock` and
  "24 min late" or "2 h late" in TextSecondary, regular, the same size: lateness is said, not
  scolded); not yet ("Not yet", TextSecondary); none.
- Long names: each column is half the screen less its margins (about 172 points). The name is
  one line and truncates at the tail (`lineLimit(1)`, `truncationMode(.tail)`); the avatar and
  the heart keep their full size (`fixedSize`) and are never pushed out. With the "from Miles"
  marker, the marker gives way first: it shortens to the 14-point heart alone when the two
  names do not fit, and VoiceOver still says "Miles hearted this". Timing never truncates; the
  caption wraps to as many lines as it needs. At accessibility text sizes the heart or marker
  moves to its own row under the name.
- Accessibility: the name row and timing read with the half above ("Miles, on time"); the
  caption is its own element; the heart is its own button.
- Used on: 03, 04, 05, 17, 20, 21, 22, 28, 29.

### 9.12 Heart

One heart per photo and per answer. You can heart only what your partner made.

- On your partner's item: a 44 x 44 button, 24-point glyph: `heart` in TextPrimary when off,
  `heart.fill` in Like when on.
- On your own item: not a button. When your partner has hearted it, a marker: a 14-point
  `heart.fill` in Like and "from Miles" in `.footnote` TextSecondary. Nothing when they have
  not.
- Accessibility: button label "Heart Miles's photo" (or "answer"), value "On" or "Off". The
  marker reads "Miles hearted this".
- Used on: 05, 10, 17, 18, 20, 45.

### 9.13 Notes

The same pieces as InstaDuck's comments, so the thread looks like the one the couple knows.

- NotesHeader: a `.title3` semibold title ("Notes" in Ripple, "Talk about it" in Deep End) and
  "Only the two of you" in `.footnote` TextSecondary at the trailing end, on one baseline.
- NoteRow: a 32-point avatar; the name (`.subheadline` semibold) and time (`.footnote`
  TextSecondary, 6 points after it) on one line; the text (`.subheadline`) below. 7 points
  above and below; 10 between avatar and text.
- A note's time: made today, the time alone ("2:41 PM"); on another day in the last six, the
  short weekday and the time ("Sat 2:10 PM", 20); older, the date and the time ("Dec 3, 2:10
  PM"); in another year, the date with its year and no time ("Dec 3, 2025"). Days are the
  space's days. Monospaced digits, always AM or PM. An AnswerCard's time follows the same
  rule (9.17).
- NoteInputBar: in `safeAreaInset(edge: .bottom)` on the `.bar` material with a hairline on
  top; padding 12 above, 16 at the sides. Your 32-point avatar, then a capsule field at least
  44 tall with a 1-point Separator edge, placeholder "Add a note for Miles…" in `.subheadline`
  TextSecondary, and inside its trailing end the send button, `arrow.up.circle.fill` at 28
  points: GlyphQuiet and disabled while empty, `accent` once there is text. The button's hit
  area is 44 x 44, centred on the glyph (`.frame(width: 44, height: 44)` and
  `.contentShape(Rectangle())`). The glyph stays 9 points inside the field's edge and the
  field is 48 tall at the default size, so the 44-point frame fits inside the field and
  nothing else moves. The field grows to five lines.
  It rides above the keyboard.
- Accessibility: a row reads "Miles, 2:41 PM. Is that my mug?". The field's label is its
  placeholder. Send: "Send note".
- Used on: 05, 10, 17, 18, 20, 45.

### 9.14 WeekStrip, DayCell, MonthGrid

- DayCell: the day number (`.caption` medium) above a thumbnail, 3 points apart. The thumbnail
  is 3:4, radius 8, split down the middle with a 1.5-point gap, you on the left. Kinds: both
  (two photos); only you (your photo, FillOnCard); stayed locked (FillOnCard, and the wash with
  a 13-point `lock.fill` in `accent`); neither (Card with a 1-point Separator edge and a `minus`
  in TextSecondary); future (the number only, in TextSecondary, with no thumbnail and no room
  kept for one: a row of days still to come is only as tall as its numbers); before the
  space's first Ripple (drawn as a future day is, the number only: it is not "neither", has
  no dash, opens nothing and breaks no run). Today's number sits in a `fill` pill, white,
  semibold.
- WeekStrip: a title row ("This week", `.headline`; at the trailing end `flame.fill` and "12
  days in a row" in `accent`, `.footnote` semibold), then seven DayCells 5 points apart, then
  one `.footnote` TextSecondary line about today. With a run of 0 the flame and its words are
  left out; one day reads "1 day in a row".
- MonthGrid: the same cells in seven columns under weekday initials (`.caption` semibold,
  TextSecondary), 6 points between rows. A cell with a round opens that day.
- Accessibility: a DayCell reads "Thursday, December 3. Miles posted, you didn't." and so on
  (a future day, or one before the first Ripple, reads its date only); the streak reads "12
  days in a row".
- Used on: 03, 04, 06, 21, 28, 29.

### 9.15 QuestionHeader

- Purpose: the day's question.
- Anatomy: a row with the pack's name as an eyebrow at the leading end and a `.footnote`
  TextSecondary note at the trailing end (the date, or "Pick one"); 6 points below, the
  question in the serif.
- States: panel (on the wash, radius 16, padding 14 by 16 by 16, eyebrow in `onWash`), used
  until both have answered; plain (no panel, eyebrow in `accent`), used once both answers show,
  when the wash moves to the partner's answer. Question size: `.title2` while you still have to
  answer, `.title3` after.
- Accessibility: one header: "Memory lane. Where were you when you first thought this might be
  something serious?" The date is read after it.
- Used on: 07 to 10, 18, 23, 30, 40, 43, 45.

### 9.16 AnswerEditor

- Purpose: where an open answer is written.
- Anatomy: a Card, radius 16, padding 14 by 16, at least 128 tall (four lines); a `TextEditor`
  in the serif body with `lineSpacing(3)`, caret in `accent`. While the editor is empty it
  shows the placeholder "Write your answer" (43) in the same serif body, in TextSecondary
  (5.37:1 on the Card in light, 7.69 in dark), where the first line of text will be.
  `TextEditor` has no placeholder of its own, so this is a `Text` laid over the editor's first
  line, not hit-testable and hidden from VoiceOver; it goes at the first character and comes
  back when the editor is emptied. Under the editor one `.footnote` TextSecondary line: "Only
  you can see this until you both lock in." From 1,800 characters the trailing end of that
  line counts: "1,812 of 2,000".
- Layout rule: the whole screen is a `ScrollView`, so with the keyboard up the question
  scrolls away and the editor and the button stay reachable. The editor grows with its text.
- Accessibility: label "Your answer"; the footnote is its hint.
- Used on: 07, 23, 43. The pick question's optional line (08) is the same card at one line,
  radius 12, under the label "Add a line, if you like". It has no placeholder (the label says
  what it is), may be left empty, and grows as the editor does. It is one line of at
  most 280 characters without line breaks (`Answer.pickLineLimit` in QuestionsCore); the
  counter shows for the last 200 characters before the limit.

### 9.17 AnswerCard

- Purpose: one person's locked answer.
- Anatomy: radius 16, padding 12 by 16 by 16. A header row at least 44 tall: a 28-point
  avatar, the name (`.headline`), a status (`.footnote` TextSecondary), then at the trailing
  end one of: a 16-point `lock.fill` in TextSecondary (locked, waiting), the heart marker, or
  the heart button. Below, the answer in the serif body. For a pick question (45) the chosen
  option comes first in `.headline`, 2 points under the header row, and the optional line 4
  points under it in the serif body. With no line the card ends after the option, with the
  same 16 below. Each card shows what that person picked, also when both picked the same.
- States: yours (Card); your partner's (wash). Statuses: "Locked in at 8:14 AM", then just
  the time once both show. The time follows the rule of 9.13, so an answer locked in on
  another day reads "Sat 9:40 PM" (45). While yours is on its way there is no status and no
  lock: the trailing end holds the neutral chip "Sending…" (40).
- Accessibility: "You, locked in at 8:14 AM" then the answer; "Miles, 12:07 PM" then the
  answer; then the heart. A pick reads the option, then the line: "You, 8:22 AM. A polite
  dragon. It would at least say thank you."
- Used on: 09, 10, 18, 30, 40, 45.

### 9.18 OptionRow

- Purpose: one of two choices (a pick question; Paddle's variant).
- Anatomy: at least 64 tall, radius 14, padding 14 by 16; a 26-point glyph, then the label
  (`.title3` semibold) with an optional `.subheadline` TextSecondary line under it. 10 points
  between rows.
- States: not chosen (Card, `circle` in TextSecondary, no edge, not raised); chosen (wash, a
  2-point `accent` edge inside, `checkmark.circle.fill` in `accent`).
- Accessibility: label is the text; trait `isSelected` when chosen; the pair is one group
  "Pick one".
- Used on: 08, 25.

### 9.19 EarlierRow

- Purpose: a past question in a list.
- Anatomy: at least 60 tall, 11 above and below. A meta line ("Yesterday · Just for fun",
  `.footnote` TextSecondary), the question in `.body` (SF, not the serif: this is a list),
  then AnswerDots and a 16-point `chevron.right` in GlyphQuiet. Hairline between rows, running
  to the trailing edge.
- Accessibility: one button: "Yesterday, Just for fun. Which would be the better pet for the
  two of you? You haven't answered, Miles has."
- Used on: 09, 24, 30.

### 9.20 Paddle: WeekChips, WeekCard, DayRow

- WeekChips: a horizontal `ScrollView` of sixteen chips, 44 x 56, radius 12, 8 apart, 16
  margins, scrolled so the current week is third. The number is `.headline`. Done: wash,
  number in `onWash`, a 12-point `checkmark` in `accent` under it. Current: `fill`, white, "now"
  in `.caption2` medium under it. To come: Card, TextPrimary. A week being looked at that is not
  the current one: its own colours plus a 2-point `accent` ring. Label: "Week 3, current".
- WeekCard: the wash, radius 16, padding 16. "Week 3" (`.title` bold) and "of 16" (`.title3`
  regular, TextSecondary) on one baseline; the dates at the trailing end (`.subheadline`
  TextSecondary; left out when no start date is set, P3). Then a chip with the variant and "1
  of 3 days done". Then a progress bar (below) for the whole program, track Background, and
  under it "7 of 48 sessions done" and "13 weeks to go" at the two ends (`.footnote`
  TextSecondary).
- Progress bar: `ProgressView(value:)` with one custom style, `PondProgressStyle(track:)`,
  used everywhere a bar is drawn (WeekCard, the session header, a total, a run). A capsule 6
  points tall and as wide as its container; the track is FillOnCard on Background or on a
  Card, and Background on a wash; the bar is `accent`, at least 6 wide once the value is above
  zero, and animates over 0.25 s. It keeps `ProgressView`'s accessibility (a value in
  percent); give it a label ("Program", "Day 2", "Assisted Pull Ups").
- DayRow: rows in one Card, at least 60 tall, hairlines inset 52. A 26-point status glyph
  (`checkmark.circle.fill` in `accent`: done; `circle.lefthalf.filled` in `accent`: started;
  `circle` in TextSecondary: not started, the colour every other open circle has), the title
  ("Day 2 · Bench", `.headline`), a line under it (`.subheadline` TextSecondary), a chevron.
  The three states differ in shape, and the line says the state in words. The day to do next
  has no chevron and holds the screen's primary button inside its cell ("Start Day 2" or
  "Continue Day 2"); the cell and the button are one target.
- Used on: 11.

- A day's logged date reads "Today" on that day in every state (in progress or finished) and
  as the short date ("Sun, Dec 20") on any other day.

### 9.21 Paddle: ExerciseCard and its rows

The program has five kinds of exercise (`docs/design/workout/program.json`, 930 across the two
variants): percent of a max (173), sets and reps (465), a total (110), a run (130) and text
(52). Each has one card. Pictures: 12, 19, 27 (percent), 31 (sets and reps, text), 32 (total,
superset, set note), 33 (runs, day note), 34 (keypad).

**ExerciseCard.** A Card, radius 16, no padding at the sides so rows can run edge to edge,
12 points between cards.

- Header (padding 14 by 16 by 10):
  - The name, `.title3` semibold, as the program writes it ("14- 40s" stays "14- 40s"). It
    wraps; it keeps 36 points clear at the trailing end.
  - At the top trailing corner, 4 points in: the exercise menu, `ellipsis` at 22 points in a
    44 x 44 frame, TextPrimary. A stock `Menu`: "Add a set" (not on text or run exercises),
    "Note", "Rename…", "Use original name" (only when renamed), "Remove exercise" (only on one
    you added; Destructive).
  - Then lines in `.footnote` TextSecondary, 3 points apart, in this order, each only when it
    applies:
    1. The plan line. Percent: "50% × 8 · 60% × 6 · 70% × 4 · 6 sets of 75% × 5 · 55% × max".
       Sets and reps: "4 sets of 10"; mixed: "4 sets of 8 · 1 set of 20"; each leg: "3 sets
       of 5 each leg"; a fixed weight: "2 sets of 15 at 2.5 lb". Total: "20 reps in total, in
       as many sets as it takes". Runs have no plan line; the count is in the counter.
    2. What the percent is of: "Percent of your 95 lb max". When the exercise uses a share of
       another lift's max: "Percent of 70% of your 185 lb squat max". Percent of body weight:
       "Percent of your 150 lb body weight". When that max is not set: "Add your bench max to
       see target weights", in `accent`, a button that opens Paddle's settings at that field.
    3. Each cue from the program, one line each, first letter capitalised: "In place of clean
       pulls", "Drive with the hips, arms just guide the bell", "Band or assist machine", "45
       sec recovery".
    4. When renamed: "Was Bench".  When you added it: "Added", or "Added for cleans" when it
       came from the day's swap list.
  - Then lines in `.footnote` with a 14-point glyph in TextSecondary and the text in
    TextPrimary: "Superset with DB Row" (`link`; on the second exercise of the pair too:
    "Superset with DB Incline Bench"), and "Last week 45 × 8 · 55 × 6 · 60 × 5 · 65 × 5"
    (`clock.arrow.circlepath`; "Last week" in TextSecondary; "Last time" when the last log is
    older than last week; left out when there is none).
- Finished: the card collapses to one row, at least 60 tall: `checkmark.circle.fill` (26,
  `accent`), the name (`.headline`), a summary (`.subheadline` TextSecondary: "2 sets · 2.5 lb
  × 15", "10 sets · top set 70 lb × 5", "20 reps in 3 sets", "14 of 14"), `chevron.down` in
  TextSecondary. A tap opens it again. A card collapses when its last set is done and the
  next card becomes the open one.
- The exercise note, when there is one, is the last row of the open card: a hairline, then
  "Note" in TextSecondary and the text, `.subheadline`, padding 10 by 16 by 12. "Note" in the
  menu puts the caret there (a `TextField(axis: .vertical)`).

**Column heads** (`.caption` TextSecondary): Set, Target, the unit ("lb" or "kg"), Reps, and
nothing over the last column. A total has no Target head.

**SetRow.** A grid of 20, flexible, 64, 52 and 64 points with 8 between, 16 leading, 12
trailing, at least 52 tall, a hairline above. Columns: the set number (`.subheadline`
TextSecondary); the target (`.subheadline`, with one `.caption` TextSecondary line under it
when there is a percentage); the weight field; the reps field; the control.

| Kind of set | Target, first line | Under it | Weight field before typing | Reps field before typing |
|---|---|---|---|---|
| Percent of a max | "70 × 5" (the weight rounded to the setting's step) | "75%" | the target weight | the target reps |
| Percent, as many reps as possible | "50 × max" | "55%" | the target weight | "max" |
| Percent of a range | "330–345 × 2" | "90–95%" | the lower weight | the target reps |
| Percent of body weight | "75 × 10" | "50% BW" | the target weight | the target reps |
| Percent, no max set | "75% × 5" | nothing | "–" | the target reps |
| Sets and reps | "10 reps" | nothing | what you lifted last time, else "–" | the target reps |
| Sets and reps, each leg | "5 each leg" | nothing | the same | "5" |
| Sets and reps, to failure or max | "max reps" | nothing | the same | "max" |
| A fixed weight | "2.5 × 15" | nothing | "2.5" | "15" |
| A set in a total | nothing | nothing | "–" | empty |
| A set you added | nothing | nothing | the weight of the set above, else "–" | empty |

- Number field: 44 tall, radius 8, Background, a 1-point FieldLine edge, the number centred in
  `.body`. Before you type it shows the suggestion from the table in TextSecondary; a logged
  value is TextPrimary, semibold. Weight uses `.keyboardType(.decimalPad)`, reps
  `.numberPad`. The field is always drawn, also on finished rows. Marking a set done with the
  fields untouched logs the suggestion; "–" logs no weight and "max" must be replaced by a
  number (the reps field takes the caret).
- The field being typed in has a 2-point `accent` edge and its text is TextPrimary semibold
  (34).
- Control, one per row, 44 tall: done is a 28-point `checkmark.circle.fill` in `accent` (tap
  to undo); the next set is a 64 x 44 `fill` capsule reading "Start", then "Done" while that
  set runs (`.subheadline` semibold, white); every other open row is a 28-point `circle` in
  TextSecondary, which starts that set instead.
- The next set's row is on the wash, edge to edge, and its fields have a 1.5-point `accent`
  edge. The wash is decoration, not the signal: against a Card it is 1.03 to 1.12:1. What marks
  the next set is the `accent` edge of its two fields, the Start capsule, and VoiceOver's
  "Start set 5". Exactly one row in the day is the next set. In a superset the next set
  alternates between the two cards (set 1 of the first, set 1 of the second, set 2 of the
  first), and neither card collapses until both are done.
- A set's note: a `.footnote` TextSecondary line under the row, starting at the Target
  column, inside the same row (32: "Green band from here"). It is added from the row's
  context menu (long press): "Add a note" or "Edit note", and on a set you added "Remove
  set".
- "Add a set" (the menu, or the button in a total) appends a row after the last one, numbered
  on, with the "set you added" suggestions.
- Accessibility: a row is a container: "Set 5, target 70 pounds for 5, 75 percent". Fields:
  "Weight, 70 pounds", "Reps, 5". Control: "Start set 5", "Finish set 5", or "Set 4 done" with
  the action "Undo". The row has the custom actions "Add a note" and, where it applies,
  "Remove set". The menu's label is "Bench, more".

**Total** (32). The header, the heads without Target, and one SetRow per set done plus one
open row; the open row is the next set like any other, with Start and Done, and takes part in
the timer. Under the rows a footer, at least 64 tall, a hairline above, padding 10 by 16:
"14 of 20 reps" (`.headline`, monospaced digits) over the progress bar (track FillOnCard), and
at the trailing end the plain button "Add set" (`plus`, `.body`, `accent`, 44 tall). Finishing
a set that leaves the total short adds the next open row by itself; "Add set" is for going
past the total. The card is done, and collapses, when the sum reaches the target.
Accessibility: the footer reads "14 of 20 reps".

**Run** (33). The header (name, cues) and one counter row, at least 64 tall, a hairline above,
padding 10 by 16: the count (`.title` bold, monospaced digits) and "of 14" (`.subheadline`
TextSecondary) on one baseline, with a 20-point `checkmark.circle.fill` in `accent` after it
once the count has reached the target; under them the progress bar (track FillOnCard); at the
trailing end, 12 from the card's edge, two capsule buttons, 44 tall, FillOnCard with a
22-point TextPrimary glyph: `minus` (52 wide) then `plus` (72 wide), 12 apart. Plus adds one, minus takes one away, never
below zero; the count may pass the target. There are no fields, no Start and no timer: a run
does not start a rest. The card collapses when the count reaches the target; opened again, the
buttons still work. Accessibility: one adjustable element, "14- 40s, 6 of 14", swipe up and
down to change; the two buttons are also reachable as "One more" and "One fewer".

**Text** (31: "Dynamic Warm-Up"). One row and nothing else, the size of a collapsed card: a
26-point `circle` in TextSecondary, the name (`.headline`), "Tap when done" (`.subheadline`
TextSecondary); no chevron, no menu. The whole row is the button. Done: the glyph is
`checkmark.circle.fill` in `accent` and the line reads "Done"; a tap undoes it. It takes no
part in the timer. Accessibility: "Dynamic Warm-Up, not done, button".

**The rest of the session's controls.**

- Add exercise: a plain button "Add exercise" (`plus`, `accent`) after the last card (33),
  and the same item in the bar's `ellipsis.circle` menu. It opens a system sheet, medium
  detent, a `Form` titled "Add exercise" with "Cancel" and "Add": when the program lists
  swaps for the day, a first section "Swaps for today", one row per swap ("DB Shrugs" over "5
  × 12 for cleans", `.footnote` TextSecondary) with a trailing "Add" button; then a section
  "Your own": "Name" (60 characters at most), a `Stepper` "Sets" (3 at first, 1 to 20) and
  "Reps" (free text, "8"). The new card goes after the last card, opens, and carries "Added"
  in its header. Sets and reps you typed make "sets and reps" rows; a swap makes the rows its
  line describes.
- Rename: "Rename…" in the exercise menu opens a system `.alert` with a text field holding
  the current name (60 characters at most): title "Rename Bench", message "The new name shows
  from Week 3 on. History follows the name.", buttons "Cancel" and "Save" (PLAN P5). "Use
  original name" in the menu needs no confirmation.
- Day note: a Card after the last exercise card (33): "Day note" (`.footnote` TextSecondary)
  over a `TextField(axis: .vertical)` with the placeholder "How it went, how you felt"
  (`.body`, TextSecondary), at least two lines tall. "Note for the day" in the bar's menu
  scrolls to it and puts the caret there.
- The keypad (34): `.decimalPad` and `.numberPad` have no return key, so a keyboard toolbar
  (`ToolbarItemGroup(placement: .keyboard)`) carries, at the trailing end, "Done" (`.body`
  semibold, TextPrimary), which commits the field and puts the keypad away; and at the leading
  end, while a set or rest runs, the clock in words ("Rest 0:52 of 2:00", "Set 5 0:42";
  `.body`, monospaced digits, TextPrimary), because the keypad covers the TimerBar. The list
  also has `.scrollDismissesKeyboard(.interactively)`, and tapping Start, Done or another row's
  control commits the field first. With the keypad up the list scrolls so the row being typed
  in sits just above the toolbar.
- Used on: 12, 19, 27, 31 to 34.

### 9.22 Paddle: TimerBar

- Purpose: the running set or the rest, always in reach.
- Anatomy: in `safeAreaInset(edge: .bottom)`; `PaddleFill` to the bottom of the screen, under
  the home indicator; white text; 16 margins. 10 points from its top edge, inside the margins,
  a 4-point capsule track (white at 20%) with a white bar (3.4:1 or more against the track).
  The track is not on the bar's top edge, where a white bar would vanish against a white page.
  Below it, one row at least 64 tall: at the leading end a `.caption` semibold label over the
  time (`.title` bold, monospaced digits) with "of 2:00" (`.subheadline`) after it; in the
  middle, trailing-aligned, a `.caption` label over a `.footnote` semibold line that stays on
  one line and truncates at the tail; at the trailing end a white capsule button, 44 tall, 18
  padding, `.headline`, its label in `PaddleFill`.
- States: rest ("Rest", "0:37 of 2:00", "Next" over "Set 5 · 70 lb × 5", button "Skip", track
  filling); rest before a set in a total ("Next" over "Set 3 · 6 reps to go", 32); rest after
  the day's last set ("Next" over "Day 2 done"); set running ("Bench · set 5", "0:42", "Now"
  over "70 lb × 5", button "Done", the track hidden but its room kept, so the row does not
  jump). Not shown when idle (31, 33).
- Where it shows: on the session (12) and on Paddle's week screen (11) while a set or a rest
  runs, so going back does not lose it; on 11 a tap on the bar outside its button opens the
  session at that set. It does not show on the partner's log, in sheets, in the switcher or
  in another mini app; there the rest's end arrives as the notification of PLAN P8. With the
  keypad up the bar is covered and the keyboard toolbar carries the clock (9.21).
- The first time a rest starts and notifications have not been asked for, the system's
  permission prompt is shown directly (PLAN P8). There is no card first: a timer that has
  just started explains the question, and a second dialog between sets would be in the way.
- The list above scrolls under nothing: the inset moves the content up, so the last row is
  never hidden behind the bar. The screen stays awake while it shows.
- Accessibility: one element with a button: "Rest, 37 seconds of 2 minutes. Next: set 5, 70
  pounds for 5." updating every 10 seconds (`.updatesFrequently`); the button "Skip rest" or
  "Finish set".
- Used on: 12, 19, 27, 32.

### 9.23 Paddle: ReadOnlyCard

The ExerciseCard without the menu, fields or controls, for the partner's log. The header has
the same lines in the same order, each cue on a line of its own ("From floor", 13), with the
partner's name in place of "your" ("Percent of Miles's 185 lb clean max"). Columns: Set (as
wide as its widest label and at least 34 points, so "4–8" and "10–12" fit on one line), Target
(flexible), Logged (as wide as its content, trailing), and a 28-point column for the mark. Rows
40 tall; equal sets in a row of the plan fold into one row ("4–8"); the logged value in `.body`
semibold at the trailing end with a 16-point `checkmark` in `accent`; a set not done shows "–"
in TextSecondary and no mark. A total shows its sets and a last row "14 of 20 reps"; a run
shows one row "6 of 14"; a text exercise shows "Done" or "–". A set's note is a `.footnote`
TextSecondary line under its row; the exercise's note is a last row: "Note" in TextSecondary,
then the text. Used on 13.

### 9.24 SavedLine

A `.footnote` TextSecondary line with a 13-point glyph: `checkmark` "All saved"; `iphone`
"Saved on this phone" while changes wait for a connection; `exclamationmark.circle` "1 change
couldn't be saved" when a write is parked (section 10, "Shell states"). It is left out on a day nothing has been
logged in (31). Used on 11, 12, 19, 27, 32, 33.

### 9.25 Settings rows

`Form` in a sheet with an inline title and a semibold "Done" in `PondAccent`, trailing in the
bar: the words in the accent, as a plain bar button, not the bar's filled confirming-action
capsule, which the build drew mid-grey with white words in light mode, reading as disabled. A mini app's row: a
30-point rounded square (radius 7) in its `fill` with its glyph in white at 19 points; the name
(`.body`) over its line from PLAN's Names table (`.footnote` TextSecondary); a stock `Toggle`.
The home mini app's row has a "Home" chip and its toggle is on and disabled; only the switch
fades, so the label stands beside the `Toggle` and is not its label (a disabled switch dims its
own label). An on switch is Toggle green, set by name (section 2); the home mini app's
disabled switch is that green faded, so it reads as on and as locked. Accessibility: "Ripple,
one photo a day, together. Switch, on." with the actions "Move up" and "Move down" where the
row can move. Used on 14.

Reordering is a mode, not a standing state. The last row of "Mini apps" is the action row
"Change the order" (`PondAccent`). It swaps every mini app's switch for two 44 x 44 arrow
buttons, up and down (section 8, "Move up, move down"); the first row's up arrow and the last
row's down arrow are disabled. A tap moves the row one place at once, for both phones. That
row goes and the footer changes (10, "14 Pond settings"). "Done" in the bar ends the mode and
stays on the sheet; a second "Done" closes it (its accessibility label while reordering is
"Done reordering"). VoiceOver reads each arrow as "Move Ripple up" and the row's label on its
own. The form is never put in the list's edit mode: a list handed an edit mode may write it back
while it draws, and with one the app stopped ("setting value during update") on picture 46, and a
list that is being edited follows none of its links and stock buttons. So every other row is
the stock one at all times and takes a tap anywhere on its full height. If a newer Pond's
arrangement arrives from the other phone meanwhile, the mode ends there: the arrows go and the
locked switches show. Used on 46.

Other rows are the stock ones: a row that pushes has the system chevron (41); a row that acts
is `.body` in `PondAccent` ("Switch person"); a row that removes or leaves is `.body` in
Destructive, alone in its section ("Leave this space on this phone"); icon buttons inside a
row (copy, share) are 44 x 44 in TextPrimary, as InstaDuck's settings draw them today; their
glyph is `.body` and follows the text size up to the first accessibility size and no further,
so it never reaches past its button. An error under a field is the section's footer in
Destructive with `exclamationmark.circle` in the footer's own text style (13 points at the
default size), so glyph and words grow together (the import sheet, 26, has the examples).

### 9.26 System pieces used as they come

`Picker` with `.pickerStyle(.segmented)` (the day picker in 13, the two import ways in 26);
`Picker` with `.pickerStyle(.menu)` (the week in 13); `Menu` (the exercise menu, the session
menu); `.alert` (23, rename, the import's outcome); `.confirmationDialog` (leaving the
space); `SecureField` (26); `Stepper` and `DatePicker` (Paddle's settings, add exercise);
`ShareLink` and a copy button (14, 41, 42); the keyboard and the keypad (34), which are drawn
in the pictures only so the screens are complete.

## 10. The shell

### 01 InstaDuck feed with the Pond button

![01](visual/png/01-feed-pond-button.png)

- Layout: the feed exactly as it is today. In `FeedHeader`, PondButton is added to the right
  of the heart, in a 44 x 44 frame like the heart's, with no gap between the two frames, 6
  points from the trailing edge. The heart moves 44 points left. Nothing else moves.
- The same button sits at the top trailing corner of InstaDuck's Search, Places and Profile
  roots (PLAN E1), in those screens' own headers. 9.1 says where in each and what moves; 44
  shows Profile.
- States: with and without the attention dot. The dot here is orange (Attention); the heart's
  own dot stays red. Two dots can show at once and mean different things: red is a like in
  InstaDuck, orange is another mini app.
- Scrolls: the feed, as today.
- VoiceOver first: what the feed reads first today. The Pond button comes after the heart:
  "Pond, something new, button".

### 02 Switcher, 16 Switcher (dark)

![02](visual/png/02-switcher.png) ![16](visual/png/16-switcher-dark.png)

- Layout: component 9.4. Header: the two avatars, `gearshape`, the filled Pond button. "Juno &
  Miles", "1,747 days together". Tiles in order: InstaDuck (count badge "12", "You were here",
  glance "12 new photos"), Ripple (dot, "Miles posted." / "Your turn."), Deep End ("Both
  answered"), Paddle ("Week 3 · Day 2 next").
- Glance wording is experience 7.1 to 7.3's. One line is new: "Both answered", with no badge,
  once the reveal has been seen ("Both answered. Have a look." with a dot before that).
- States: light, dark; the dot or count on any tile; the ring on whichever mini app you came
  from; a mini app that is off has no tile; a space with no anniversary has no days line and
  its tiles move up (9.4).
- Scrolls: nothing with four tiles. With more than six, the tiles scroll under the header.
- VoiceOver first: "Juno and Miles, 1,747 days together", then the tiles in order, then Pond
  settings, then "Close Pond".

### 14 Pond settings

![14](visual/png/14-pond-settings.png)

*Drawn as it will be after pull request 9. Until then the app shows no second line under the
two names ("You" trails Juno's row instead) and no "Notifications" section: section 14, row
30. Compare a built picture with the words below, not with those two parts of the drawing.*

- A system sheet over the switcher, large detent, opened by the gear. Title "Pond settings",
  "Done".
- Sections, top to bottom:
  - "Juno & Miles": two rows with a 32-point avatar: "Juno" over "You · this iPhone"; "Miles"
    over "1 iPhone" ("2 iPhones"; "Not joined yet" until Miles has a phone in the space). Then
    the row "Switch person" (`PondAccent`), InstaDuck's existing action, moved here. It asks
    first: "Switch who's using this phone?", "Switch" and "Cancel".
    Until the app knows the space's phones (Devices, pull request 9) neither row has a second
    line, so the two match: the name alone, and on your own row "You" as the row's value
    (`.body` TextSecondary, trailing), read "Juno, you".
  - "Mini apps": the four rows of 9.25 with the lines "Your photos" (PLAN's line is "Your
    photos, like a feed"; the short form is used on this row because the "Home" chip shares
    it), "One photo a day, together", "One question a day", "Train together", then the row
    "Change the order" (9.25; left out when there is one mini app). Footer: "Pond always
    opens in InstaDuck. Off hides a mini app for you both and keeps what's in it."
    While reordering (46) the footer reads "Move a mini app up or down with its arrows. The
    order is the same for you both. Tap Done when it's right."

    ![46](visual/png/46-pond-settings-reordering.png)

    *Drawn as after pull request 9, like 14: the lines under the two names and the
    "Notifications" section are not in the app until then. The drawing also has the list's
    drag handles after the switches; the app has the up and down arrows of 9.25 in place of
    the switches, and the footer above. Compare a built picture with the words.*

    When a newer Pond arranged the mini apps in a way this build cannot read, the rows are in
    this build's own order, every switch is disabled, "Change the order" is left out and the
    footer reads "A newer version of Pond arranged these. Update Pond on this phone to change
    them."
  - "Notifications": three switches: "Ripple's daily moment", "Today's question", "When Miles
    posts or answers".
  - "Invite": one row, "Invite code", the code in SF Mono (TextSecondary), a copy button and
    a share button, each 44 x 44, in TextPrimary, as InstaDuck's settings draw them today.
    Footer: "Your partner enters this code in Pond to join your space. Anyone with the code
    can see what's in it, so share it only with them." A copy shows "Copied" in place of
    "Invite code" for a moment.
  - The lower half is picture 41, below.
- Scrolls: the form. The picture is the top of it, cut where the screen ends; the row under
  the home indicator is scrolled content, not a layout to copy.
- VoiceOver first: "Pond settings, heading".

### 41 Pond settings, lower half

![41](visual/png/41-pond-settings-more.png)

- "Settings for each mini app": one row per mini app that has settings, in the couple's order:
  the 30-point glyph square, the name, a chevron. Each pushes that mini app's own settings
  `Form` inside this sheet: the same view the mini app opens from its own gear (experience
  2.2: settings are "listed in Pond Settings and presentable by the mini app itself"). Footer:
  "The same settings each mini app opens from its own screen."
- A mini app that is switched off has no row here: its settings come back with it.
- "This space": "Time zone" with the city as its value, then "Devices" with the number of
  phones as its value, and "Diagnostics". All three push. "Time zone" is the row, the list
  and the footer written under Ripple's settings (section 11); it lives here because every
  mini app's day uses it and Ripple can be switched off. Ripple's settings show it a second
  time, as they do the notification switches. The section's footer is the list's: "Pond's
  days start and end in this time zone, for both of you and in every mini app." A tap on a
  zone chooses it and goes back. The title and the search field stay pinned on the sheet's
  grouped background (the bar is drawn solid, and on systems with a scroll edge effect the list's
  top edge is cut hard): rows scrolled under them never read through.
  When a newer Pond set the zone in a way this build cannot read, the row's value is "Update
  Pond" and the pushed screen lists nothing and has no search: a stock empty state with
  `arrow.down.circle`, "Update Pond", and the reason, "A newer version of Pond set the time
  zone. Update Pond on this phone to see it and to change it." Four hundred rows that cannot
  be chosen read as a broken list.
  - Devices: a `Form`, one section per member headed by the name. A row per phone: a
    22-point `iphone` in TextSecondary, the phone's name (`.body`) over "This iPhone" or "Seen
    today" / "Seen Dec 18" and the build (`.footnote` TextSecondary: "Seen today · build
    412"). A member with no phone has one row, "Not joined yet", in TextSecondary. Footer:
    "Every phone that has joined this space. Swipe a phone you don't know to remove it."
  - Removing a phone. PLAN decides this: D3 brings devices with a `DELETE` route and names
    this list as how an extra phone is noticed, and `docs/RECORDS.md` 4.7 lets either
    member's phone remove any phone of the space. So the list can remove. Every row except
    this phone's has the stock trailing swipe action "Remove" (Destructive; for VoiceOver the
    custom action "Remove"). It asks first with a `.confirmationDialog`: title "Remove
    Miles's iPhone?" (the phone's name), message "It stops syncing with this space at once.
    Nothing it sent is lost. It can join again with the invite code.", "Remove" (destructive)
    and "Cancel". Then the row goes. If the server cannot be reached the row stays and the
    section's footer reads "Couldn't remove it. Try again when this phone is online." in
    Destructive (9.25). This phone's own row has no swipe: this phone leaves with "Leave this
    space on this phone", below.
  - Diagnostics: a `Form` of `LabeledContent` rows (build, server, last sync, waiting
    changes, clock offset, pending notifications), values in `.footnote` SF Mono
    TextSecondary, and a last row "Copy" in `PondAccent`. Changes that could not be saved are
    listed here, one row each (see "Shell states"), under the heading "Couldn't be saved"
    with the footer "These changes are still on this phone. The server did not take them."
    A row names what the change was in (the mini app's name, or "Pond settings") over when
    and why in words: "Dec 20, 2:14 PM · The space is full" ("A newer change replaced it",
    "Needs a newer Pond", "Pond couldn't send it"). The server's own names for the place and
    the reason are only in what "Copy" copies, for whoever is helping. A change to Pond
    settings that lost to a newer one from the other phone is not listed: the phone already
    shows what won.
- A section with one row, "Leave this space on this phone", in Destructive. It keeps the
  confirmation InstaDuck has today: title "Leave this space on this phone?", message "Your
  photos, likes and comments stay safe. You can rejoin with the invite code.", "Leave"
  (destructive) and "Cancel".
- Last, centred, `.footnote` TextSecondary: "Pond 1.0 (412)".

### 44 InstaDuck Profile with the Pond button

![44](visual/png/44-profile-pond-button.png)

Profile exactly as it is today, plus PondButton at the far trailing end of its header; the
`line.3.horizontal` button moves 44 points left (9.1). The picture leaves out the row of
albums to keep the drawing short; the app keeps it. Search and Places follow the same table
and are not drawn.

### 15 Welcome

![15](visual/png/15-welcome.png)

- Layout: the top 404 points are the app icon's scene drawn full width, under the status bar:
  the sky gradient (`#8FEBD6` to `#2FB6C9`), the two ducks facing each other with the orange
  beaks touching, the waterline, the water gradient (`#1590B8` to `#0A4F86`) with three ripple
  lines. It is the artwork of `design/icon/pond-icon.svg`, cropped, as one image asset
  (`WelcomeScene`), the same in light and dark. Below, on Background with 24 margins: "Pond"
  (`.largeTitle` bold) 24 under the scene; the line "One app for the two of you: your photos,
  one photo a day, one question a day, and training." (`.body`). Pinned to the bottom safe
  area: the primary button "Start a space" (`PondFill`), 12 below it the secondary button
  "Join with an invite", 12 below that "Your partner joins with a code you share. No account,
  no password." (`.footnote` TextSecondary, centred).
- Scrolls: nothing; at accessibility sizes the text block scrolls under the scene.
- VoiceOver first: "Pond, heading"; the scene is decorative and hidden.

### Onboarding after Welcome

Not drawn: these are the three screens the app has today (`WelcomeView`, `ChooseMemberView`),
with the same fields and wording, restyled with this file's tokens. All are on Background with
24-point margins and the Pond tint, pushed in one `NavigationStack` from Welcome with the
stock back button.

1. "Start a space" pushes "New space" (the navigation title): a stock `Form` with the fields
   "Name for the two of you", "Your name" and "Your partner's name", each with its existing
   prompt. No album field (PLAN step 8: onboarding without an album; InstaDuck asks for the
   album on its own empty screen). Pinned action: "Create" (`PondFill`), disabled until the
   three fields have text; while it works its label is a `ProgressView` and "Creating…".
2. "Join with an invite" pushes "Join": one field, "Invite code", in SF Mono, no
   autocapitalisation or autocorrection, at least 50 tall on Fill with radius 14. Pinned
   action: "Join". A code that does not work shows the existing sentences under the field in
   Destructive with `exclamationmark.circle` (the style of 9.25).
3. "Who's holding this phone?" (`.title` bold): two OptionRows (9.18), each a 32-point avatar
   and a name, none chosen at first. Pinned action: "Continue", disabled until one is chosen.
   Under it the plain button "Use a different invite code".
4. Pond then opens in InstaDuck. The mark on these screens is the word "Pond" in `.largeTitle`
   bold where the wordmark "InstaDuck" is today.

### Shell states

Things the shell or every mini app can show, with their words. None is drawn except where a
picture is named.

- **Asking for notifications** (43, experience 6.1). The first time Ripple's or Deep End's
  root is opened while the permission has not been asked, an AskCard (9.7a) is the first
  thing under the bar, tinted disc with `bell`: "Get the nudge when it's time?" / in Deep End
  "Pond tells you when today's question is waiting and when Miles answers.", in Ripple "Pond tells
  you when it's time for today's photo and when Miles posts." Buttons "Not now" | "Turn on".
  "Turn on" brings the system prompt; either answer removes the card from both mini apps for
  good. If the system permission is off later, the "Notifications" section of Pond settings
  starts with a row "Notifications are off for Pond" and the button "Open Settings", and its
  three switches are disabled (they keep their stored values). Paddle
  asks at the first rest, with the system prompt alone (9.22).

  ![43](visual/png/43-deepend-ask.png)

- **Your partner has not joined** (42). The space is made with both names, so Miles has a
  name and an avatar from the start; "not joined" means no phone of Miles's is in Devices.
  Until one is:

  ![42](visual/png/42-ripple-solo.png)

  | Where | What it shows |
  |---|---|
  | Ripple's root | Under the first card or the StateHeader, an AskCard with one button, neutral disc with `person.badge.plus`: "Miles hasn't joined yet" / "Ripple shows two photos side by side. Share the invite so Miles can join." / "Share invite" (a `ShareLink` of the invite). The waiting half's second line is "Miles hasn't joined yet." Before the first round: "Today's Ripple hasn't happened yet." / "You'll hear when it's time.", then under "This week" the line "Your photos show here from the first Ripple on." |
  | Deep End's root | The same card with "Deep End shows both answers once you have both answered. Share the invite so Miles can join." Once you have answered, the waiting InfoCard reads "Miles hasn't joined yet" / "Both answers show once Miles answers." |
  | Paddle's week screen | The partner row reads "Miles's log" / "Miles hasn't joined yet", TextSecondary, no chevron, not a button. No card: Paddle works alone |
  | InstaDuck | Nothing new; Profile already has "Share invite" |
  | Tiles | Ripple and Deep End keep their own glance, with "Miles hasn't joined yet" wherever the glance would be "Waiting for Miles". Paddle and InstaDuck are unchanged |
  | Pond settings | Miles's row: "Not joined yet" |

- **A record this build cannot read** (`Record.content == .needsUpdate`). In place of the
  item: a neutral InfoCard with `arrow.down.circle`, "Update Pond to see this" / "It was made
  with a newer version of Pond." In a photo half: the None half with `arrow.down.circle` and
  "Update Pond to see this". In an EarlierRow: that sentence in TextSecondary in place of the
  question. It is never a button.
- **The server no longer accepts this build** (`minBuild`). In the switcher, between the
  header and the tiles, an AskCard with one button, disc in `PondWash` with
  `arrow.down.circle` in `PondAccent`: "Update Pond in TestFlight" / "This version can no
  longer send what you do." / "Open TestFlight". The Pond button shows its attention dot while
  this is so. Mini apps still open and show what is on the phone.
- **A change that keeps failing** (PLAN: "parked and shown"). The mini app keeps the item on
  screen and marks it: in Paddle the SavedLine reads "1 change couldn't be saved"
  (`exclamationmark.circle`); in Ripple and Deep End the "Sending…" chip reads "Not sent"
  with the same glyph, and the line under the header reads "This couldn't be sent. See Pond
  settings, Diagnostics." Diagnostics lists each parked change with its date and what it was
  ("Ripple photo, Dec 20"). Colour: TextSecondary and neutral chips, not Destructive; nothing
  is lost and nothing here is the user's fault.

## 11. Ripple

One canvas, one pair, in every state. The header says the state; the pair shows it.

### Phases

Every phase of experience 7.1, with the words for each part. "Pair" is PhotoPair (9.10), you
on the left. The half names (Call, Sealed, Waiting, None, Photo) are 9.10's.

| Phase | Header | Your half | Miles's half | Under the pair; action | Picture |
|---|---|---|---|---|---|
| `noRoundYet`, a new space | No StateHeader. InfoCard, tinted, `bell`: "Today's Ripple hasn't happened yet." / "You'll both hear at the same time." | No pair | No pair | "This week" (`.headline`) and "Your photos show here from the first Ripple on." (`.subheadline` TextSecondary). No button | 42 (with the not-joined card) |
| Before today's moment, an earlier round exists | The same InfoCard; then "Yesterday" (`.title2` bold) over a line: "Saturday, December 19 · moment at 11:42 AM" | Yesterday's round in its own phase, from the rows below | | As that phase. If yesterday's round is still open and you have not posted: the line is "Still open · moment at 11:42 AM" and the pinned action is "Open camera" over "A late one still counts until today's moment." | 20 |
| `due`, on time | "Time for today's Ripple" / "1:42 left to be on time." (counts down) | Call: "Your photo" / "Not taken yet" | Sealed: "Miles posted" / "22 min ago. Post yours to see it." or Waiting: "Miles hasn't posted yet" / "Miles's photo shows here once it's posted." | WeekStrip: "Today makes 13 if you both post." Pinned: "Open camera" over "On time until 2:19 PM." | 03 |
| `due`, late | "Time for today's Ripple" / "The moment was at 2:14 PM, 23 min ago." | As above | As above | Pinned: "Open camera" over "On time ended at 2:19 PM. A late one still counts." | 03, 28 |
| `sending`, online | "Sending your photo" / "This takes a few seconds." | Photo with the chip "Sending…" | Sealed: "Miles posted" / "Unlocks when yours is delivered." or Waiting, as above | WeekStrip: "Today makes 13 once yours is delivered." No button | 21 |
| `sending`, no connection | "Sending your photo" / "No connection. It goes as soon as this phone is online." | Photo with the chip "Waiting to send" | As above | As above | |
| `waiting` | "Waiting for Miles" / "The moment was at 2:14 PM. You posted at 2:17 PM." | Photo | Waiting | InfoCard, tinted, `bell`. WeekStrip: "Today counts once Miles posts." No button | 04, 29 |
| `together` | "You both posted" / "Sunday, December 20 · moment at 2:14 PM" | Photo | Photo | Notes and the input bar | 05, 17 |
| Closed, only you posted | "Only you posted" / "The moment was at 4:51 PM. The round closed the next day." | Photo | None: `minus`, "No photo from Miles" / "Miles didn't post that day." | "A day counts when you both post." (`.footnote` TextSecondary) | |
| `missed`, Miles posted | "You missed this one" / the same second line | None: "No photo from you" / "You didn't post that day." | Sealed: "Miles posted" / "It stays locked." | "You see a photo only on the days you post too." | 22 |
| `missed`, nobody posted | "Nobody posted" / the same second line | None, as above | None: "No photo from Miles" / "Miles didn't post that day." | Nothing | |

The three closed rows are reached from History (and from "Yesterday" on the root), so they
have the PushedNav bar with the date as title.

### 03 Prompt, 28 Prompt (dark)

![03](visual/png/03-ripple-prompt.png) ![28](visual/png/28-ripple-prompt-dark.png)

- Bar: "Ripple", `calendar`, Pond.
- StateHeader: "Time for today's Ripple" / "The moment was at 2:14 PM, 23 min ago." While you
  can still be on time the second line is "1:42 left to be on time." and counts down.
- PhotoPair, 14 below: Call ("Your photo" / "Not taken yet") and, as your partner has posted,
  Sealed ("Miles posted" / "22 min ago. Post yours to see it."). If your partner has not
  posted: Waiting ("Miles hasn't posted yet" / "Miles's photo shows here once it's posted.").
- HalfCaption: "You", "Miles", no timing yet.
- WeekStrip, 14 below: "This week", "12 days in a row", the seven days with today as "stayed
  locked", and "Today makes 13 if you both post."
- Pinned action: "Open camera" with `camera.fill`; under it "On time ended at 2:19 PM. A late
  one still counts." (while on time: "On time until 2:19 PM.").
- Scrolls: everything between the bar and the pinned action.
- VoiceOver first: "Ripple, heading", then "Time for today's Ripple. The moment was at 2:14
  PM, 23 minutes ago."

### 04 Waiting, 29 Waiting (dark)

![04](visual/png/04-ripple-waiting.png) ![29](visual/png/29-ripple-waiting-dark.png)

This is the other branch of the same round: you posted first, at 2:17 PM.

- StateHeader: "Waiting for Miles" / "The moment was at 2:14 PM. You posted at 2:17 PM."
- PhotoPair: your photo with its inset; Waiting ("Miles hasn't posted yet" / "Miles's photo
  shows here once it's posted.").
- HalfCaption: "You", "On time", "Desk lunch, again"; "Miles", "Not yet".
- InfoCard, tinted, `bell`: "You'll get a notification when Miles posts" / "You don't need to
  keep this open."
- WeekStrip: today as "only you"; "Today counts once Miles posts."
- No button: there is nothing to do.
- Scrolls: everything under the bar.
- VoiceOver first: "Ripple, heading", then "Waiting for Miles. The moment was at 2:14 PM. You
  posted at 2:17 PM."

### 05 Revealed, 17 Revealed (dark)

![05](visual/png/05-ripple-revealed.png) ![17](visual/png/17-ripple-revealed-dark.png)

- StateHeader: "You both posted" / "Sunday, December 20 · moment at 2:14 PM".
- PhotoPair: both photos, each with its inset.
- HalfCaption: "You", the marker "from Miles", "24 min late", "Desk lunch, again"; "Miles",
  the heart button (on), "On time", "Oranges are back".
- Notes, 16 below: "Notes" / "Only the two of you", then the thread.
- NoteInputBar: "Add a note for Miles…".
- States: first look (the reveal of section 7), then as drawn. No notes yet: the header and
  the field only.
- Scrolls: everything under the bar, behind the input bar.
- VoiceOver first: "Ripple, heading", then "You both posted. Sunday, December 20, moment at
  2:14 PM", then your photo, then Miles's.

### 06 History

![06](visual/png/06-ripple-history.png)

- Pushed from the calendar button. Bar: back "Ripple", title "History", trailing `gearshape`
  (Ripple's settings, at the end of this section).
- A Card with three numbers (`.title` bold, monospaced digits) over their labels (`.footnote`
  TextSecondary): `flame.fill` "13" in `accent` over "days in a row"; "31" over "longest run";
  "79" over "both posted".
- "December 2026" (`.title3` semibold) with the previous and next month buttons at the
  trailing end (44 x 44; next is GlyphQuiet and disabled in the current month).
- MonthGrid. Future days are numbers only, and a week of only future days is as tall as its
  numbers. A day neither posted is the outlined cell with a dash, so a gap in the streak can
  be seen.
- A legend (`.footnote` TextSecondary, small swatches): "Both", "Only you", "Stayed locked",
  "Neither". Then "December so far: 17 days together."
- The numbers agree with the other screens: the run is 12 before today's round completes and
  13 after.
- A new space, its first month. Days before the space's first Ripple are not rounds: they
  are drawn as future days are, the number only (9.14), never the outlined "Neither" cell.
  The previous-month button is GlyphQuiet and disabled in the month of the first Ripple, as
  the next-month button is in the current month. The three numbers count what there is ("1",
  "1", "1" after the first day you both posted); while the run is 0 its flame and its "0"
  are TextSecondary, not `accent`. The legend shows as always, and the last line counts the
  same way: "December so far: 1 day together.", and "0 days together." before the first.
- Before the first Ripple at all (`noRoundYet`): the numbers are "0", "0", "0"; the grid is
  the current month with every day a number only; the legend is left out, and the last line
  is the root's own: "Your photos show here from the first Ripple on."
- Scrolls: the whole page; months page with the two buttons.
- VoiceOver first: "History, heading", then "13 days in a row".

### 20 Before today's moment

![20](visual/png/20-ripple-before-moment.png)

- InfoCard, tinted, `bell`, first under the bar: "Today's Ripple hasn't happened yet." /
  "You'll both hear at the same time."
- Then yesterday's round as it stands: "Yesterday" (`.title2` bold) / "Saturday, December 19 ·
  moment at 11:42 AM", its PhotoPair, captions (here a heart you have not given yet: `heart`,
  outlined), its notes and the input bar.
- VoiceOver first: "Ripple, heading", then the card.

### 21 Sending

![21](visual/png/21-ripple-sending.png)

- StateHeader: "Sending your photo" / "This takes a few seconds." With no connection the
  second line is "No connection. It goes as soon as this phone is online." and the chip reads
  "Waiting to send".
- PhotoPair: your photo with the chip "Sending…" in its on-a-photo state (9.8), centred 10
  from the bottom of the half; Sealed ("Miles posted" / "Unlocks when yours is delivered.").
- HalfCaption: yours with its timing and caption; "Miles".
- WeekStrip: "Today makes 13 once yours is delivered."

### 22 A missed day

![22](visual/png/22-ripple-missed.png)

- Pushed from a History cell. Bar: back "History", title the date ("Thu, Dec 3").
- StateHeader: "You missed this one" / "The moment was at 4:51 PM. The round closed the next
  day."
- PhotoPair: None ("No photo from you" / "You didn't post that day.") and Sealed ("Miles
  posted" / "It stays locked.").
- Under the captions: "You see a photo only on the days you post too." (`.footnote`
  TextSecondary).
- The two other closed rounds ("Only you posted", "Nobody posted") use the same layout with
  the words of the Phases table.

### Camera and review: 35 to 39

A full-screen cover over Ripple's root (`.fullScreenCover`), driven by `CaptureFlow`: back
photo, front photo, review.

**The cover is always dark.** Set `.preferredColorScheme(.dark)` on the cover's content (or
`.environment(\.colorScheme, .dark)` plus a light status bar), whatever the phone's
appearance, so every token resolves to its dark value on black. The light values do not work
here: light RippleAccent on black is 3.83:1 and light TextSecondary is 3.3:1. With the dark
values every pair passes (`contrast.mjs`, "camera cover": white on black 21, TextSecondary on
black 9.5 and on Fill 6.3, white on RippleFill 4.86, RippleFill against black 4.3).

Shared by all five pictures: black to every edge; under the status bar a 44-point bar with a
44 x 44 `xmark` (24 points, white) 6 from the leading edge, and centred in it the timing in
`.subheadline` semibold, white: "1:42 left to be on time" counting down, then "23 min late",
"2 h late". `xmark` closes the cover and keeps the step, so opening the camera again returns to
the same step (a taken pair comes back in review).

![35](visual/png/35-ripple-camera.png) ![36](visual/png/36-ripple-camera-now-you.png)

- 35 Viewfinder, back camera. The live picture is 3:4 at full width (393 x 524), its top
  edge at the bottom of the bar, aspect fill. 14 below it one centred `.footnote`
  TextSecondary line: "What's in front of you first. Then the front camera." The shutter is a
  72-point ring (4-point white stroke) with a 58-point white disc inside, centred, its lower
  edge 24 above the bottom safe area. There is no flip control, no flash control and no
  zoom: the order is fixed (back, then front) and v1 takes both with the plain wide camera.
- 36 "Now you". After the back photo the viewfinder shows the front camera at once. The back
  photo sits at the viewfinder's top leading corner, 16 in: 112 x 150, radius 20, a 3-point
  white edge. "Now you" is `.title` bold, white, on a capsule of black at 55% (18 at the
  sides, 6 above, 8 below), centred across the viewfinder with its lower edge 16 above the
  viewfinder's lower edge. At the default text size the capsule is 48 tall, so its top is 460
  below the viewfinder's top. It sits low so that it does not cover a face, which a front
  camera held at arm's length puts in the upper two thirds; at larger text sizes it grows
  upward from the same lower edge. The capsule keeps the words at 4.7:1 or more over any
  picture. The line
  under the viewfinder reads "The front photo takes itself." The shutter is at 35% opacity and
  does nothing. After one second the photo is taken and review opens.

![37](visual/png/37-ripple-review.png) ![38](visual/png/38-ripple-review-keyboard.png)

- 37 Review. The back photo fills the viewfinder's place (393 x 524, top at the bar's bottom);
  the front photo is the inset at the top leading corner, 16 in, 112 x 150, radius 20, 3-point
  white edge. A tap on the inset swaps the two, as in PhotoPair. 12 below the photo, 16
  margins: the caption field, one line, 44 tall, radius 12, on Fill, `.body`, the placeholder
  "Add a caption" in TextSecondary, caret in RippleAccent; the return key puts the keyboard
  away. 10 below it, side by side and 10 apart, both 50 tall with radius 14: "Retake"
  (secondary: Fill, TextPrimary) and "Post" (primary: RippleFill, white). Their widths are in
  the ratio 1 to 1.6 and together fill the row less the 10-point gap: 135 and 216 points on
  this 393-point screen. The ratio is the rule, not the points. "Retake" drops both photos and
  returns to 35. "Post" closes the cover at once; the root then shows `sending` (21).
- 38 With the keyboard. The field and the two buttons keep their sizes and order and ride up
  so the buttons' lower edge is 12 above the keyboard. The photo scales down, aspect fit,
  into the room left between the bar and 12 above the field, centred, with 14-point corners
  (214 x 285 on this phone); the inset scales with it. Dragging down on the photo, or the
  return key, puts the keyboard away. Nothing scrolls.

![39](visual/png/39-ripple-camera-denied.png)

- 39 No camera permission. Shown in place of the viewfinder when the permission is denied or
  restricted. Centred as a block, its top 189 below the bar: a 64-point Fill disc with a
  30-point `camera` in TextSecondary; 16 below, "Ripple needs the camera" (`.title2` bold,
  white); 6 below, "Pond can't use the camera yet. Turn it on in Settings, then come back."
  (`.body` TextSecondary, centred, 32 margins). Pinned: the primary button "Open Settings"
  (RippleFill), 16 margins, 8 above the bottom safe area. The first time, the system's own
  permission prompt comes before any of this.
- Scrolls: nothing on any camera screen. One Dynamic Type size up the bar's line and the hint
  grow; the viewfinder stays 3:4 and the shutter keeps its place.
- VoiceOver first: "Close", then the timing, then "Take photo" (the shutter). "Now you" is
  spoken as an announcement. In review: "Your photo, back camera", "Swap front and back",
  "Caption", "Retake", "Post".

### Ripple's settings

Not drawn. A stock `Form` (9.25, 9.26) with the title "Ripple settings". Opened from the gear
on History (06) it is a sheet with a bold "Done" in RippleAccent; pushed from Pond settings
(41) it has the back button and no "Done". It is one view either way. Every change is saved
as it is made; there is no "Save". Top to bottom:

| Section header | Row label | Control | Value as shown | Section footer |
|---|---|---|---|---|
| "Daily moment" | "Earliest" | A compact `DatePicker`, hour and minute | "10:00 AM" at first (PLAN E4) | |
| | "Latest" | The same. Its range runs from one hour after "Earliest" to 11:59 PM; "Earliest"'s range runs from 12:00 AM to one hour before "Latest". Neither picker moves the other: a time that would bring them within an hour cannot be chosen | "9:00 PM" at first | "Each day Pond picks one surprise minute between these two times and tells you both at the same moment. This is shared: a change here is a change for Miles too." |
| "Time zone" | "Time zone" | The same row, the same stored value and the same pushed list as "Time zone" in Pond settings (41). A row with a chevron that pushes a searchable list of cities (`List` with `.searchable`), the zones the system knows (`TimeZone.knownTimeZoneIdentifiers`), sorted by city name, the search matching city or zone name; each row is the city over the zone's name and offset (`.footnote` TextSecondary), the chosen one with a `checkmark` in `accent` | The city in TextSecondary before the chevron: "Los Angeles" | "Pond's days start and end in this time zone, for both of you and in every mini app." |
| "Notifications" | "Ripple's daily moment" | Stock `Toggle` | On at first | |
| | "When Miles posts or answers" | Stock `Toggle` | On at first | "The same switches as in Pond settings. The first also covers the reminder two hours after the moment. The second also covers Deep End." |

- Times use the phone's 12 or 24 hour setting in the picker; everywhere else in Ripple they
  are written with AM or PM (principle 6).
- The two switches are the ones in Pond settings (14), the same stored values shown in a
  second place, not new ones. While the system permission is off, the "Notifications" section
  starts with the row "Notifications are off for Pond" and the button "Open Settings", as in
  Pond settings, and the two switches are disabled.
- Either of you can change the window and the time zone; they are one record for the space.
- Accessibility: stock. Each picker reads its label and value: "Earliest, 10:00 AM".

## 12. Deep End

### 07 Question

![07](visual/png/07-deepend-question.png)

- Bar: "Deep End", `clock.arrow.circlepath`, Pond.
- QuestionHeader, panel, 8 below the bar: "Memory lane", "Sunday, December 20", the question in
  `.title2` serif.
- AnswerEditor, 12 below, with its footnote.
- "Lock in answer" with `lock.fill`, full width, 12 above the keyboard; when the keyboard is
  down it is the pinned action (as in 23). Disabled until there is one character.
- When your partner has already answered: the chip "Miles has answered" (tinted, `lock.fill`)
  between the question and the editor, as in 08.
- Scrolls: the question and the editor, in one `ScrollView`; the button does not.
- VoiceOver first: "Deep End, heading", then the question.

### Before the first question (a new space)

Not drawn. PLAN E3 has the phones choose the day's question: the first phone to open a day
pins it and the other phone gets the same one. So a new space has its first question as soon
as either of you opens Deep End, at any hour. Nothing waits for a time of day: the time in
Deep End's settings is when the notification comes (PLAN E4), not when a question unlocks.
The first day of a new space is therefore 07 as drawn, with no "Earlier" under it.

The root is without a question only when QuestionsCore has none to give: for the moment it
takes to read the day's records after a launch, or when no pack that is switched on exists
in this build. Being offline is not such a case. PLAN E3 has each phone choose the question
itself, so an offline phone shows the question its own picker gives, with the editor, as 07.
What "Lock in answer" does before the day's question is confirmed with the server is the
model's rule (QuestionsCore pins the question first and sends the answer after it); the
screen shows that wait as "Sending…" (40). If the pinned question turns out to be another
one than this phone showed, the root shows the pinned one and keeps the written text in the
editor. Top to bottom, for the case without a question:

- Bar: "Deep End", `clock.arrow.circlepath`, Pond, as always.
- The notification AskCard (43), first, if the ask has not been answered yet.
- In place of the QuestionHeader and the editor, 8 below the bar or 12 below the card above:
  an InfoCard, neutral, `hourglass`: "Getting today's question" / "One moment." When no pack that is switched on exists in this build: "No question today" /
  "Turn on a pack in Deep End's settings, or update Pond." Grey and no lock: nothing is hidden, it is only not here yet.
- The not-joined AskCard ("Shell states"), 10 below, while Miles has not joined.
- "Earlier" and its rows only when there is an earlier day. A new space has none, and the
  heading is left out with them.
- No editor, no button, no pinned action.
- VoiceOver first: "Deep End, heading", then the card.

### 08 Pick

![08](visual/png/08-deepend-pick.png)

Drawn on yesterday's question, opened from Earlier, which is why it has a back button.

- Bar: back "Deep End", title "Yesterday".
- QuestionHeader, panel: "Just for fun", "Pick one", the question.
- Chip, 12 below: "Miles has answered" (shown only once Miles has).
- Two OptionRows, 12 below: "A polite dragon" (chosen), "A rude unicorn".
- 20 below: "Add a line, if you like" (`.footnote` TextSecondary) over a one-line editor
  card.
- Pinned action: "Lock in answer"; under it, when your partner has answered, "Both answers
  show as soon as you lock in. You can't change yours afterwards."; otherwise "You can't
  change it afterwards."
- Scrolls: everything above the pinned action.
- VoiceOver first: "Yesterday, heading", then the question.

### 23 Lock in, confirm

![23](visual/png/23-deepend-lock-confirm.png)

The system `.alert`: title "Lock it in?", message "You can't change it afterwards.", buttons
"Cancel" and "Lock in" (the default). Asked every time the button is tapped.

### 09 Waiting, 30 Waiting (dark)

![09](visual/png/09-deepend-waiting.png) ![30](visual/png/30-deepend-waiting-dark.png)

- QuestionHeader, panel, question in `.title3` serif.
- AnswerCard, yours: "You", "Locked in at 8:14 AM", `lock.fill`, your answer. While it is on
  its way the card is as in 40.
- InfoCard, neutral, `hourglass`, 10 below: "Miles hasn't answered yet" / "Both answers show
  once Miles answers." Grey, with no lock: there is nothing behind it.
- "Earlier" (`.title3` semibold), 22 below, then the two most recent EarlierRows.
- Scrolls: everything under the bar.
- VoiceOver first: "Deep End, heading", then the question, then "You, locked in at 8:14 AM".

### 40 Sending

![40](visual/png/40-deepend-sending.png)

Drawn on yesterday's pick question, the moment after 08's "Lock in": your answer is on its
way and Miles's is already there.

- QuestionHeader, panel, question in `.title3` serif.
- AnswerCard, yours, 12 below: "You", no status, the neutral chip "Sending…" at the trailing
  end. A pick shows the chosen option in `.headline` and the added line under it in the
  serif; an open answer shows its text.
- 10 below, what is known about Miles:
  - Miles has answered: InfoCard, sealed (9.7): `lock.fill`, "Miles has answered" / "Unlocks
    when yours is delivered."
  - Miles has not: InfoCard, neutral, `hourglass`: "Miles hasn't answered yet" / "Both
    answers show once Miles answers." (as 09).
- 10 below: "This takes a few seconds. Your answer is locked in and can't be changed."
  (`.footnote` TextSecondary). With no connection: "No connection. It goes as soon as this
  phone is online. Your answer is locked in and can't be changed.", and the chip reads
  "Waiting to send".
- When the answer is accepted the screen becomes 09 or, if Miles's came back in the same
  reply, the first look of 10.
- No button and no editor: there is nothing to do.
- VoiceOver first: the question, then "You, sending. A polite dragon. It would at least say
  thank you.", then the card about Miles.

Deep End's phases in one place: `unanswered` is 07 (open) or 08 (pick), with the chip when
Miles has answered; `sending` is 40; `waiting` is 09; `revealed` is 10 (open) or 45 (pick).
No question on this phone yet is "Before the first question", above. A past day you never
answered opens as `unanswered` and can still be answered (08 is such a day).

### 10 Revealed, 18 Revealed (dark)

![10](visual/png/10-deepend-revealed.png) ![18](visual/png/18-deepend-revealed-dark.png)

- QuestionHeader, plain, 10 below the bar.
- AnswerCard, yours (Card): "You", "8:14 AM", the marker "from Miles".
- AnswerCard, your partner's (wash), 10 below: "Miles", "12:07 PM", the heart button.
  The wash is the cue for whose words these are: grey is yours, the tint is theirs.
- Notes, 16 below: "Talk about it" / "Only the two of you", the thread.
- NoteInputBar.
- States: first look (the turn-over of section 7), then as drawn.
- Scrolls: everything under the bar, behind the input bar.
- VoiceOver first: "Deep End, heading", then the question, then your answer, then Miles's.

### 45 A pick question, revealed

![45](visual/png/45-deepend-pick-revealed.png)

Yesterday's pick question after 08 and 40: both have locked in. It is 10 with pick answers,
on a pushed screen because the day was opened from Earlier.

- Bar: back "Deep End", title "Yesterday".
- QuestionHeader, plain, 10 below the bar: "Just for fun", the date, the question in `.title3`
  serif. "Pick one" is gone from the trailing end; the date is back.
- AnswerCard, yours (Card), 12 below: "You", "8:22 AM", the marker "from Miles"; the option
  "A polite dragon" in `.headline`; under it the added line in the serif body.
- AnswerCard, your partner's (wash), 10 below: "Miles", "Sat 9:40 PM" (locked in yesterday,
  9.13's rule), the heart button (off here); the option "A rude unicorn" and no line, so the
  card ends after the option.
- The two options are not drawn again as rows: after the reveal there is nothing to pick.
- Notes, 16 below: "Talk about it" / "Only the two of you", the thread. NoteInputBar.
- States: first look (the turn-over of section 7), then as drawn; both picked the same option
  (both cards show it; nothing else changes).
- Scrolls: everything under the bar, behind the input bar.
- VoiceOver first: "Yesterday, heading", then the question, then "You, 8:22 AM. A polite
  dragon. It would at least say thank you.", then "Miles, Saturday, 9:40 PM. A rude unicorn."

### 24 Earlier questions

![24](visual/png/24-deepend-history.png)

Pushed from the history button. Bar: back "Deep End", title "Earlier questions", trailing
`gearshape` (Deep End's settings, below). EarlierRows, newest first; the meta line is
"Today", "Yesterday", a weekday within the last week, then "Tue, Dec 15", each followed by
the pack's name. A row opens that day in whatever state it is in. Scrolls: the list; the
picture is cut where the screen ends, so the row under the home indicator is scrolled
content. In a new space the list has today's row alone, or, before this phone has a question,
no rows and one centred line 24 below the bar: "No earlier questions yet." (`.subheadline`
TextSecondary).

### Deep End's settings

Not drawn. A stock `Form` (9.25, 9.26) with the title "Deep End settings", opened and closed
as Ripple's: a sheet with "Done" in DeepEndAccent from the gear on 24, or pushed from Pond
settings (41). Every change is saved as it is made. Three sections, top to bottom:

| Section header | Rows | Control | Section footer |
|---|---|---|---|
| "Today's question" | One row, "Notification time", value "8:00 AM" at first (PLAN E4) | A compact `DatePicker`, hour and minute | "Pond tells you both at this time that the day's question is waiting. This is shared: a change here is a change for Miles too. To turn the notification off, use Pond settings." |
| "Packs" | The seven packs that are on at first, in the file's order | A stock `Toggle` per row, on | "Questions come from the packs that are on. This is shared: a change here is a change for Miles too. A change counts from the next question, and the questions you have had stay in Earlier questions." |
| "More packs" | The two packs that are off at first | A stock `Toggle` per row, off | "Off until one of you turns them on." |

A pack row is three lines and a switch. The title is `.body`; under it the pack's own line in
`.footnote` TextSecondary, wrapping to two lines at most; under that the count, `.footnote`
TextSecondary with monospaced digits: "23 of 44 asked". Title and line are read from the
bundled file (`questions.v1.json`, `title` and `blurb`), never typed into the view. The nine
packs (PLAN D5 and Q2):

| Section | Id | Title | Line | Questions | At first |
|---|---|---|---|---|---|
| "Packs" | `warmup` | Warm-ups | Quick, light questions for busy days. | 42 | on |
| | `memory` | Memory lane | Where you each came from and how the two of you began. | 44 | on |
| | `dreams` | Dreams and plans | The future you are building, from next year to old age. | 42 | on |
| | `daily` | Day to day | How the two of you run ordinary life together. | 41 | on |
| | `deep` | The deep end | Bigger questions about fears, family and what you each need. | 43 | on |
| | `thanks` | Thank you notes | Notice the good things and say them out loud. | 43 | on |
| | `play` | Just for fun | Silly hypotheticals made to get a laugh. | 47 | on |
| "More packs" | `forever` | Rings and forever | For the engaged and newly married: the wedding, the families, the first year. | 43 | off |
| | `spark` | Spark | Flirting, dates and what makes each of you feel wanted. | 42 | off |

- The count is how many of the pack's questions this couple has had: "0 of 43 asked" before
  any, and it stays "44 of 44 asked" once a pack has gone all the way round (PLAN Q3: the
  oldest come round again; nothing on screen marks a second time round).
- The two packs that are off at first (PLAN Q2) differ from the others in three ways only:
  their own section, its footer, and the switch starting off. No badge, no "new" mark, and no
  confirmation when one is turned on; a pack's own line says what it is. Once on, a pack
  stays in "More packs": rows do not move between sections.
- The last pack that is on. One pack is always on, counting both sections. When exactly one
  is on, its switch is on and disabled, as the home mini app's is in 9.25, and the "Packs"
  footer gains a last sentence: "One pack always stays on." Turning a second pack on enables
  it again.
- Nothing here shows a question's kind or depth. PLAN Q1's picks and Q3's first fourteen
  days are rules for choosing a question, not settings.
- Accessibility: a pack row is one element with the switch's trait: "Memory lane. Where you
  each came from and how the two of you began. 23 of 44 asked. Switch, on." The disabled one
  reads "dimmed" as the system says it.

## 13. Paddle

### 25 Pick your program (first run)

![25](visual/png/25-paddle-variant.png)

- Bar: "Paddle", Pond; no action until a program is picked.
- StateHeader: "Pick your program" / "16 weeks, 3 days a week. Miles picks separately."
- Two OptionRows: "Full" / "The program as written."; "Scaled" / "Kettlebell swings and hip
  thrusts in place of cleans, assisted pull ups, nothing above 85%."
- Plain button: "Import from Sprint Lift Log".
- Pinned action: "Start Week 1"; under it "You can change this in Paddle's settings."

### 26 Import a log

![26](visual/png/26-paddle-import.png)

A system sheet (PLAN E6). "Cancel", title "Import a log", "Import" (bold, `PaddleAccent`,
disabled until the form is complete).

- A segmented picker: "Passphrase" | "Paste backup".
- "Sprint Lift Log passphrase": a `SecureField`. Footer: "The phone fetches the log from the
  web app once. The passphrase is not kept." (With "Paste backup": a section "Backup" with a
  `TextEditor` of six lines and a "Paste" button.)
- "Whose log is this?": "Full" and "Scaled", one ticked. Footer: "The log doesn't say whose it
  is. Pick the program it was logged on."
- "What comes over": one row, "Every logged day" / "Days already on this phone are kept as
  they are." Footer: "If a set doesn't fit the program, the import stops, says which day, and
  changes nothing."
- While it runs: "Import" is replaced by a `ProgressView` spinner, "Cancel" stays, the form is
  disabled, and the first section's footer reads "Fetching the log…" and then "Checking 41
  days…".
- It worked: a system `.alert`, title "Log imported", message "41 days came over. Days already
  on this phone were kept.", button "OK", which closes the sheet onto the week screen.
- It did not, and the form stays as it was, with the reason as the first section's footer in
  Destructive with `exclamationmark.circle` (9.25):
  - wrong passphrase: "That passphrase didn't open a log. Check it and try again."
  - no connection: "No connection. Try again when this phone is online, or paste a backup."
  - a pasted backup that is not one: "This isn't a Sprint Lift Log backup."
- A day does not fit the program: a system `.alert`, title "Nothing was imported", message
  "Week 6, Day 2 has a set that isn't in the Scaled program. If this log was kept on Full,
  pick Full and import again.", button "OK". The sheet stays open.

### 11 Week

![11](visual/png/11-paddle-week.png)

- Bar: "Paddle", `gearshape`, Pond.
- WeekChips, 6 below the bar.
- WeekCard, 12 below: "Week 3 of 16", "Dec 14 – 20", "Scaled", "1 of 3 days done", "7 of 48
  sessions done", "13 weeks to go".
- "This week" (`.headline`), 18 below, then the Card of three DayRows: "Day 1 · Squats" /
  "Thu, Dec 17 · 7 of 7 exercises"; "Day 2 · Bench" / "Today · 1 of 9 exercises · 4 sets
  logged" with the button "Continue Day 2"; "Day 3 · Deadlift, Front Squat" / "10 exercises ·
  not started".
- 12 below, a Card with one row: a 36-point avatar, "Miles's log" / "Full · Day 1 done
  Friday", a chevron. It pushes 13. When Miles trained today the second line is "Miles lifted
  today". When Miles has not picked a program: "No program picked yet", TextSecondary, no
  chevron, not a button. When Miles has not joined: "Miles hasn't joined yet", the same way.
- SavedLine, centred, 12 below.
- Another week. Tapping a week chip shows that week in the same layout: the chip gets the
  2-point `accent` ring (9.20), the WeekCard reads "Week 5 of 16" with that week's dates and
  days done, and the DayRows are that week's. Every row has a chevron and pushes its session
  (31); no row holds the primary button. Under the day card, in place of nothing: the plain
  button "Back to Week 3". The partner row and the SavedLine stay.
- No start date (PLAN P3): the dates at the WeekCard's trailing end are left out and nothing
  else changes. The date is set in Paddle's settings.
- Program finished: every chip is done; the WeekCard shows Week 16 with a full bar, "48 of 48
  sessions done" and, at the trailing end, "Finished"; every DayRow has its checkmark and a
  chevron; no primary button. Above "This week", an InfoCard, tinted, `checkmark`: "Program
  finished" / "All 48 sessions are logged. Every day can still be opened."
- A set or a rest is running: the TimerBar shows here too (9.22).
- Scrolls: everything under the bar; the chips also scroll sideways.
- VoiceOver first: "Paddle, heading", then "Week 3 of 16, December 14 to 20".

### 12 Session, 19 Session (dark), 27 A set running

![12](visual/png/12-paddle-session.png) ![19](visual/png/19-paddle-session-dark.png) ![27](visual/png/27-paddle-set-running.png)

- Bar: back "Week 3", title "Day 2", trailing `ellipsis.circle` (a menu: "Add exercise", "Note
  for the day").
- Header, 6 below: the day's name "Bench" (`.title2` bold) with the SavedLine at the trailing
  end; "Week 3 · Sun, Dec 20 · 1 of 9 exercises" (`.subheadline` TextSecondary); the progress
  bar (exercises done out of the day's, track FillOnCard).
- The date in that line. A day has a date only once something is logged in it
  (`workout/SPEC.md`, "Session date": empty until the first set is started or ticked, a run
  is counted or a text exercise is done; then it is that day). So the middle part is: the
  logged date when there is one ("Sun, Dec 20"); otherwise, with a start date set (PLAN P3),
  the week's dates ("Dec 28 – Jan 3", 31); otherwise nothing, and the line is "Week 5 · 0 of
  8 exercises". A date for one planned day is never shown: the program has weeks, not dates.
  The DayRow on 11 follows the same rule ("10 exercises · not started" has no date).
- One card per exercise (9.21), 12 apart: finished ones collapsed ("3 way shoulder series" /
  "2 sets · 2.5 lb × 15"), the current one open: "Bench", the menu, the plan line "50% × 8 ·
  60% × 6 · 70% × 4 · 6 sets of 75% × 5 · 55% × max", "Percent of your 95 lb max", the last
  week line, the column heads and ten SetRows (50 × 8, 55 × 6, 65 × 4, six of 70 × 5, and
  50 × max): four done, set 5 next, five to come. Seven fit on the screen above the bar; the
  rest scroll.
- TimerBar: rest in 12 and 19, a running set in 27 (set 5's control reads "Done").
- The day is done when its last exercise is. Every card is collapsed, the header reads "9 of
  9 exercises" over a full bar, and the TimerBar counts the last rest with "Next" over "Day 2
  done" and "Skip", then goes. There is no closing card, sheet or button, and the screen does
  not leave by itself. The day note, "Add exercise" and the SavedLine stay at the end of the
  list; a card can be opened again and a tick undone, which makes the day "8 of 9" again.
  Back on the week screen (11) the day's row has its checkmark, the line "Sun, Dec 20 · 9 of
  9 exercises" and a chevron, and the primary button is in the next day's cell ("Start Day
  3"). A week whose three days are done has no primary button.
- Scrolls: the header and the cards, above the bar. Nothing is pinned at the top but the
  navigation bar.
- VoiceOver first: "Day 2, heading", then "Bench. Week 3, Sunday, December 20, 1 of 9
  exercises."

### 31 A day not started, 32 A total, 33 Runs and the day note

![31](visual/png/31-paddle-session-fresh.png) ![32](visual/png/32-paddle-session-total.png) ![33](visual/png/33-paddle-session-runs.png)

- 31 is Week 5, Day 1, opened ahead from the week screen: back "Week 5", no SavedLine, the bar
  at zero, no TimerBar. Nothing is logged, so the header shows the week's dates, "Week 5 · Dec
  28 – Jan 3 · 0 of 8 exercises", not a day's. "Dynamic Warm-Up" is a text exercise: one row,
  "Tap when done". "Hip Thrusts" is sets and reps with no percentage: "4 sets of 10", the cue
  "In place of clean pulls", last week's line, four rows with the target "10 reps" and last
  week's weights as suggestions; set 1 is the next set. "KB Swings" has two cues and no earlier
  log, so its weight fields show "–".
- 32 is Day 2 later on. "Bench" has collapsed ("10 sets · top set 70 lb × 5"). "Assisted Pull
  Ups" is a total: two sets done (8 and 6, the second with a set note), the open row next,
  the footer "14 of 20 reps" with its bar and "Add set". "DB Incline Bench" shows "5 sets of
  6", the cue "Heavier" and "Superset with DB Row". The TimerBar is resting: "Next" over "Set
  3 · 6 reps to go".
- 33 is the end of the day, scrolled down: a collapsed card, two runs ("2 x 10 seconds Arm
  Action Drill" at 2 of 2 with its checkmark; "14- 40s" at 6 of 14 with the cue "45 sec
  recovery"), the day note with its placeholder, "Add exercise", the SavedLine. No TimerBar:
  runs are counted, not timed.
- Scrolls: as 12.

### 34 Typing a weight

![34](visual/png/34-paddle-keypad.png)

Set 5's weight field has the caret: a 2-point `accent` edge and the typed "72.5". The list has
scrolled so that row sits above the keypad. The keyboard toolbar shows "Rest 0:52 of 2:00" at
its leading end and "Done" at its trailing end (9.21); the TimerBar is under the keypad.

### 13 Partner's log

![13](visual/png/13-paddle-partner.png)

- Bar: back "Paddle", title "Miles's log".
- A row: a 36-point avatar, "Miles" (`.headline`) over "Full · Day 1 done Friday"; at its
  trailing end the week, a `Picker` in the menu style showing "Week 3" with
  `chevron.up.chevron.down` (`.body`, `accent`, 44 tall), listing "Week 1" to "Week 16". It
  opens on the week Miles is in. Changing it keeps the chosen day.
- A wash card with `eye`: "You can look, not change. Only Miles logs here."
- A segmented picker: "Day 1" | "Day 2" | "Day 3".
- "Fri, Dec 18 · 7 of 7 exercises · 58 min" (`.footnote` TextSecondary).
- ReadOnlyCards. There is no field, no Start and no timer bar on this screen.
- A day with nothing logged: the meta line reads "Day 2 · not started" and the cards show the
  plan with "–" in the Logged column. A day partly logged: "Day 2 · 3 of 9 exercises".
- Miles has no program yet: this screen is not reachable (the row on 11 is not a button).
- Scrolls: everything under the bar. The picture is cut where the screen ends, in the middle
  of a card: the row under the home indicator is scrolled content.
- VoiceOver first: "Miles's log, heading", then "Miles, Week 3", then the read-only notice.

Paddle's settings are a `Form` in a sheet, built like 14, and are not drawn. Sections:
"Program" (a `Picker` "Variant": Full, Scaled; "Start date": "Not set" until chosen, then a
compact `DatePicker`, with a "Clear" button; footer "With a start date, each week shows its
dates."), "Maxes" (one decimal field per lift: Clean, Clean pull, Squat, Bench, Deadlift; and
"Body weight"), "Weights" ("Unit": lb, kg; "Round to": 1, 2.5, 5, 10), "Rest" ("Rest
between sets": 1:00, 1:30, 2:00, 3:00, 4:00), and "Your log" ("Import from Sprint Lift Log",
"Export CSV"). There is no switch for the notification at the end of a rest: PLAN P8 gives
it none, so it follows the system's permission for Pond and is turned off in iOS Settings.

## 14. Where this differs from the plan or the experience document

Nothing here changes what the app does. These are the places where the look needed a choice
the documents do not make, or words they do not have.

| # | Here | The documents | Why |
|---|---|---|---|
| 1 | Paddle's root is the week (three day rows); a day pushes its session | experience 7.3 puts the day picker and the exercise cards on the root | The set table needs the whole width and the timer bar; the week view answers "what is next" in one look |
| 2 | Paddle's bar has one action, the gear; the partner's log is a row on the week screen | experience 7.3: a partner button and a gear in the bar | One action per bar (principle 4) |
| 3 | Ripple's and Deep End's settings open from a gear on their History screens | experience 7.1 and 7.2 list Settings as a screen without saying where it opens from | The same rule |
| 4 | A plan line is weight first: "50% × 8" | experience 7.3's example is reps first: "5 × 50%" | It sat next to "185×5" in the same card, the other way round |
| 5 | You heart only your partner's photo or answer; on yours there is a "from Miles" marker | experience 7.1, 7.2: "a heart on each" | A heart on your own item had no meaning; the record is unchanged (an owned note with `heart`) |
| 6 | The sealed half is a tinted panel with a lock, not a blurred picture | experience 7.1: "a blurred, locked tile" | The phone does not have the photo before you post; the first look still sharpens out of a blur |
| 7 | "On time" is a line of text that counts down | experience 7.1: a ring | One fewer custom drawing; the call rings already mark the half |
| 8 | Tiles are 174 x 158 with 22-point corners | experience 2.3: square, 28-point corners | Square tiles pushed the way back off a 852-point screen |
| 9 | The attention dot is orange | experience 2.3 gives it no colour; InstaDuck's heart dot is red | Two dots can sit side by side in the feed and must not mean the same |
| 10 | InstaDuck's line in Pond settings is "Your photos" | PLAN, Names: "Your photos, like a feed" | The "Home" chip shares the row and the full line wraps to two |
| 11 | New wording: "You both posted", "Sending your photo", "You missed this one", "Only you posted", "Nobody posted", "Pick your program", "Both answered", "Today makes 13 if you both post.", "Today counts once Miles posts.", "On time ended at 2:19 PM. A late one still counts.", the read-only notice, the import sheet's footers and outcomes, the Scaled description, "You were here", the camera's lines, "Waiting to send", "Not sent", the not-joined card, the update card's second lines, "Tap when done", "14 of 20 reps", "Add set", "Program finished" | Not in the documents | The states needed a name; all follow the documents' voice |
| 12 | Each mini app's settings are reachable two ways: from the mini app (its gear) and from Pond settings, "Settings for each mini app" (41) | experience 2.2: "listed in Pond Settings and presentable by the mini app itself" | This is the document's rule; the first round of this file had only the gear |
| 13 | No string uses a pronoun for your partner (principle 6) | experience 7.1 and 7.2 have "Iris posted her Ripple." and "See what she said." in notification text | The app does not know anyone's pronoun. The notification strings need the same pass before they ship |
| 14 | Paddle's green moved to a leaf green (hue 101) | The first round of this file used hue 135 | It sat 41 degrees from Ripple's teal and the two washes were nearly the same colour |
| 15 | The camera cover is always dark and has no flip, flash or zoom control | experience 7.1 does not say | Black around a viewfinder is what a camera looks like; the order of the two photos is fixed |
| 16 | In Deep End's `sending`, the card about your partner has a lock only when an answer is there; otherwise it is the grey "hasn't answered yet" card | experience 7.2: "a locked card for the partner" | Principle 3: a lock is drawn only where there is something behind it |
| 17 | A rename applies from this week on and has one "Save" | The web app (`workout/SPEC.md`) offers "this day" and "this week on" | PLAN P5 stores renames as (from week, name); there is no single-day rename to store |
| 18 | Paddle asks for notifications with the system prompt alone, at the first rest | experience 6.1 describes an in-context ask for Ripple and Deep End; PLAN P8 adds the third moment without saying how | A card would not be seen in a scrolled set table, and two dialogs between sets is one too many |
| 19 | The TimerBar also shows on Paddle's week screen while a timer runs | experience 7.3 puts it on the day | Going back must not lose the clock |
| 20 | A destructive row is `#D70015` / `#FF6961`, not the stock red | InstaDuck uses the stock destructive role | The stock red is 3.55:1 on white |
| 21 | While your partner has not joined, Ripple and Deep End show a card with "Share invite" and say "Miles hasn't joined yet" where they would say "Waiting for Miles" | The documents do not describe a space only one person has joined | The wait must not look like Miles ignoring you. Whether rounds and questions should start at all before both have joined is an open question |
| 22 | "Switch person" and "Leave this space on this phone" are rows in Pond settings; invite buttons stay TextPrimary | lean: the You, invite and leave sections move to Pond settings | They are moved as they look today |
| 23 | A phone can be removed in Devices, with a swipe and a confirmation | PLAN D3 has the `DELETE` route and calls the list the way an extra phone is noticed; it draws no screen | The route is there to be used. The words are new |
| 24 | Deep End has no opening time. A new space has a question at once, the time in its settings is labelled "Notification time", and the notification card says the question "is waiting" where the second round said it "opens" | experience 7.2: the server opens each day's question at an hour | PLAN E3 (the phones pin the question) and E4 (one notification at the couple's chosen time) |
| 25 | The switcher's days line is counted from the anniversary the space already has and is left out when there is none | experience 2.3: "from the anniversary", with nothing for a space without one | A new space has no anniversary and onboarding does not ask for one |
| 26 | Ripple's "Earliest" and "Latest" are always at least one hour apart, inside one day, and neither picker moves the other | The documents give the window no rule | An empty or reversed window has no minute to pick |
| 27 | Ripple's settings show two of Pond settings' three notification switches again; the reminder goes with "Ripple's daily moment"; Paddle's rest notification has no switch | experience 7.1: "the notification switches", unnamed. PLAN P8 names no switch | No switch is invented here |
| 28 | More new wording: "Write your answer", "Getting today's question", "No question today", "No earlier questions yet.", the Devices swipe and its confirmation, and every label and footer of Ripple's and Deep End's settings; in Pond settings the invite's footer, "Switch who's using this phone?", "Change the order" and the footer while reordering, the two "newer version of Pond" lines, the time zone's footer, and Diagnostics' "Couldn't be saved" with its footer and its four reasons | Not in the documents | As row 11 |
| 29 | The mini apps are reordered in a mode: "Change the order" brings the arrows out and "Done" puts them away (9.25, 46). The handles this row first named were replaced by the arrows of row 33 | The first round of this file kept the form in edit mode for good, with a handle on every row at rest | A list that is being edited follows none of its links and stock buttons, so every other row of the sheet had to be rebuilt as a plain button, 22 to 30 points tall to the touch, and whether those answer at all inside an edited list could not be shown before release. At rest the rows are now the stock ones |
| 30 | Until Devices arrive (pull request 9), the two people's rows in Pond settings are the name alone, with "You" as the value of your own | 14: "You · this iPhone" over one row and "1 iPhone" over the other | The app does not know the partner's phones yet; one row with a second line and one without read as unfinished |
| 31 | "Done" in a sheet's bar is semibold, in PondAccent, as a plain bar button | The first round of this file said bold; the next one left it to the bar's confirming action | The system draws its confirming action semibold, but on the current build in a grey capsule that reads as disabled in light mode |
| 32 | The photo feed names Google Photos in plain words where it asks for an album link and where it says why a link did not work | The rule that Pond shows no third-party trademark | The feature is "paste a link from that service": without the name nobody can tell which link is meant. The name is text only: no logo, no colours, no artwork, and nowhere outside the feed's album screens |
| 33 | While reordering, each mini app's switch gives way to an up and a down arrow; the list is never in edit mode and has no drag handles (9.25, 46) | 46 draws the list's own handles after the switches, and row 29 put the form in edit mode | The edit mode handed to the list stopped the app while picture 46 was drawn ("setting value during update"). Plain buttons that act from a tap cannot write while the form draws, and they work the same for touch and VoiceOver |
| 34 | A time zone a newer Pond set shows the reason alone, with no list and no search (41) | The second round listed every zone, disabled | Four hundred rows that cannot be chosen read as a broken list |

Open questions are in the pull request that added this file.

## 15. A fifth mini app

1. Build the root with `MiniAppBar` (title, at most one action, the Pond button) on
   Background. Put settings behind that action or behind a gear one level down. Pushed screens
   use the stock navigation bar and no Pond button.
2. Pick a glyph: one SF Symbol, outline, that is not one of the four in use.
3. Pick a tint and add its four colours to `Tokens.swift` in light and dark:
   - Choose a hue at least 30 degrees from the other mini apps' (Ripple 176, Deep End 246,
     Paddle 101), and not orange (Attention) or red (Like). Pond's own blue (203) is not a
     tile; stay 20 degrees from it. Hue alone is not enough: run
     `node visual/deutan.mjs '<your fill>' '<a neighbour's fill>'` for each neighbour. It
     prints the colour difference for full colour vision and after a deutan (red-green)
     simulation; keep the simulated number at 25 or more between two fills (today's lowest is
     42).
   - Light: `fill` and `accent` are one colour dark enough for white text (4.5:1 or more).
     `wash` is the same hue, very light (luminance of 0.80 or more), so TextSecondary still
     reads on it. `onWash` is a darker step of the hue (7:1 on the wash).
   - Dark: `accent` is the hue lightened until it reads on `#1C1C1E` (7:1). `fill` is a step
     between, still carrying white text (4.5:1) and standing 3:1 off the wash. `wash` is the
     hue at very low lightness. `onWash` is a pale step.
   - Add the name to `APPS` in `visual/contrast.mjs`, add the eight values to `pond.css`, and
     run it. It must print 0 fail.
   - A set that passes, free to take: plum. Light `#9A2F74`, `#9A2F74`, `#F8E6F1`, `#6B1F50`;
     dark `#F09BD0`, `#B03E88`, `#2B0F23`, `#FAD3EA` (accent, fill, wash, onWash).
4. Give the switcher a glance of at most two short lines and say when the tile has a badge. A
   badge means "your move", never "something happened".
5. Use the components as they are:
   - a question to the user that belongs on the page: AskCard;
   - a state to name: StateHeader;
   - the one thing to do: a primary button, pinned if the page scrolls;
   - something from your partner, or today's item: a card on the wash;
   - nothing there yet: a Card or an InfoCard in grey, with `hourglass`, and no lock;
   - something hidden until you act: the wash with `lock.fill` and a line saying what unlocks
     it;
   - a choice of two or three: OptionRows; settings: a `Form` in a sheet;
   - talk between the two: Notes and NoteInputBar;
   - who did what: Avatar, AnswerDots, the Heart rules of 9.12.
6. Type: SF Pro text styles. Do not use the serif; it belongs to Deep End's questions and
   answers.
7. Colour: your tint, the neutrals, Like and Attention. No second accent, no gradient outside
   Welcome and InstaDuck's story rings.
8. Words follow principle 6: your partner by name, no pronouns, AM or PM on every clock time.
9. Say what the root shows before your partner has joined (the "Shell states" table) and in
   a new space with nothing in it yet.
10. Add the snapshot cases for every state in light, one in dark, and one at one Dynamic Type
    size up, and draw the screens in `visual/` first if the layout is new.
