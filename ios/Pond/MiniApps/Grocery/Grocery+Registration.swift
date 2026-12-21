import PondCore
import SwiftUI
#if DEBUG
import GroceryCore
#endif

#if DEBUG
extension MiniAppUI {
    /// The shopping list: the worked example of the extension guide.
    @MainActor static var grocery: MiniAppUI {
        MiniAppUI(Grocery.descriptor, tint: .grocery, tagline: "What to buy, for you both") { model in
            GroceryView(model: model)
        }
    }
}
#endif

extension MiniAppUI {
    /// What `Registry` adds after the real mini apps: the shopping list, in a debug build that
    /// was launched with `-grocery 1`, and nothing otherwise.
    ///
    /// Not every debug build, because the pictures of the switcher and of Pond settings are
    /// taken from debug builds, and a fifth tile would be in every one of them.
    @MainActor static var workedExamples: [MiniAppUI] {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "grocery") ? [.grocery] : []
        #else
        return []
        #endif
    }
}
