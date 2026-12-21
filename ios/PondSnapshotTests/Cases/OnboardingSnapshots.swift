import PondCore
import SwiftUI
@testable import Pond

/// The welcome screen (picture 15 of docs/design/visual.md, under that picture's name) and the
/// screens after it: starting a space, joining one, and saying who holds the phone.
enum OnboardingSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("15-welcome", start: .welcome),
        SnapshotCase("15-welcome-dark", start: .welcome, scheme: .dark),
        SnapshotCase("15-welcome-large-type", start: .welcome, textSize: .accessibility3),

        // "Start a space": empty, where Create waits for the three names, and filled in.
        SnapshotCase("shell-new-space", start: .welcome).mounting { _ in
            AnyView(WelcomeView(opening: [.newSpace]))
        },
        SnapshotCase("shell-new-space-filled", start: .welcome).mounting { _ in
            AnyView(WelcomeView(opening: [.newSpace], draft: couple))
        },
        SnapshotCase("shell-new-space-filled-dark", start: .welcome, scheme: .dark).mounting { _ in
            AnyView(WelcomeView(opening: [.newSpace], draft: couple))
        },
        SnapshotCase("shell-new-space-large-type", start: .welcome, textSize: .accessibility3).mounting { _ in
            AnyView(WelcomeView(opening: [.newSpace], draft: couple))
        },

        // "Join with an invite": empty, and with a code the server does not know.
        SnapshotCase("shell-join", start: .welcome).mounting { _ in
            AnyView(WelcomeView(opening: [.join]))
        },
        SnapshotCase("shell-join-refused", start: .welcome).mounting { _ in
            AnyView(WelcomeView(opening: [.join], draft: refused))
        },
        SnapshotCase("shell-join-refused-dark", start: .welcome, scheme: .dark).mounting { _ in
            AnyView(WelcomeView(opening: [.join], draft: refused))
        },

        // "Who's holding this phone?" with someone picked: Continue is ready. With nobody
        // picked it is `shell-choose-member`.
        SnapshotCase("shell-choose-member-chosen", start: .choosingMember).mounting(chosen),
        SnapshotCase("shell-choose-member-chosen-dark", start: .choosingMember, scheme: .dark).mounting(chosen),
        SnapshotCase("shell-choose-member-large-type", start: .choosingMember, textSize: .accessibility3).mounting(chosen),
    ]

    private static var couple: WelcomeView.Draft {
        WelcomeView.Draft(spaceName: "Juno & Miles", myName: "Juno", partnerName: "Miles")
    }

    private static var refused: WelcomeView.Draft {
        WelcomeView.Draft(invite: "junoandmiles.4f9a2c", joinProblem: .unknownInvite)
    }

    /// The screen as `RootView` shows it, with the first member picked.
    @MainActor private static func chosen(_ world: SnapshotWorld) -> AnyView {
        guard case .choosingMember(let space) = world.space.phase else { return AnyView(EmptyView()) }
        return AnyView(ChooseMemberView(space: space, chosen: space.members.first?.id) { _, _ in nil })
    }
}
