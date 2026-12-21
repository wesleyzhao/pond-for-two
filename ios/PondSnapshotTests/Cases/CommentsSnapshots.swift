import InstaDuckCore
import SwiftUI
@testable import Pond

/// The comments sheet over the feed, for the target the router makes when a post's comment
/// button is tapped. The harness presents the sheet; `MainTabView`'s own `.sheet` is not
/// used (see `SnapshotCase.presenting` for why).
enum CommentsSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("comments").presenting { world in
            try CommentsSheet(target: world.commentsTarget(for: world.newestPost()))
        },
        SnapshotCase("comments-dark", scheme: .dark).presenting { world in
            try CommentsSheet(target: world.commentsTarget(for: world.newestPost()))
        },
        SnapshotCase("comments-empty").presenting { world in
            try CommentsSheet(target: world.commentsTarget(for: world.postWithoutComments()))
        },
    ]
}
