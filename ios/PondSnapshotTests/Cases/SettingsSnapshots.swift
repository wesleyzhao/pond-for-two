import InstaDuckCore
import SwiftUI
@testable import Pond

/// The photo feed's own settings, pushed from the profile. It is one list: it has no screens
/// of its own below it, only the system's dialogs. Pond settings push the same view
/// (`pond-settings-instaduck`).
enum SettingsSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("settings") { world in
            world.push(.settings, on: .profile)
        },
        SnapshotCase("settings-dark", scheme: .dark) { world in
            world.push(.settings, on: .profile)
        },
        // With a second album each row gets its "more" button, the way to remove one.
        SnapshotCase("settings-two-albums") { world in
            try await world.model.addAlbum(url: "https://photos.app.goo.gl/demo")
            world.push(.settings, on: .profile)
        },
    ]
}
