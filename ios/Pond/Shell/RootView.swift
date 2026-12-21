import PondCore
import SwiftUI

/// Chooses between launching, onboarding and the mini app that is on screen.
struct RootView: View {
    /// What the shell shows for each mini app this build has.
    let miniApps: [MiniAppUI]
    @Environment(ShellModel.self) private var shell
    @Environment(SpaceModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .launching:
                LaunchView()
            case .unreachable:
                UnreachableView()
            case .welcome:
                WelcomeView(inviteStoppedWorking: model.inviteStoppedWorking)
            case .choosingMember(let space):
                ChooseMemberView(space: space) { picture(of: $0, size: $1) }
            case .ready:
                ShellView(miniApps: miniApps, picture: { picture(of: $0, size: $1) }, settings: {
                    AnyView(PondSettingsView(shell: shell, miniApps: miniApps) { picture(of: $0, size: $1) })
                })
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.phase)
        .onChange(of: model.phase) { _, phase in
            // Nobody holds the phone: the next person starts where each mini app starts.
            if phase != .ready {
                for ui in miniApps { ui.reset() }
            }
        }
    }

    /// A member's picture from the first mini app that has one, as it was for whoever held the
    /// phone last. Nil on a first launch: nothing has been loaded then.
    private func picture(of member: Member, size: CGFloat) -> AnyView? {
        for ui in miniApps {
            guard let draw = ui.memberPicture, let model = shell.recentModel(for: ui.id) else { continue }
            if let picture = draw(model, member, size) { return picture }
        }
        return nil
    }
}

/// Matches the launch screen, so the hand-off from it is invisible.
struct LaunchView: View {
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            // The app's own name, as Welcome writes it. The cursive wordmark is the photo feed's.
            Text("Pond")
                .font(.largeTitle.bold())
                .accessibilityIdentifier("launch.wordmark")
        }
    }
}

struct UnreachableView: View {
    @Environment(SpaceModel.self) private var model
    @State private var isRetrying = false

    var body: some View {
        VStack(spacing: PondSpacing.l) {
            Image(systemName: "wifi.slash")
                .font(.largeTitle.weight(.light))
                .foregroundStyle(PondColor.textSecondary)
                .accessibilityHidden(true)
            Text("Can't reach Pond")
                .font(.title3.weight(.semibold))
                .foregroundStyle(PondColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text("Check your connection and try again.")
                .font(.subheadline)
                .foregroundStyle(PondColor.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                isRetrying = true
                Task {
                    await model.retryLaunch()
                    isRetrying = false
                }
            } label: {
                WorkingLabel(title: "Try again", working: "Trying…", isWorking: isRetrying)
            }
            .buttonStyle(.pondPrimary)
            .disabled(isRetrying)
            .padding(.top, PondSpacing.s)
            .accessibilityIdentifier("unreachable.retry")
        }
        .padding(PondSpacing.xl + PondSpacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PondColor.background.ignoresSafeArea() }
        // Before anyone holds the phone the app is Pond's own, as on Welcome.
        .pondTint(.pond)
    }
}
