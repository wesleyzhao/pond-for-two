import InstaDuckCore
import PondCore
import SwiftUI
@testable import Pond

/// Pond settings, the sheet behind the switcher's gear, and the screens it pushes. The names
/// that start with a number are the pictures of docs/design/visual.md, section 10, to be read
/// side by side with them. This build has no devices and no notifications yet, so the rows
/// and sections for those are not there.
enum PondSettingsSnapshots {
    static let cases: [SnapshotCase] = [
        settings("14-pond-settings"),
        settings("14-pond-settings-dark", scheme: .dark),
        settings("41-pond-settings-more").then { world in try await world.scrollToBottom() },
        settings("41-pond-settings-more-dark", scheme: .dark).then { world in try await world.scrollToBottom() },

        // Ripple turned off and Paddle dragged to the top: the rows follow, and the home
        // mini app keeps its chip wherever it is.
        settings("pond-settings-arranged") { world in
            world.shell.setMiniApp("daily", on: false)
            world.shell.moveMiniApps(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        },
        // The switcher after the same: no tile for Ripple, and Paddle first.
        SnapshotCase("switcher-arranged") { world in
            world.shell.setMiniApp("daily", on: false)
            world.shell.moveMiniApps(fromOffsets: IndexSet(integer: 3), toOffset: 0)
            world.shell.openSwitcher()
        },

        // After "Change the order": two arrows in place of each switch, the top row's up arrow
        // and the bottom row's down arrow disabled, and "Done" in the bar puts them away.
        settings("46-pond-settings-reordering", reordering: true),
        settings("46-pond-settings-reordering-dark", scheme: .dark, reordering: true),
        // Two taps on Paddle's up arrow while reordering: the rows follow at once.
        settings("pond-settings-reordering-moved", reordering: true) { world in
            world.shell.moveMiniApp("lift", by: -1)
            world.shell.moveMiniApp("lift", by: -1)
        },
        // A newer Pond's arrangement arrives from the other phone while the order is being
        // changed: the arrows go, the switches are off limits, and "Done" closes the sheet.
        settings("pond-settings-reordering-update", reordering: true) { world in
            world.shell.records?.put(["order": .array([])], in: newerSettings, key: PondSettings.appsKey)
        },
        // A newer Pond arranged the mini apps in a way this build cannot read: the switches
        // are off limits and the footer says why.
        settings("pond-settings-update") { world in
            world.shell.records?.put(["order": .array([])], in: newerSettings, key: PondSettings.appsKey)
        },

        // "Time zone": the list opens at the couple's own zone.
        settings("pond-settings-time-zone", opening: [.timeZone]),
        settings("pond-settings-time-zone-dark", scheme: .dark, opening: [.timeZone]),
        // The search is handed to the list, not typed: the picture is of what was found, and
        // typing would depend on where this system keeps a list's search field.
        settings("pond-settings-time-zone-search", opening: [.timeZone], searching: "lis"),
        settings("pond-settings-time-zone-nothing-found", opening: [.timeZone], searching: "atlantis"),
        // A newer Pond set the zone: the reason alone, with no list and no search.
        settings("pond-settings-time-zone-update", opening: [.timeZone]) { world in
            world.shell.records?.put(["zones": .array([])], in: newerSettings, key: PondSettings.prefsKey)
        },
        settings("pond-settings-time-zone-update-dark", scheme: .dark, opening: [.timeZone]) { world in
            world.shell.records?.put(["zones": .array([])], in: newerSettings, key: PondSettings.prefsKey)
        },

        settings("pond-settings-diagnostics", opening: [.diagnostics]),
        settings("pond-settings-diagnostics-dark", scheme: .dark, opening: [.diagnostics]),
        // A change the phone could not send: named by its mini app, with the reason in words.
        settings("pond-settings-diagnostics-not-saved", opening: [.diagnostics]) { world in
            world.shell.records?.put(["text": .string("x")], in: RecordCollection<[String: JSONValue]>("daily.notes"), key: "not a key")
        },

        // A mini app's own settings, pushed: the view the photo feed shows from the profile.
        settings("pond-settings-instaduck", opening: [.miniApp("instaduck")]),
        settings("pond-settings-instaduck-dark", scheme: .dark, opening: [.miniApp("instaduck")]),
    ]

    /// `pond.settings` as a build after this one would write it.
    private static let newerSettings = RecordCollection<[String: JSONValue]>(PondSettings.apps.name, version: PondSettings.apps.version + 1)

    /// Pond settings over the switcher, as a tap on the gear brings them up.
    private static func settings(
        _ name: String, scheme: ColorScheme = .light, opening path: [PondSettingsView.Route] = [],
        reordering: Bool = false, searching: String = "",
        prepare: (@MainActor (SnapshotWorld) async throws -> Void)? = nil
    ) -> SnapshotCase {
        SnapshotCase(name, scheme: scheme) { world in
            // The zone of the design's pictures, whatever the Mac taking this one is set to.
            if let zone = TimeZone(identifier: "America/Los_Angeles") { world.shell.setHomeTimeZone(zone) }
            try await prepare?(world)
            // Sent, so that "Diagnostics" shows a phone with nothing waiting.
            await world.shell.records?.sync()
            world.shell.openSwitcher()
        }
        .presenting(.sheet) { world in
            PondSettingsView(
                shell: world.shell, miniApps: world.miniApps, opening: path, reordering: reordering, searching: searching
            ) { member, size in
                // As `RootView` finds a picture: from the first mini app that has one.
                for ui in world.miniApps {
                    guard let draw = ui.memberPicture, let model = world.shell.model(for: ui.id) else { continue }
                    if let picture = draw(model, member, size) { return picture }
                }
                return nil
            }
        }
    }
}
