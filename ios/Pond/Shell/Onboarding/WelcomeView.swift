import PondCore
import SwiftUI

/// The front door for a couple with no space on this phone yet: start one, or join the one a
/// partner already made. A phone whose invite stopped working lands here too, and is offered
/// the new code first.
struct WelcomeView: View {
    /// The screens pushed from here.
    enum Screen: Hashable {
        case newSpace, join
    }

    /// What the pushed screens hold when they appear. Nothing in the app; a snapshot fills
    /// them in to show a screen as it is halfway through.
    struct Draft {
        var spaceName = ""
        var myName = ""
        var partnerName = ""
        var invite = ""
        var joinProblem: SpaceModel.JoinError?
    }

    @Environment(SpaceModel.self) private var model
    /// Why this screen is up, as it was when the screen appeared. The model drops its own flag
    /// the moment a code is accepted, while this screen is still fading out.
    @State private var inviteWasRejected: Bool
    @State private var path: [Screen]
    private let draft: Draft

    /// The height of the scene at the top, from the top edge of the screen (visual.md, 15).
    private static let sceneHeight: CGFloat = 404

    init(inviteStoppedWorking: Bool = false, opening path: [Screen] = [], draft: Draft = Draft()) {
        _inviteWasRejected = State(initialValue: inviteStoppedWorking)
        _path = State(initialValue: path)
        self.draft = draft
    }

    var body: some View {
        NavigationStack(path: $path) {
            // The scene scrolls with the words. At the usual text sizes everything fits and
            // nothing moves; at the largest ones on a small phone a scene that stayed put
            // would leave the words no room at all.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    scene
                    words
                        .padding(.horizontal, PondSpacing.xl)
                        .padding(.top, PondSpacing.xl)
                        .padding(.bottom, PondSpacing.l)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .pinnedAction(margin: PondSpacing.xl, spacing: PondSpacing.m) { actions }
            // The scene runs up under the status bar.
            .ignoresSafeArea(.container, edges: .top)
            .background(PondColor.background)
            .toolbar(.hidden, for: .navigationBar)
            // Hidden here; it is what the back button of the pushed screens says.
            .navigationTitle("Pond")
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .newSpace:
                    NewSpaceView(name: draft.spaceName, myName: draft.myName, partnerName: draft.partnerName)
                case .join:
                    JoinView(invite: draft.invite, problem: draft.joinProblem)
                }
            }
        }
        // The app's own tint is the text colour; these screens are Pond's, back button and
        // cursor included.
        .pondTint(.pond)
        .tint(PondTint.pond.accent)
    }

    /// The app icon's picture: two ducks on the water. Decoration, the same in light and dark.
    private var scene: some View {
        Color.clear
            .frame(height: Self.sceneHeight)
            .overlay(alignment: .top) {
                Image("WelcomeScene")
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: PondSpacing.s) {
            Text("Pond")
                .font(.largeTitle.bold())
                .foregroundStyle(PondColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if inviteWasRejected {
                VStack(alignment: .leading, spacing: PondSpacing.xs) {
                    Text("Your invite code no longer works")
                        .font(.headline)
                        .foregroundStyle(PondColor.textPrimary)
                    Text("The code this phone was using has been replaced. Enter the new one to get back to your space.")
                        .font(.body)
                        .foregroundStyle(PondColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("welcome.inviteStopped")
            } else {
                Text("One app for the two of you: your photos, one photo a day, one question a day, and training.")
                    .font(.body)
                    .foregroundStyle(PondColor.textPrimary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("welcome")
    }

    @ViewBuilder private var actions: some View {
        if inviteWasRejected {
            // The new code first; starting over is the lesser choice.
            Button("Enter the new code") { path.append(.join) }
                .buttonStyle(.pondPrimary)
                .accessibilityIdentifier("welcome.haveInvite")
            Button("Start a new space instead") { path.append(.newSpace) }
                .buttonStyle(.pondSecondary)
                .accessibilityIdentifier("welcome.create")
        } else {
            Button("Start a space") { path.append(.newSpace) }
                .buttonStyle(.pondPrimary)
                .accessibilityIdentifier("welcome.create")
            Button("Join with an invite") { path.append(.join) }
                .buttonStyle(.pondSecondary)
                .accessibilityIdentifier("welcome.haveInvite")
        }
        if let space = model.spaceSetAside {
            // Got here from "Who's holding this phone?": the way back to that space.
            Button("Back to \(space.name)") { model.returnToSpaceSetAside() }
                .buttonStyle(.pondPlain)
                .accessibilityIdentifier("welcome.back")
        } else if !inviteWasRejected {
            Text("Your partner joins with a code you share. No account, no password.")
                .font(.footnote)
                .foregroundStyle(PondColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
