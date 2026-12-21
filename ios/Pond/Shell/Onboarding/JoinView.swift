import PondCore
import SwiftUI

/// "Join": the one field for the invite code a partner shared.
struct JoinView: View {
    @Environment(SpaceModel.self) private var model
    @State private var inviteText: String
    @State private var isJoining = false
    @State private var problem: String?
    @FocusState private var focused: Bool
    /// The field is what this screen is for, so it takes the keyboard at once. Not when the
    /// screen comes up already filled in: there is something to read first.
    private let focusesAtOnce: Bool

    init(invite: String = "", problem: SpaceModel.JoinError? = nil) {
        _inviteText = State(initialValue: invite)
        _problem = State(initialValue: problem.map { Self.message(for: $0) })
        focusesAtOnce = invite.isEmpty && problem == nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Invite code", text: $inviteText)
                    .font(.callout.monospaced())
                    .foregroundStyle(PondColor.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.join)
                    .focused($focused)
                    .onSubmit { join() }
                    .disabled(isJoining)
                    .accessibilityIdentifier("invite.field")
                    .padding(.horizontal, PondSpacing.l)
                    .frame(minHeight: 50)
                    .background(PondColor.fill, in: RoundedRectangle(cornerRadius: PondRadius.button, style: .continuous))
                    // A text field is only as tall as its line; the whole box takes the tap.
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                if let problem {
                    SettingsErrorFooter(problem)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("invite.error")
                } else {
                    Text("Paste the code, or the whole message it came in.")
                        .font(.footnote)
                        .foregroundStyle(PondColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, PondSpacing.xl)
            .padding(.top, PondSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(PondColor.background)
        .pinnedAction(margin: PondSpacing.xl) {
            Button {
                join()
            } label: {
                WorkingLabel(title: "Join", working: "Joining…", isWorking: isJoining)
            }
            .buttonStyle(.pondPrimary)
            .disabled(!canJoin)
            .accessibilityIdentifier("invite.join")
        }
        .onAppear {
            if focusesAtOnce { focused = true }
        }
        .onChange(of: inviteText) {
            problem = nil
        }
        .navigationTitle("Join")
        .navigationBarTitleDisplayMode(.inline)
        // Leaving mid-request would drop its answer on the floor.
        .navigationBarBackButtonHidden(isJoining)
    }

    private var canJoin: Bool {
        !isJoining && !inviteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func join() {
        guard canJoin else { return }
        isJoining = true
        problem = nil
        Task {
            do {
                // On success the model moves on and the root view replaces this screen.
                try await model.join(inviteText: inviteText)
            } catch let error as SpaceModel.JoinError {
                problem = Self.message(for: error)
            } catch {
                problem = Self.message(for: .offline)
            }
            isJoining = false
        }
    }

    private static func message(for error: SpaceModel.JoinError) -> String {
        switch error {
        case .malformedInvite:
            return "That doesn't look like an invite code. Paste the code, or the whole message it came in."
        case .unknownInvite:
            return "That code doesn't open a space. Check it, or ask your partner for a new one."
        case .offline:
            return "Can't reach Pond. Check your connection and try again."
        }
    }
}
