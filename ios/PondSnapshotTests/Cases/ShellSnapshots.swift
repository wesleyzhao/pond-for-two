import PondCore
import SwiftUI
@testable import Pond

/// What the app shows before anyone is signed in. The welcome screen itself and the screens
/// pushed from it are in `OnboardingSnapshots`.
enum ShellSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("shell-launch", start: .launching),
        SnapshotCase("shell-unreachable", start: .unreachable),
        SnapshotCase("shell-welcome-invite-stopped", start: .inviteStoppedWorking),
        // Reached from "Use a different invite code": the way back is offered.
        SnapshotCase("shell-welcome-from-choose-member", start: .choosingMember) { world in
            world.space.useAnotherSpace()
        },
        SnapshotCase("shell-choose-member", start: .choosingMember),
        SnapshotCase("shell-choose-member-dark", start: .choosingMember, scheme: .dark),
    ]
}
