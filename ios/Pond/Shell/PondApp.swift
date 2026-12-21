import PondCore
import SwiftUI

@main
struct PondApp: App {
    @State private var registry: Registry
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Theme.registerFonts()
        _registry = State(initialValue: Registry.launch())
    }

    var body: some Scene {
        WindowGroup {
            RootView(miniApps: registry.miniApps)
                .environment(registry.shell)
                .environment(registry.shell.space)
                .tint(.primary)
                .task { await registry.shell.space.start() }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    // Inactive is Notification Center, Control Center or the app switcher over
                    // the app: nobody left, so the visit and its feed carry on.
                    if phase != .inactive {
                        registry.shell.setActive(phase == .active)
                    }
                }
        }
    }
}
