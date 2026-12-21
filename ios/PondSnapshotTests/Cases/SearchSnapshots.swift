import InstaDuckCore
import SwiftUI
@testable import Pond

/// The search tab: the mosaic, the suggestions under the focused field, and results.
enum SearchSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("search") { world in
            world.open(.search)
        },
        SnapshotCase("search-dark", scheme: .dark) { world in
            world.open(.search)
        },
        SnapshotCase("search-suggestions") { world in
            world.open(.search)
            try await world.focusTextField()
        },
        SnapshotCase("search-results") { world in
            world.open(.search)
            try await world.type("japan")
        },
        SnapshotCase("search-no-results") { world in
            world.open(.search)
            try await world.type("antarctica")
        },
        SnapshotCase("search-empty", start: .emptyLibrary) { world in
            world.open(.search)
        },
        // A trip opened from the suggestions.
        SnapshotCase("search-trip") { world in
            let trip = try world.latestTrip()
            world.push(.collection(.trip(trip)), on: .search)
        },
    ]
}
