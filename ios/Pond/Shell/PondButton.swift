import PondCore
import SwiftUI

/// The one way out of a mini app: opens the switcher from any root screen.
///
/// A mini app puts it at the trailing end of the bar of each of its root screens and nowhere
/// else: never on a pushed screen, a sheet or a cover. It shows a dot when something waits in
/// a mini app that is not on screen.
struct PondButton: View {
    /// Where the button sits.
    enum Placement {
        /// In a bar, in a 44 x 44 frame like the bar's other buttons.
        case bar
        /// Floating over content, in a material capsule of its own (the map's header).
        case capsule
    }

    var placement: Placement = .bar
    /// Read as an optional so that a view drawn before the shell is in its environment (a
    /// sheet's first pass, a preview) shows a quiet button and does not stop the app.
    @Environment(ShellModel.self) private var shell: ShellModel?

    var body: some View {
        PondMarkButton(state: shell?.wantsAttention == true ? .attention : .resting, placement: placement) {
            shell?.openSwitcher()
        }
    }
}

/// The button's face and behaviour without the shell behind it: what `PondButton` draws, and
/// what the switcher's own header draws in the same place while it is open.
struct PondMarkButton: View {
    enum Face {
        case resting
        /// Something waits in another mini app.
        case attention
        /// The switcher is open; a tap closes it.
        case open
    }

    let state: Face
    var placement: PondButton.Placement = .bar
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The dot's centre measured from the mark's own centre. In a 44-point frame that puts it
    /// 11 points in from the trailing edge and 12 down from the top, on the mark's rim.
    private static let dotOffset = CGSize(width: 11, height: -10)

    var body: some View {
        Button {
            Haptics.soft()
            action()
        } label: {
            PondMark(isFilled: state == .open)
                .frame(width: PondMetrics.pondMark, height: PondMetrics.pondMark)
                .overlay {
                    if state == .attention {
                        AttentionDot()
                            .offset(Self.dotOffset)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? PondMotion.attentionDotReduced : PondMotion.attentionDot, value: state)
                .foregroundStyle(PondColor.textPrimary)
                .modifier(PondButtonFrame(placement: placement))
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel(state == .open ? "Close Pond" : "Pond")
        .accessibilityValue(state == .attention ? "Something new" : "")
        .accessibilityHint(state == .open ? "" : "Shows your mini apps")
        .accessibilityIdentifier("pond.switcher")
    }
}

/// The frame around the mark: the bar's 44-point square, or a capsule that floats over a map.
private struct PondButtonFrame: ViewModifier {
    let placement: PondButton.Placement

    func body(content: Content) -> some View {
        switch placement {
        case .bar:
            content
                .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                .contentShape(Rectangle())
        case .capsule:
            // The capsule is as tall as the map's other controls; the tap target is a full 44.
            content
                .frame(width: 46, height: 36)
                .background(.regularMaterial, in: Capsule())
                .frame(height: PondMetrics.touch)
                .contentShape(Rectangle())
        }
    }
}

/// "Something is waiting": a 10-point dot in Attention with a ring of the canvas around it,
/// so it reads against the mark it sits on. It differs from the photo feed's heart dot in
/// size, place, the glyph under it and what VoiceOver says, not only in colour.
struct AttentionDot: View {
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(PondColor.attention)
            .frame(width: size, height: size)
            .padding(1.5)
            .background(PondColor.background, in: Circle())
            .accessibilityHidden(true)
    }
}
