import SwiftUI
import UIKit

// Every colour, distance and timing of docs/design/visual.md, sections 2 to 7, by name.
//
// A view names a token (`PondColor.fill`, `tint.wash`, `PondSpacing.l`). No view holds a hex
// value, an RGB literal, or black or white at some opacity: `scripts/test_tokens.py` reads
// this file against the page's tables and fails on a colour written anywhere else in the
// shell, the shared components or a new mini app. Like and Link stay in `Theme`, as the page
// says; they use the same two-value colour as the tokens here.

extension Color {
    /// One colour with its light and its dark value, each as 0xRRGGBB. Only this file and
    /// `Theme.swift` call it: everything else uses the names below.
    init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(rgb: dark, alpha: darkAlpha)
                : UIColor(rgb: light, alpha: lightAlpha)
        })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// The shared colours of section 2. Where the page names a system colour, the token is that
/// system colour, so it follows the system wherever the system changes it.
enum PondColor {
    /// The canvas of every root and pushed screen.
    static let background = Color(.systemBackground)
    /// Cards on the canvas; a neutral photo half.
    static let card = Color(.secondarySystemBackground)
    /// Settings sheets only. A `Form` draws it by itself; the name is for a view that must match one.
    static let groupedBackground = Color(.systemGroupedBackground)
    /// Rows in a settings sheet.
    static let groupedCard = Color(.secondarySystemGroupedBackground)
    /// Secondary button, neutral chip, the InstaDuck tile.
    static let fill = Color(light: 0xEEEEF0, dark: 0x2C2C2E)
    /// Discs and tracks drawn on a Card; the empty half of a day thumbnail.
    static let fillOnCard = Color(light: 0xE4E4E9, dark: 0x3A3A3C)
    /// Hairlines, the note field's edge.
    static let separator = Color(.separator)
    /// The 1-point edge of a number field: 3:1 on its card.
    static let fieldLine = Color(light: 0x86868B, dark: 0x7C7C80)
    static let textPrimary = Color.primary
    /// Secondary text and quiet glyphs. Not `.secondary`: that is about 3.3:1 on a Card.
    static let textSecondary = Color(light: 0x636366, dark: 0xAEAEB2)
    /// Disclosure chevrons, a disabled send button. Never text, never the only mark of a state.
    static let glyphQuiet = Color(.systemGray2)
    /// The track of a switch that is on: the stock green, named, because a switch in a sheet
    /// with an accent of its own was drawn grey when left untinted.
    static let toggleOn = Color(light: 0x34C759, dark: 0x30D158)
    /// The label of a row or button that removes or leaves. The stock red is 3.55:1 on white.
    static let destructive = Color(light: 0xD70015, dark: 0xFF6961)
    /// "Something is waiting for you": the Pond button's dot and the badges on tiles. Never a
    /// mini app's tint.
    static let attention = Color(light: 0xC8430D, dark: 0xFF8D52)
    /// The count inside a badge.
    static let onAttention = Color(light: 0xFFFFFF, dark: 0x2A0F00)
    /// Behind the scaled-back mini app in the switcher.
    static let switcherBackdrop = Color(light: 0xD9D9DE, dark: 0x1C1C1E)

    // The fixed colours the page names: the same in light and dark unless it says otherwise.

    /// Text and glyphs on a tint's `fill`.
    static let onFill = Color(light: 0xFFFFFF, dark: 0xFFFFFF)
    /// A chip over a photo: Background at 92%, with no material, so its label stays 17:1.
    static let chipOnPhoto = Color(light: 0xFFFFFF, dark: 0x000000, lightAlpha: 0.92, darkAlpha: 0.92)
    /// The wide shadow under a tile in light. Dark has none: surfaces are told apart by colour.
    static let tileShadowWide = Color(light: 0x000000, dark: 0x000000, lightAlpha: 0.08, darkAlpha: 0)
    /// The tight shadow under a tile in light.
    static let tileShadowTight = Color(light: 0x000000, dark: 0x000000, lightAlpha: 0.04, darkAlpha: 0)
    /// The shadow of the selfie inset on a photo, and of the camera's inset.
    static let insetShadow = Color(light: 0x000000, dark: 0x000000, lightAlpha: 0.25, darkAlpha: 0.25)
    /// The edge of those insets.
    static let insetEdge = Color(light: 0xFFFFFF, dark: 0xFFFFFF)
    /// The capsule behind "Now you" on Ripple's camera.
    static let cameraCapsule = Color(light: 0x000000, dark: 0x000000, lightAlpha: 0.55, darkAlpha: 0.55)
    /// The track of Paddle's timer bar, on `PaddleFill`.
    static let timerTrack = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.2, darkAlpha: 0.2)
}

/// A mini app's colour: four roles with fixed jobs (section 3), and what sits on the fill.
/// A component reads it from the environment (`\.pondTint`) and never names a mini app.
struct PondTint: Equatable, Sendable {
    /// Tinted text and glyphs on Background, Card or the wash; plain buttons.
    let accent: Color
    /// The background of a filled thing that carries `onFill`: the primary button, a tile's disc.
    let fill: Color
    /// A quiet surface: the tile, the partner's answer.
    let wash: Color
    /// The mini app's name and the eyebrow when they sit on the wash.
    let onWash: Color
    /// Text and glyphs on the fill. White for every tint with a colour; the photo feed's fill
    /// is TextPrimary, which turns white in dark, so there it is Background.
    let onFill: Color

    init(accent: Color, fill: Color, wash: Color, onWash: Color, onFill: Color = PondColor.onFill) {
        self.accent = accent
        self.fill = fill
        self.wash = wash
        self.onWash = onWash
        self.onFill = onFill
    }

    /// The shell itself: Welcome, onboarding and the controls of Pond settings. Never a tile.
    static let pond = PondTint(
        accent: Color(light: 0x0A5C90, dark: 0x74BEEF),
        fill: Color(light: 0x0A5C90, dark: 0x1273AE),
        wash: Color(light: 0xDFEDF6, dark: 0x0C263B),
        onWash: Color(light: 0x083F66, dark: 0xC4E3FA)
    )

    /// Ripple (`daily`).
    static let ripple = PondTint(
        accent: Color(light: 0x07766F, dark: 0x4FD3C9),
        fill: Color(light: 0x07766F, dark: 0x097F78),
        wash: Color(light: 0xDCF1EE, dark: 0x0A2A27),
        onWash: Color(light: 0x06504B, dark: 0xB5ECE6)
    )

    /// Deep End (`questions`).
    static let deepEnd = PondTint(
        accent: Color(light: 0x5448C8, dark: 0xA9A2FF),
        fill: Color(light: 0x5448C8, dark: 0x675BDB),
        wash: Color(light: 0xECEAFB, dark: 0x201B49),
        onWash: Color(light: 0x332A8C, dark: 0xD7D3FF)
    )

    /// Paddle (`lift`).
    static let paddle = PondTint(
        accent: Color(light: 0x3B7420, dark: 0x9AD46A),
        fill: Color(light: 0x3B7420, dark: 0x3F7F22),
        wash: Color(light: 0xE8F3D8, dark: 0x172B0B),
        onWash: Color(light: 0x2A5514, dark: 0xCFEDB3)
    )

    /// No colour: black ink on the neutral Fill, and the reverse in dark.
    static let neutral = PondTint(
        accent: PondColor.textPrimary,
        fill: PondColor.textPrimary,
        wash: PondColor.fill,
        onWash: PondColor.textPrimary,
        onFill: PondColor.background
    )

    /// InstaDuck (`instaduck`) has no colour of its own.
    static let instaDuck = neutral

    /// The shopping list of the extension guide (`grocery`): the plum the page keeps free for
    /// a fifth mini app. Debug builds only, as the list is.
    static let grocery = PondTint(
        accent: Color(light: 0x9A2F74, dark: 0xF09BD0),
        fill: Color(light: 0x9A2F74, dark: 0xB03E88),
        wash: Color(light: 0xF8E6F1, dark: 0x2B0F23),
        onWash: Color(light: 0x6B1F50, dark: 0xFAD3EA)
    )
}

private struct PondTintKey: EnvironmentKey {
    static let defaultValue = PondTint.pond
}

extension EnvironmentValues {
    /// The tint of the mini app a view belongs to. Pond's own blue outside every mini app.
    var pondTint: PondTint {
        get { self[PondTintKey.self] }
        set { self[PondTintKey.self] = newValue }
    }
}

extension View {
    /// Gives everything inside the tint's four roles.
    func pondTint(_ tint: PondTint) -> some View {
        environment(\.pondTint, tint)
    }
}

/// The 4-point grid of section 5.
enum PondSpacing {
    /// Between the two photos of a pair; between a title and its subtitle.
    static let hair: CGFloat = 2
    /// Icon to its label in a meta line.
    static let xs: CGFloat = 4
    /// Between a heading and its content; between chips.
    static let s: CGFloat = 8
    /// Between cards; icon to text in a row; the tile grid's gap.
    static let m: CGFloat = 12
    /// Screen margin; card padding.
    static let l: CGFloat = 16
    /// Welcome's margin; before a new section.
    static let xl: CGFloat = 24
}

/// Corner radii. Every rounded rectangle is drawn `.continuous`.
enum PondRadius {
    /// Switcher tiles.
    static let tile: CGFloat = 22
    /// Cards, the question panel, answer cards.
    static let card: CGFloat = 16
    /// Primary and secondary buttons, option rows.
    static let button: CGFloat = 14
    /// Week chips, the selfie inset.
    static let small: CGFloat = 12
    /// Number fields, day thumbnails.
    static let field: CGFloat = 8
    /// The glyph square of a settings row.
    static let settingsGlyph: CGFloat = 7
    /// The scaled-back mini app in the switcher.
    static let app: CGFloat = 44
}

/// Sizes the page writes out. A control or glyph with a written size keeps it at every text size.
enum PondMetrics {
    /// The least a control measures each way.
    static let touch: CGFloat = 44
    /// A root's bar under the status bar.
    static let bar: CGFloat = 44
    /// From a bar's last button to the screen's edge.
    static let barTrailing: CGFloat = 6
    /// A glyph in a bar button.
    static let barGlyph: CGFloat = 24
    static let hairline: CGFloat = 0.5
    /// The Pond mark in its button.
    static let pondMark: CGFloat = 26
}

/// The switcher's veil (section 6): Background at 94% over a blur of the mini app behind,
/// solid down to a little below the tiles and clear a little further down.
enum PondVeil {
    static let opacity: Double = 0.94
    /// How far below the last row of tiles the veil stays solid.
    static let solidBelowTiles: CGFloat = 60
    /// Over how many points it then clears.
    static let fade: CGFloat = 50
}

/// The timings of section 7. Each has its Reduce Motion form.
enum PondMotion {
    /// Opening and closing the switcher, and a chosen mini app coming forward.
    static let switcher = Animation.spring(response: 0.32, dampingFraction: 0.86)
    /// What Reduce Motion gets in place of a move or a scale, and the veil leaving for a tile.
    static let crossFade = Animation.easeInOut(duration: 0.2)
    /// How far back the mini app sits while the switcher is open.
    static let switcherScale: CGFloat = 0.92
    /// How far the switcher's header and tiles rise as they fade in.
    static let switcherRise: CGFloat = 12
    static let attentionDot = Animation.spring(response: 0.3, dampingFraction: 0.6)
    static let attentionDotReduced = Animation.easeInOut(duration: 0.15)
    /// An option's background and ring changing.
    static let option = Animation.easeOut(duration: 0.15)
    /// A note's row fading in; Ripple's "Sending…" chip.
    static let fadeIn = Animation.easeInOut(duration: 0.2)
    /// Deep End's editor turning into the answer card.
    static let lockIn = Animation.easeInOut(duration: 0.25)
    /// Paddle's timer bar sliding in and out.
    static let timerBar = Animation.spring(response: 0.35, dampingFraction: 0.9)
    /// Ripple's call rings: one breath, there and back.
    static let callBreath: TimeInterval = 2.4
    /// Deep End's waiting disc: one pulse, there and back.
    static let waitingPulse: TimeInterval = 1.6
    /// Ripple's first look: the photo sharpening out of its blur.
    static let reveal: TimeInterval = 0.6
    /// Deep End's first look: one card turning over, and how long the second waits.
    static let cardTurn: TimeInterval = 0.5
    static let cardTurnDelay: TimeInterval = 0.15

    /// The switcher's animation for this reader.
    static func switcher(reduceMotion: Bool) -> Animation {
        reduceMotion ? crossFade : switcher
    }
}

extension View {
    /// A tile's two shadows in light. Both are clear in dark. The page gives each blur the way
    /// a browser counts it, which is twice what SwiftUI calls the radius.
    func tileShadow() -> some View {
        shadow(color: PondColor.tileShadowWide, radius: 10, x: 0, y: 6)
            .shadow(color: PondColor.tileShadowTight, radius: 1, x: 0, y: 1)
    }

    /// The shadow of the selfie inset and of the camera's inset.
    func insetShadow() -> some View {
        shadow(color: PondColor.insetShadow, radius: 4, x: 0, y: 2)
    }
}
