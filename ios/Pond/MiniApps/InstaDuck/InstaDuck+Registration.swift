import InstaDuckCore
import PondCore
import SwiftUI

extension MiniAppUI {
    /// The photo feed: its tabs, with the feed's model and `router`, where its screens are,
    /// handed to every view under them.
    @MainActor
    static func instaDuck(_ descriptor: MiniAppDescriptor<InstaDuckModel>, router: Router) -> MiniAppUI {
        MiniAppUI(
            descriptor,
            tint: .instaDuck,
            tagline: "Your photos, like a feed",
            // The home row shares its width with the "Home" chip.
            settingsLine: "Your photos",
            root: { model in
                MainTabView()
                    .environment(model)
                    .environment(router)
            },
            memberPicture: { model, member, size in
                // A member's picture is one of the album's photos.
                guard let photo = member.avatarKey.flatMap(model.library.photo(for:)) else { return nil }
                return AnyView(PhotoImage(photo: photo, size: .cropped(points: size, aspect: 1)))
            },
            settings: { model in
                AnyView(SettingsView().environment(model).environment(router))
            },
            reset: { router.reset() }
        )
    }
}

extension View {
    /// Hands a view that is presented over the feed (a sheet, a cover) everything the feed's
    /// views read, as part of the presented view itself. What a presenting view has in its
    /// environment is not there yet the first time a sheet's content is evaluated, and the
    /// feed's views read their models in the way that traps when one is missing.
    func feedModels(_ model: InstaDuckModel, _ space: SpaceModel, _ router: Router) -> some View {
        environment(model)
            .environment(space)
            .environment(router)
    }
}
