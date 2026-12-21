import InstaDuckCore
import SwiftUI
@testable import Pond

/// The places tab. The map's tiles come from Apple over the network, so these wait longer.
enum PlacesSnapshots {
    private static let mapPatience = Duration.seconds(15)

    static let cases: [SnapshotCase] = [
        SnapshotCase("places-map", patience: mapPatience) { world in
            world.open(.places)
        },
        SnapshotCase("places-map-dark", scheme: .dark, patience: mapPatience) { world in
            world.open(.places)
        },
        // One place opened, from the list or from a pin's card.
        SnapshotCase("places-place") { world in
            let place = try world.topPlace()
            world.push(.collection(.place(place.name)), on: .places)
        },
        SnapshotCase("places-empty", start: .emptyLibrary) { world in
            world.open(.places)
        },
    ]
}
