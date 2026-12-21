import PondCore
import SwiftUI

extension MiniAppUI {
    /// Deep End, until its screens arrive: a tile and a screen that says what is coming. The
    /// id, name, glyph and tint are the real ones, so nothing moves for the couple when it does.
    @MainActor
    static var questions: MiniAppUI {
        MiniAppUI(
            ComingSoon.descriptor(id: "questions", title: "Deep End", symbol: "bubble.left.and.bubble.right"),
            tint: .deepEnd,
            tagline: "One question a day",
            isComingSoon: true
        ) { _ in
            ComingSoonView(
                title: "Deep End", tagline: "One question a day", systemImage: "bubble.left.and.bubble.right",
                detail: "Each day brings one question for the two of you. You see both answers once you've both answered."
            )
        }
    }
}
