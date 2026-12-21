import PondCore
import SwiftUI

extension MiniAppUI {
    /// Paddle, until its screens arrive: a tile and a screen that says what is coming. The
    /// id, name, glyph and tint are the real ones, so nothing moves for the couple when it does.
    @MainActor
    static var lift: MiniAppUI {
        MiniAppUI(
            ComingSoon.descriptor(id: "lift", title: "Paddle", symbol: "dumbbell"),
            tint: .paddle,
            tagline: "Train together",
            isComingSoon: true
        ) { _ in
            ComingSoonView(
                title: "Paddle", tagline: "Train together", systemImage: "dumbbell",
                detail: "A sixteen-week training plan you each follow at your own level, with a log you can both see."
            )
        }
    }
}
