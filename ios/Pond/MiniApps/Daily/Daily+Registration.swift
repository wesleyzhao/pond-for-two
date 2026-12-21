import DailyCore
import PondCore
import SwiftUI

extension MiniAppUI {
    /// Ripple: one photo a day, together. Its rules and words are DailyCore's (`DailyModel`);
    /// its screens are in this folder.
    @MainActor
    static var daily: MiniAppUI {
        MiniAppUI(
            Daily.descriptor,
            tint: .ripple,
            tagline: "One photo a day, together",
            root: { model in
                RippleRootView(model: model)
            },
            settings: { model in
                AnyView(RippleSettingsView(model: model))
            }
        )
    }
}
