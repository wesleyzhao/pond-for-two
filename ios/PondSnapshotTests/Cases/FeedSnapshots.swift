import InstaDuckCore
import SwiftUI
@testable import Pond

/// The home tab, the caption sheet its posts open, and Activity, which opens from its heart.
enum FeedSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("feed"),
        SnapshotCase("feed-dark", scheme: .dark),
        // Far enough down to show a whole post: its actions, likes, caption and comments.
        SnapshotCase("feed-scrolled") { world in
            try await world.scroll(by: 420)
        },
        SnapshotCase("feed-latest") { world in
            try world.model.setFeedMode(.latest)
        },
        SnapshotCase("feed-from-the-start") { world in
            try world.model.setFeedMode(.oldest)
        },
        // The other phone added an album while this one was reading: the pill offers the change.
        SnapshotCase("feed-new-photos") { world in
            try await world.show()
            try await world.server.addAlbum(url: "https://photos.app.goo.gl/demo")
            try await world.model.fetchUpdates(scanningAlbums: true)
        },
        SnapshotCase("feed-loading", start: .loadingLibrary),
        SnapshotCase("feed-empty", start: .emptyLibrary),
        SnapshotCase("feed-could-not-load", start: .libraryFailed),
        // The divider between today's picks and everything else, partway down For You.
        SnapshotCase("feed-caught-up") { world in
            try await world.scroll(toRow: FeedEntry.caughtUp.id)
        },

        // "Edit caption" in a post's menu: the sheet PostCell presents, with a caption
        // somebody wrote and with none.
        SnapshotCase("caption-editor").presenting { world in
            try CaptionEditor(post: world.postWithWrittenCaption())
        },
        SnapshotCase("caption-editor-empty").presenting { world in
            try CaptionEditor(post: world.postWithoutWrittenCaption())
        },

        SnapshotCase("activity") { world in
            world.push(.activity, on: .home)
        },
        SnapshotCase("activity-empty", start: .emptyLibrary) { world in
            world.push(.activity, on: .home)
        },
    ]
}
