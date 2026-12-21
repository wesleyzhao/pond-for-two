import SwiftUI

/// The filled blue button used for the one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(.white)
            .padding(.vertical, 13)
            .padding(.horizontal, 18)
            .background(Theme.link.opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The gray button used for secondary actions such as "Edit profile".
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaledFont(size: 14, weight: .semibold)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground).opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 9))
    }
}

/// A button that dims when pressed and otherwise leaves its label alone.
struct PlainPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// The app's own text sizes, made to follow the reader's text size setting.
enum TextSize {
    /// How far the app's own layouts follow the setting. Past this, a line that has to stay
    /// on one row beside a photo has no room left. System lists and forms are not held back.
    static let limit = DynamicTypeSize.accessibility1

    /// `size` as it should measure at `setting`: unchanged at the default setting, larger or
    /// smaller at the others by as much as the system's own text of that size, and no larger
    /// than at `limit`.
    @MainActor
    static func scaled(_ size: CGFloat, at setting: DynamicTypeSize, upTo limit: DynamicTypeSize = TextSize.limit) -> CGFloat {
        // The metrics round to whole pixels, which would move 11.5 at the default setting.
        guard setting != .large else { return size }
        let category = UIContentSizeCategory(min(setting, limit))
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        return UIFontMetrics(forTextStyle: style(for: size)).scaledValue(for: size, compatibleWith: traits)
    }

    /// The system text style nearest to `size`. Small styles stop shrinking sooner and grow
    /// by more, so a caption stays readable at the small settings.
    private static func style(for size: CGFloat) -> UIFont.TextStyle {
        switch size {
        case ..<11.5: return .caption2
        case ..<12.5: return .caption1
        case ..<14: return .footnote
        case ..<15.5: return .subheadline
        case ..<16.5: return .callout
        case ..<19: return .body
        case ..<21: return .title3
        default: return .title2
        }
    }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.dynamicTypeSize) private var setting
    let size: CGFloat
    let weight: Font.Weight?
    let design: Font.Design?
    let limit: DynamicTypeSize

    func body(content: Content) -> some View {
        content.font(.system(size: TextSize.scaled(size, at: setting, upTo: limit), weight: weight, design: design))
    }
}

extension View {
    /// The system font at `size` points at the default text size. Unlike `.font(.system(size:))`
    /// it follows the reader's text size setting, as far as `limit`.
    func scaledFont(
        size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil,
        upTo limit: DynamicTypeSize = TextSize.limit
    ) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design, limit: limit))
    }
}

extension View {
    /// A navigation bar, with a search field in it, on the sheet's own grouped background and
    /// nothing else: rows scrolled under it never read through, neither under the title nor
    /// under the search field (the time zone list).
    func solidNavigationBar() -> some View {
        toolbarBackground(PondColor.groupedBackground, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }

    /// The top edge of a list under a solid bar: on systems whose bar fades or blurs the rows
    /// scrolled under it in place of drawing its background, the edge is cut hard, so no row
    /// shows under the title or the search field there either. Earlier systems draw the bar's
    /// background and have no such effect.
    @ViewBuilder
    func hardTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            self
        }
    }
}
