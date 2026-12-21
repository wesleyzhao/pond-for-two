import Foundation
import PondCore

/// Build-time configuration, read from Info.plist (see `project.yml`) and launch arguments.
enum AppConfig {
    /// `-demo 1` runs against the made-up couple in memory; UI tests and screenshots use it.
    static var isDemo: Bool { UserDefaults.standard.bool(forKey: "demo") }
    /// `-demoSignedOut 1` starts the demo at "who's holding the phone?".
    static var isDemoSignedOut: Bool { UserDefaults.standard.bool(forKey: "demoSignedOut") }

    static var baseURL: URL {
        let text = Bundle.main.object(forInfoDictionaryKey: "PondAPIBaseURL") as? String ?? ""
        return URL(string: text.trimmingCharacters(in: .whitespaces)) ?? URL(string: "https://pond-api.vercel.app")!
    }

    /// The space this build opens without asking for an invite. The invite is never committed:
    /// `POND_INVITE` is empty in `project.yml`, and only the Mac that makes a build can supply
    /// one. A build without it starts at the welcome screen.
    static var builtInInvite: Invite? {
        let text = Bundle.main.object(forInfoDictionaryKey: "PondInvite") as? String ?? ""
        return Invite(text.trimmingCharacters(in: .whitespaces))
    }

    /// This build's number, which the server compares with the lowest build a space accepts
    /// writes from. Zero when the bundle does not say.
    static var build: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// The real backend, with the phone's files under Application Support.
    static func makeEnvironment() -> PondEnvironment {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PondEnvironment(
            store: Store(directory: support.appendingPathComponent("Pond", isDirectory: true)),
            baseURL: baseURL,
            builtInInvite: builtInInvite,
            build: build
        )
    }
}
