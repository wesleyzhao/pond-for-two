import Foundation
import InstaDuckCore
import PondCore
import SwiftUI

/// The one place that knows every mini app this build has: no other file of the shell names
/// one. Adding a mini app is one more descriptor here and one more entry in `miniApps`.
@MainActor
struct Registry {
    /// The space, who holds the phone, and one model per mini app for them.
    let shell: ShellModel
    /// What the shell shows for each mini app, in the order they are registered.
    let miniApps: [MiniAppUI]

    /// `router` is where the photo feed's screens are: one for the whole run of the app. The
    /// snapshot tests keep hold of theirs to steer the feed.
    init(environment: PondEnvironment, instaDuck: MiniAppDescriptor<InstaDuckModel>, router: Router) {
        // The order a new space starts with. The three after the photo feed are still to come:
        // each has its tile and a screen that says so, under the id the real one will have.
        let miniApps: [MiniAppUI] = [.instaDuck(instaDuck, router: router), .daily, .questions, .lift]
            + MiniAppUI.workedExamples
        self.miniApps = miniApps
        shell = ShellModel(environment: environment, apps: miniApps.map { $0.app })
    }

    /// The made-up couple, with every answer coming from memory.
    init(demo pond: DemoPond, router: Router) {
        self.init(environment: pond.environment, instaDuck: pond.instaDuck, router: router)
    }

    /// The pond this launch runs: the real one, or the made-up couple of `-demo 1`.
    static func launch() -> Registry {
        PhotoImage.configurePipeline()
        if AppConfig.isDemo {
            // A fresh directory per launch, so every UI test starts from the same state.
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)")
            let pond = DemoPond(store: Store(directory: directory), signedIn: !AppConfig.isDemoSignedOut)
            return Registry(demo: pond, router: Router())
        }
        return Registry(environment: AppConfig.makeEnvironment(), instaDuck: InstaDuck.descriptor(), router: Router())
    }
}
