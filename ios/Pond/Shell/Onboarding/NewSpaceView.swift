import PondCore
import SwiftUI

/// "New space": the two names and what to call the two of you. Nothing else is asked for; the
/// photo feed asks for an album on its own screen, when someone first opens it.
struct NewSpaceView: View {
    private enum Field: Hashable {
        case name, me, partner
    }

    /// The longest name the server keeps, for the space and for each person.
    private static let nameLimit = 60

    @Environment(SpaceModel.self) private var model
    @State private var name: String
    @State private var myName: String
    @State private var partnerName: String
    @State private var isCreating = false
    @State private var problem: String?
    @FocusState private var focus: Field?

    init(name: String = "", myName: String = "", partnerName: String = "") {
        _name = State(initialValue: name)
        _myName = State(initialValue: myName)
        _partnerName = State(initialValue: partnerName)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name for the two of you", text: $name, prompt: Text("Sam & Alex"))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .name)
                    .onSubmit { focus = .me }
                    .accessibilityIdentifier("create.name")
                    .listRowBackground(PondColor.card)
            } header: {
                label("What should we call the two of you?")
            }
            Section {
                TextField("Your name", text: $myName, prompt: Text("Sam"))
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .me)
                    .onSubmit { focus = .partner }
                    .accessibilityIdentifier("create.me")
                    .listRowBackground(PondColor.card)
            } header: {
                label("Your name")
            }
            Section {
                TextField("Your partner's name", text: $partnerName, prompt: Text("Alex"))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focus, equals: .partner)
                    .onSubmit { create() }
                    .accessibilityIdentifier("create.partner")
                    .listRowBackground(PondColor.card)
            } header: {
                label("Your partner's name")
            } footer: {
                if let problem {
                    SettingsErrorFooter(problem)
                        .padding(.top, PondSpacing.xs)
                        .accessibilityIdentifier("create.error")
                }
            }
        }
        // On the screen's own background, as the other onboarding screens are, not the grey of a
        // settings sheet; the rows are cards on it.
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, PondSpacing.xl, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .disabled(isCreating)
        .background(PondColor.background)
        .pinnedAction(margin: PondSpacing.xl) {
            Button {
                create()
            } label: {
                WorkingLabel(title: "Create", working: "Creating…", isWorking: isCreating)
            }
            .buttonStyle(.pondPrimary)
            .disabled(!canCreate)
            .accessibilityIdentifier("create.submit")
        }
        // A name stops at the length the server keeps, so Create is never refused for one.
        .onChange(of: name) { _, typed in
            if typed.utf16.count > Self.nameLimit { name = Self.capped(typed) }
        }
        .onChange(of: myName) { _, typed in
            if typed.utf16.count > Self.nameLimit { myName = Self.capped(typed) }
        }
        .onChange(of: partnerName) { _, typed in
            if typed.utf16.count > Self.nameLimit { partnerName = Self.capped(typed) }
        }
        .navigationTitle("New space")
        .navigationBarTitleDisplayMode(.inline)
        // Leaving mid-request would drop its answer on the floor.
        .navigationBarBackButtonHidden(isCreating)
    }

    /// The question above a field, in the screen's own words and case.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(PondColor.textPrimary)
            .textCase(nil)
    }

    private var canCreate: Bool {
        !isCreating
            && !Self.trimmed(name).isEmpty
            && !Self.trimmed(myName).isEmpty
            && !Self.trimmed(partnerName).isEmpty
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cut back to the name limit. The server counts UTF-16 units, so an emoji is two or more.
    private static func capped(_ text: String) -> String {
        var text = text
        while text.utf16.count > nameLimit { text.removeLast() }
        return text
    }

    private func create() {
        guard canCreate else { return }
        let draft = SpaceDraft(name: Self.trimmed(name), memberNames: [Self.trimmed(myName), Self.trimmed(partnerName)])
        focus = nil
        isCreating = true
        problem = nil
        Task {
            do {
                // On success the model moves on to "who's holding this phone?".
                try await model.createSpace(draft)
            } catch {
                problem = Self.message(for: error)
            }
            isCreating = false
        }
    }

    /// What went wrong, in the app's own words: the server's messages are written for developers.
    private static func message(for error: Error) -> String {
        let fallback = "We couldn't set up your space. Try again in a few minutes."
        guard let error = error as? APIError else { return fallback }
        switch error {
        case .transport:
            return "Can't reach Pond. Check your connection and try again."
        case .rateLimited:
            // The server counts by the clock hour, so an hour is the longest this can last.
            return "That's too many tries for now. Wait an hour, then try again."
        case .server(_, "invalid_request", _):
            return "We couldn't use those names. Check them, then try again."
        case .unauthorized, .notFound, .server, .decoding:
            return fallback
        }
    }
}
