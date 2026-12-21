import InstaDuckCore
import PondCore
import SwiftUI
@testable import Pond

// How to add a screen
//
// Add one `SnapshotCase` to the list of its area in `Cases/`. The name becomes the file name:
//
//     SnapshotCase("feed-latest") { world in try world.model.setFeedMode(.latest) }
//
// The closure gets the picture's own `SnapshotWorld`. `world.space`, `world.model` (the photo
// feed's, there once someone is signed in) and `world.router` are what the app's views read,
// so moving them is how a picture reaches its screen (`world.push(.settings, on: .profile)`). The closure runs before the app is on screen, so
// the first frame already shows what it set. `world.type`, `world.scroll(by:)` and
// `world.focusTextField()` put the app on screen first, and `world.show()` does only that.
// A view the app shows as a sheet or a cover is added with `.presenting { ... }`; it comes
// up after the screen under it is on screen, and `.then { ... }` acts in it once it is up. A row far down a list is reached by its id
// with `world.scroll(toRow:)`.
// A new area is a new file with a list, plus one line in `SnapshotRegistry.groups`.
//
// Nothing compares the pictures with earlier ones. They are for reading.

/// One picture: a name, where the app starts, how it is drawn, and how to get to the screen.
struct SnapshotCase {
    let name: String
    var start: SnapshotWorld.Start
    var options: SnapshotOptions
    /// The view to mount, when it is not the app's root view. It gets the feed's model, the
    /// space, the router and the app's tint from the case.
    var view: (@MainActor (SnapshotWorld) -> AnyView)?
    /// A view presented over that one, and how.
    var presented: (kind: Presentation, view: @MainActor (SnapshotWorld) throws -> AnyView)?
    /// Gets the world to the screen the picture is of.
    var prepare: (@MainActor (SnapshotWorld) async throws -> Void)?
    /// What is done in the presented view once it is up: scrolling it, typing in it.
    var afterPresenting: (@MainActor (SnapshotWorld) async throws -> Void)?

    enum Presentation {
        case sheet, cover
    }

    init(
        _ name: String,
        start: SnapshotWorld.Start = .signedIn,
        scheme: ColorScheme = .light,
        textSize: DynamicTypeSize = .large,
        patience: Duration? = nil,
        prepare: (@MainActor (SnapshotWorld) async throws -> Void)? = nil
    ) {
        self.name = name
        self.start = start
        var options = SnapshotOptions()
        options.colorScheme = scheme
        options.dynamicTypeSize = textSize
        if let patience { options.patience = patience }
        self.options = options
        self.view = nil
        self.presented = nil
        self.prepare = prepare
        self.afterPresenting = nil
    }

    /// The same case with `view` mounted instead of the app's root view.
    func mounting(_ view: @escaping @MainActor (SnapshotWorld) -> AnyView) -> SnapshotCase {
        var copy = self
        copy.view = view
        return copy
    }

    /// The same case with `view` presented over the screen with `.sheet` or `.fullScreenCover`
    /// once the screen is up, as when a tap brings it up.
    ///
    /// The app's own presentations (`router.openComments`, `router.play`, the profile's and
    /// the post's own sheets) are not used, because on the Mac the tests run on they trap:
    /// "No Observable object of type AppModel found" (`AppModel` was the one model the app
    /// had when this was measured). What was measured there: when a sheet's
    /// content has state, a navigation stack, a dismiss action and detents, as the app's
    /// sheets have, its body runs once with no model and no router in the environment and
    /// again under a millisecond later with both there. The app's views read them in the way
    /// that traps when they are missing, so the first run ends the process. Raising the
    /// sheet after the screen is up does not change that, nor does a plain window holding
    /// `RootView` with exactly the modifiers `PondApp` gives it. So the harness presents the
    /// view itself and hands it the models, the router and the tint directly, which makes
    /// them part of the content and there from the first run. Whether the same happens in
    /// the app's own window, or on a phone, has not been checked.
    ///
    /// The app now does the same where it presents: `feedModels` on the content of each
    /// sheet and cover. Whether that lets a case use the app's own presentations is not
    /// known. Finding out takes one run on the Mac with a case switched over (the router can
    /// raise the comments and a story; the profile's and the post's sheets are behind a
    /// button), and no such run has been made: a trap ends the whole run, so it is not
    /// something to try in the run that takes the pictures. Until it is tried, the cases
    /// present the view themselves.
    func presenting<Presented: View>(
        _ kind: Presentation = .sheet,
        _ view: @escaping @MainActor (SnapshotWorld) throws -> Presented
    ) -> SnapshotCase {
        let erased: @MainActor (SnapshotWorld) throws -> AnyView = { world in
            try AnyView(view(world))
        }
        var copy = self
        copy.presented = (kind: kind, view: erased)
        return copy
    }

    /// The same case with a step taken in the presented view after it has come up.
    /// `world.scroll(by:)`, `world.scrollToBottom()` and `world.type` act on the sheet then,
    /// because it is what is on top.
    func then(_ step: @escaping @MainActor (SnapshotWorld) async throws -> Void) -> SnapshotCase {
        var copy = self
        copy.afterPresenting = step
        return copy
    }

    /// Builds the world, runs the closure, mounts the view the way `PondApp` does, brings up
    /// what the case presents, and writes `<name>.png`.
    @MainActor
    func render() async throws {
        let world = try await SnapshotWorld(start)
        defer { world.close() }
        var content: AnyView
        if let view {
            let mounted = view(world)
            if let model = try? world.model {
                // A view of the photo feed on its own gets what the feed's root view hands its tabs.
                content = AnyView(mounted.feedModels(model, world.space, world.router))
            } else {
                // A screen from before anyone is signed in: there is no feed to hand it, and
                // the space comes from the environment below, as in the app.
                content = mounted
            }
        } else {
            content = AnyView(RootView(miniApps: world.miniApps))
        }
        if let presented {
            // Handed over here, not left to come from the screen underneath: see `presenting`.
            let over = try presented.view(world)
                .feedModels(world.model, world.space, world.router)
                .tint(.primary)
            content = AnyView(Presenting(screen: content, kind: presented.kind, presented: AnyView(over), curtain: world.curtain))
        }
        // What `PondApp` gives `RootView`.
        world.screen = AnyView(
            ReachingRows(screen: content, request: world.rows)
                .environment(world.shell)
                .environment(world.space)
                .tint(.primary)
        )
        world.options = options
        try await prepare?(world)
        let stage = try await world.show()
        if presented != nil {
            world.curtain.isUp = true
            if let afterPresenting {
                // The sheet takes a moment to come up, and nothing in it can be reached before.
                try await world.pause(.seconds(1))
                try await afterPresenting(world)
            }
        }
        try await SnapshotRenderer.write(stage, name: name)
    }
}

/// The screen with a view presented over it when the case's switch flips, which is after the
/// screen is up, as when a tap brings up a sheet.
private struct Presenting: View {
    let screen: AnyView
    let kind: SnapshotCase.Presentation
    let presented: AnyView
    let curtain: PresentationSwitch

    var body: some View {
        // Read here, so that this body runs again when the switch flips.
        let up = curtain.isUp
        let isUp = Binding(get: { up }, set: { curtain.isUp = $0 })
        switch kind {
        case .sheet:
            screen.sheet(isPresented: isUp) { presented }
        case .cover:
            screen.fullScreenCover(isPresented: isUp) { presented }
        }
    }
}

/// The screen inside a `ScrollViewReader`, so that a case can ask a list for one of its rows
/// by the row's id (`world.scroll(toRow:)`).
private struct ReachingRows: View {
    let screen: AnyView
    let request: RowRequest

    var body: some View {
        // Read here, so that this body runs again for each request.
        let count = request.count
        ScrollViewReader { proxy in
            screen.onChange(of: count) {
                if let row = request.row {
                    proxy.scrollTo(row, anchor: request.anchor)
                }
            }
        }
    }
}

/// Every picture a run takes, by area.
enum SnapshotRegistry {
    static let groups: [[SnapshotCase]] = [
        ShellSnapshots.cases,
        OnboardingSnapshots.cases,
        SwitcherSnapshots.cases,
        GallerySnapshots.cases,
        FeedSnapshots.cases,
        NoAlbumSnapshots.cases,
        SearchSnapshots.cases,
        PlacesSnapshots.cases,
        ProfileSnapshots.cases,
        SettingsSnapshots.cases,
        PondSettingsSnapshots.cases,
        CommentsSnapshots.cases,
        StoriesSnapshots.cases,
        GrocerySnapshots.cases,
        RippleSnapshots.cases,
    ]

    static var all: [SnapshotCase] { groups.flatMap { $0 } }
}
