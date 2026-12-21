import SwiftUI

// The three buttons of docs/design/visual.md, 9.6, as button styles, and the bar that pins
// the one main action to the bottom of a screen. The colours come from the tint in the
// environment, so the same style is teal in Ripple and violet in Deep End.

/// The one filled button of a screen. Disabled, it is neutral grey with a readable label, not
/// the tint at half strength.
struct PondPrimaryButtonStyle: ButtonStyle {
    @Environment(\.pondTint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .pondButtonShape(
                ink: isEnabled ? tint.onFill : PondColor.textSecondary,
                surface: isEnabled ? tint.fill : PondColor.fill,
                isPressed: configuration.isPressed
            )
    }
}

/// The same shape on the neutral Fill: "Join with an invite", "Retake".
struct PondSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .pondButtonShape(
                ink: isEnabled ? PondColor.textPrimary : PondColor.textSecondary,
                surface: PondColor.fill,
                isPressed: configuration.isPressed
            )
    }
}

/// Words alone, in the tint's accent: "Import from Sprint Lift Log".
struct PondPlainButtonStyle: ButtonStyle {
    @Environment(\.pondTint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? tint.accent : PondColor.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, PondSpacing.m)
            .frame(minHeight: PondMetrics.touch)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension ButtonStyle where Self == PondPrimaryButtonStyle {
    static var pondPrimary: PondPrimaryButtonStyle { PondPrimaryButtonStyle() }
}

extension ButtonStyle where Self == PondSecondaryButtonStyle {
    static var pondSecondary: PondSecondaryButtonStyle { PondSecondaryButtonStyle() }
}

extension ButtonStyle where Self == PondPlainButtonStyle {
    static var pondPlain: PondPlainButtonStyle { PondPlainButtonStyle() }
}

private extension View {
    /// Full width, at least 50 tall, 14-point corners. The height is a minimum so a label
    /// that wraps at a large text size is not cut.
    func pondButtonShape(ink: Color, surface: Color, isPressed: Bool) -> some View {
        font(.headline)
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(surface, in: RoundedRectangle(cornerRadius: PondRadius.button, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: PondRadius.button, style: .continuous))
            .opacity(isPressed ? 0.7 : 1)
    }
}

extension View {
    /// Pins a screen's main action to its bottom edge, on the canvas and without a hairline,
    /// with an optional quiet line under it. The line is read after the button.
    ///
    /// A screen with more than one thing to pin (Welcome's two buttons) puts them all in
    /// `action` and says how far apart they sit; `margin` is the screen's own side margin.
    func pinnedAction<Action: View>(
        footnote: String? = nil, margin: CGFloat = PondSpacing.l, spacing: CGFloat = PondSpacing.s,
        @ViewBuilder _ action: () -> Action
    ) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: spacing) {
                action()
                if let footnote {
                    Text(footnote)
                        .font(.footnote)
                        .foregroundStyle(PondColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, PondSpacing.m)
            .padding(.horizontal, margin)
            .padding(.bottom, PondSpacing.s)
            .frame(maxWidth: .infinity)
            .background(PondColor.background)
        }
    }
}

/// A filled button's label: the words, or a spinner beside what is happening while it works.
struct WorkingLabel: View {
    let title: String
    let working: String
    let isWorking: Bool

    var body: some View {
        if isWorking {
            HStack(spacing: PondSpacing.s) {
                ProgressView()
                Text(working)
            }
        } else {
            Text(title)
        }
    }
}
