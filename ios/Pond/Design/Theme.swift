import CoreText
import SwiftUI

/// Visual constants. Screens never hard-code colors or the wordmark font.
enum Theme {
    /// The warm sunrise ring around unseen stories and the app's signature accent.
    static let sunrise = LinearGradient(
        colors: [
            Color(red: 1.00, green: 0.77, blue: 0.19),
            Color(red: 1.00, green: 0.54, blue: 0.24),
            Color(red: 1.00, green: 0.31, blue: 0.48),
        ],
        startPoint: .bottomLeading, endPoint: .topTrailing
    )
    /// Hearts. The dark value is a little lighter, so a heart keeps its 3:1 on black.
    static let like = Color(light: 0xFF3045, dark: 0xFF3B4E)
    static let link = Color(red: 0.0, green: 0.58, blue: 0.96)
    static let placeholder = Color(.secondarySystemBackground)
    static let hairline = Color(.separator).opacity(0.6)
    static let seenRing = Color(.systemGray3)

    /// The wordmark is a logo: it is drawn at `size` whatever the text size setting, which a
    /// custom font would otherwise follow without limit, out of the bar that holds it.
    static func wordmark(_ size: CGFloat) -> Font {
        .custom("Cookie-Regular", fixedSize: size)
    }

    /// Registers bundled fonts at launch so no Info.plist entry is needed.
    static func registerFonts() {
        guard let url = Bundle.main.url(forResource: "Cookie-Regular", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func like() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}
