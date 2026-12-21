import InstaDuckCore
import SwiftUI
@testable import Pond

/// The full-screen story player. It moves on every five seconds, so the picture never holds
/// still; a second is enough to see the first photo. The harness presents the player;
/// `MainTabView`'s own `.fullScreenCover` is not used (see `SnapshotCase.presenting`).
enum StoriesSnapshots {
    private static let glance = Duration.seconds(1)

    static let cases: [SnapshotCase] = [
        // The first circle of the tray above the feed.
        SnapshotCase("story", patience: glance).presenting(.cover) { world -> StoryViewer in
            let reels = try world.model.reels
            guard let reel = reels.first else { throw SnapshotError.missing("stories") }
            return try StoryViewer(presentation: world.storyPresentation(reel, among: reels))
        },
        // A trip from the profile's highlights row, with the reels the row plays.
        SnapshotCase("story-highlight", patience: glance) { world in
            world.open(.profile)
        }.presenting(.cover) { world -> StoryViewer in
            let library = try world.model.library
            let reels = library.trips.suffix(15).reversed().map { StoriesEngine.highlight(for: $0, in: library) }
            guard let reel = reels.first else { throw SnapshotError.missing("trips") }
            return try StoryViewer(presentation: world.storyPresentation(reel, among: reels))
        },
    ]
}
