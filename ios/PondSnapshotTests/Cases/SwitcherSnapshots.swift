import InstaDuckCore
import PondCore
import SwiftUI
@testable import Pond

/// The Pond button in the photo feed's headers, the switcher, and the mini apps that are
/// still to come. The names that start with a number are the pictures of
/// docs/design/visual.md, section 10, to be read side by side with them.
enum SwitcherSnapshots {
    static let cases: [SnapshotCase] = [
        // The feed as this build shows it: nothing waits elsewhere yet, so there is no dot.
        SnapshotCase("01-feed-pond-button"),
        // The dot, in the one state that brings it up today: the server wants a newer build.
        SnapshotCase("01-feed-pond-button-attention") { world in
            try await askForANewerBuild(world)
        },
        SnapshotCase("44-profile-pond-button") { world in
            world.open(.profile)
        },

        // The switcher as this build shows it: three of its mini apps are still to come.
        SnapshotCase("02-switcher") { world in
            world.shell.openSwitcher()
        },
        SnapshotCase("16-switcher-dark", scheme: .dark) { world in
            world.shell.openSwitcher()
        },
        // The same views with the content of the design's pictures 02 and 16: what the tiles
        // look like once the other three mini apps have news of their own.
        SnapshotCase("switcher-design").mounting { world in AnyView(DesignSwitcher(world: world)) },
        SnapshotCase("switcher-design-dark", scheme: .dark).mounting { world in AnyView(DesignSwitcher(world: world)) },

        // A space without an anniversary has no days line, and the tiles move up.
        SnapshotCase("switcher-no-anniversary") { world in
            try await world.space.updateSpace(SpacePatch(clearsAnniversary: true))
            world.shell.openSwitcher()
        },
        // The server no longer takes what this build sends.
        SnapshotCase("switcher-update") { world in
            try await askForANewerBuild(world)
            world.shell.openSwitcher()
        },
        SnapshotCase("switcher-update-dark", scheme: .dark) { world in
            try await askForANewerBuild(world)
            world.shell.openSwitcher()
        },
        // Opened from another mini app: the ring and "You were here" follow.
        SnapshotCase("switcher-from-ripple") { world in
            world.shell.show("daily")
            world.shell.openSwitcher()
        },
        // An odd number of tiles: the last one keeps its column's width.
        SnapshotCase("switcher-three-tiles") { world in
            world.shell.arrange(order: ["instaduck", "daily", "questions", "lift"], hidden: ["lift"])
            world.shell.openSwitcher()
        },
        SnapshotCase("switcher-one-tile") { world in
            world.shell.arrange(order: ["instaduck", "daily", "questions", "lift"], hidden: ["daily", "questions", "lift"])
            world.shell.openSwitcher()
        },

        // Ripple as the shell opens it, with the demo couple's space.
        SnapshotCase("ripple-from-the-shell") { world in
            world.shell.show("daily")
        },
        SnapshotCase("ripple-from-the-shell-dark", scheme: .dark) { world in
            world.shell.show("daily")
        },

        // The mini apps that are still to come.
        SnapshotCase("deepend-coming-soon") { world in
            world.shell.show("questions")
        },
        SnapshotCase("deepend-coming-soon-dark", scheme: .dark) { world in
            world.shell.show("questions")
        },
        SnapshotCase("paddle-coming-soon") { world in
            world.shell.show("lift")
        },
        SnapshotCase("paddle-coming-soon-dark", scheme: .dark) { world in
            world.shell.show("lift")
        },
    ]

    /// What the real server does when a build is too old to write: every reply names a
    /// higher minimum. The demo's build is 0.
    @MainActor
    private static func askForANewerBuild(_ world: SnapshotWorld) async throws {
        world.records.minBuild = 1
        await world.shell.records?.sync()
        guard world.shell.needsUpdate else { throw SnapshotError.missing("the update state") }
    }
}

/// The switcher over the photo feed, with the tiles of the design's own picture: a count on
/// the feed, a dot on Ripple, and a line of news on each.
private struct DesignSwitcher: View {
    let world: SnapshotWorld

    var body: some View {
        ShellStage(isOpen: true, content: { content }, open: { _ in }, close: {}, openSettings: {}) {
            MainTabView()
        }
    }

    private var content: SwitcherContent {
        let space = world.space.space
        let feed = world.miniApps.first
        return SwitcherContent(
            people: (space?.members ?? []).map { member in
                let model = feed.flatMap { world.shell.model(for: $0.id) }
                let picture = model.flatMap { feed?.memberPicture?($0, member, 32) }
                return SwitcherContent.Person(id: member.id, name: member.name, picture: picture)
            },
            names: "Juno & Miles",
            spokenNames: "Juno and Miles",
            days: 1650,
            tiles: [
                SwitcherContent.Tile(
                    tile: ShellTile(id: "instaduck", title: "InstaDuck", symbol: "photo.on.rectangle", badge: .count(12), isCurrent: true),
                    tint: .instaDuck, glance: "12 new photos"
                ),
                SwitcherContent.Tile(
                    tile: ShellTile(id: "daily", title: "Ripple", symbol: "camera.aperture", badge: .dot),
                    tint: .ripple, glance: "Miles posted.\nYour turn."
                ),
                SwitcherContent.Tile(
                    tile: ShellTile(id: "questions", title: "Deep End", symbol: "bubble.left.and.bubble.right"),
                    tint: .deepEnd, glance: "Both answered"
                ),
                SwitcherContent.Tile(
                    tile: ShellTile(id: "lift", title: "Paddle", symbol: "dumbbell"),
                    tint: .paddle, glance: "Week 3 · Day 2 next"
                ),
            ]
        )
    }
}
