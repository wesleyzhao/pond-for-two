import PondCore
import SwiftUI

/// "Who's holding this phone?": the first screen each partner sees, where they pick themselves.
struct ChooseMemberView: View {
    let space: Space
    /// A member's picture `size` points wide, when some mini app has one. The shell asks its
    /// mini apps: a profile photo is theirs to draw.
    let picture: (Member, CGFloat) -> AnyView?
    @Environment(SpaceModel.self) private var model
    /// Nobody at first: the phone does not guess who picked it up.
    @State private var chosen: MemberID?
    @State private var isChoosing = false

    /// `chosen` is for a snapshot that shows the screen with someone picked.
    init(space: Space, chosen: MemberID? = nil, picture: @escaping (Member, CGFloat) -> AnyView?) {
        self.space = space
        self.picture = picture
        _chosen = State(initialValue: chosen)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // The app's name where the photo feed's wordmark used to be.
                Text("Pond")
                    .font(.largeTitle.bold())
                    .foregroundStyle(PondColor.textPrimary)
                Text(space.name)
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textSecondary)
                    .padding(.top, PondSpacing.hair)
                Text("Who's holding this phone?")
                    .font(.title.bold())
                    .foregroundStyle(PondColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("choose.title")
                    .padding(.top, 28)
                VStack(spacing: 10) {
                    ForEach(space.members) { member in
                        OptionRow(title: member.name, isChosen: chosen == member.id, action: {
                            Haptics.tap()
                            chosen = member.id
                        }) {
                            // Nothing is loaded on a first launch, so this is initials then;
                            // after "Switch person" the photos are already here.
                            AvatarView(
                                initials: Format.initials(member.name), size: Self.avatarSize,
                                picture: picture(member, Self.avatarSize)
                            )
                        }
                        .accessibilityIdentifier("member.\(member.id.rawValue)")
                    }
                }
                .disabled(isChoosing)
                .padding(.top, PondSpacing.l)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Pick one")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PondSpacing.xl)
            .padding(.top, PondSpacing.xl)
            .padding(.bottom, PondSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(PondColor.background)
        .pinnedAction(margin: PondSpacing.xl, spacing: PondSpacing.xs) {
            Button {
                confirm()
            } label: {
                WorkingLabel(title: "Continue", working: "Continue", isWorking: isChoosing)
            }
            .buttonStyle(.pondPrimary)
            .disabled(chosen == nil || isChoosing)
            .accessibilityIdentifier("choose.continue")
            // For someone whose space this is not: a build can come with a space built in, and
            // this is then the only door to their own.
            Button("Use a different invite code") { model.useAnotherSpace() }
                .buttonStyle(.pondPlain)
                .disabled(isChoosing)
                .accessibilityIdentifier("choose.otherInvite")
        }
        .pondTint(.pond)
    }

    /// The avatar in a member's row.
    private static let avatarSize: CGFloat = 32

    private func confirm() {
        guard let chosen, !isChoosing else { return }
        Haptics.success()
        isChoosing = true
        Task {
            await model.choose(chosen)
            // The app has normally replaced this screen by now; if it has not, offer the choice again.
            isChoosing = false
        }
    }
}
