import InstaDuckCore
import SwiftUI
@testable import Pond

/// The profile tab and what opens from it. There is one profile, the couple's; a member has
/// no page of their own.
enum ProfileSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("profile") { world in
            world.open(.profile)
        },
        SnapshotCase("profile-dark", scheme: .dark) { world in
            world.open(.profile)
        },
        SnapshotCase("profile-empty", start: .emptyLibrary) { world in
            world.open(.profile)
        },
        // "Edit profile", the sheet ProfileView presents.
        SnapshotCase("profile-edit") { world in
            world.open(.profile)
        }.presenting { _ in
            EditProfileView()
        },
        // A tile of the grid opened: the posts as a list, starting at that one.
        SnapshotCase("profile-posts") { world in
            guard let tile = try PostSource.everything.tiles(in: world.model).first else {
                throw SnapshotError.missing("posts")
            }
            world.push(.posts(.everything, start: tile.photo.key), on: .profile)
        },
    ]
}
