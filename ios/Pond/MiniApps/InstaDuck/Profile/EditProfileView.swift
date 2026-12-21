import InstaDuckCore
import PondCore
import SwiftUI

/// The sheet for changing the shared profile (name, username, bio, anniversary) and your own name.
struct EditProfileView: View {
    /// The lengths the server accepts. The fields stop there, so Done is never refused for one.
    private static let nameLimit = 60
    private static let handleLimit = 30
    private static let bioLimit = 150

    @Environment(SpaceModel.self) private var spaceModel
    @Environment(\.dismiss) private var dismiss
    /// The profile as it was when the sheet opened; only fields that differ from it are sent.
    @State private var original: Space? = nil
    @State private var originalMyName = ""
    @State private var name = ""
    @State private var handle = ""
    @State private var bio = ""
    @State private var showsAnniversary = false
    @State private var anniversary = Date()
    @State private var myName = ""
    @State private var isSaving = false
    @State private var errorMessage: String? = nil

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("Name") {
                        TextField("Name", text: $name)
                            .accessibilityIdentifier("edit.name")
                    }
                    row("Username") {
                        TextField("Username", text: $handle)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .accessibilityIdentifier("edit.handle")
                    }
                    row("Bio") {
                        TextField("Bio", text: $bio, axis: .vertical)
                            .lineLimit(1...5)
                            .accessibilityIdentifier("edit.bio")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: "\(bio.utf16.count)/\(Self.bioLimit)")
                            .monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityLabel(Text(verbatim: "Bio, \(bio.utf16.count) of \(Self.bioLimit) characters"))
                            .accessibilityIdentifier("edit.bioCount")
                        if let errorMessage {
                            Text(errorMessage)
                                .foregroundStyle(Color(.systemRed))
                                .accessibilityIdentifier("edit.error")
                        }
                    }
                }

                Section {
                    // Both get the link colour: the app's tint is the text colour, which in dark
                    // mode makes a switch that is white on white when it is on.
                    Toggle("Show our anniversary", isOn: $showsAnniversary.animation())
                        .tint(Theme.link)
                        .accessibilityIdentifier("edit.anniversaryToggle")
                    if showsAnniversary {
                        DatePicker("Anniversary", selection: $anniversary, in: ...Date(), displayedComponents: .date)
                            .tint(Theme.link)
                            .accessibilityIdentifier("edit.anniversary")
                    }
                } footer: {
                    Text("When this is on, your profile shows how long you have been together.")
                }

                Section("You") {
                    row("Your name") {
                        TextField("Your name", text: $myName)
                            .accessibilityIdentifier("edit.myName")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("edit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                        .fontWeight(.semibold)
                        .tint(Theme.link)
                        .disabled(isSaving || trimmedName.isEmpty)
                        .accessibilityIdentifier("edit.done")
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .onChange(of: handle) { _, typed in
            // Usernames are lower-case letters, digits, dots and underscores, however they were
            // typed or pasted.
            let clean = Self.username(from: typed)
            if clean != typed { handle = clean }
        }
        .onChange(of: name) { _, typed in
            if typed.utf16.count > Self.nameLimit { name = Self.capped(typed, to: Self.nameLimit) }
        }
        .onChange(of: bio) { _, typed in
            if typed.utf16.count > Self.bioLimit { bio = Self.capped(typed, to: Self.bioLimit) }
        }
        .onChange(of: myName) { _, typed in
            if typed.utf16.count > Self.nameLimit { myName = Self.capped(typed, to: Self.nameLimit) }
        }
        .onAppear { load() }
    }

    private func row<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .frame(width: 96, alignment: .leading)
                // The field carries the same words as its own label.
                .accessibilityHidden(true)
            field()
        }
    }

    // MARK: Behaviour

    private func load() {
        // The sheet can appear again after something was presented over it; keep what was typed.
        guard original == nil, let space = spaceModel.space else { return }
        original = space
        name = space.name
        handle = space.handle
        bio = space.bio
        if let day = space.anniversary {
            showsAnniversary = true
            anniversary = Self.date(for: day)
        }
        originalMyName = spaceModel.me?.name ?? ""
        myName = originalMyName
    }

    private func save() {
        guard let original else {
            dismiss()
            return
        }
        let spacePatch = spaceChanges(since: original)
        let newMyName = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        // An emptied name is left as it was: everyone has one.
        let memberPatch: MemberPatch? = newMyName.isEmpty || newMyName == originalMyName ? nil : MemberPatch(name: newMyName)

        errorMessage = nil
        isSaving = true
        Task {
            do {
                if spacePatch != SpacePatch() { try await spaceModel.updateSpace(spacePatch) }
                if let memberPatch { try await spaceModel.updateMe(memberPatch) }
                Haptics.success()
                dismiss()
            } catch {
                errorMessage = Self.describe(error)
                isSaving = false
            }
        }
    }

    /// Only what was edited, so one phone never overwrites a field the other just changed.
    private func spaceChanges(since original: Space) -> SpacePatch {
        var patch = SpacePatch()
        if trimmedName != original.name { patch.name = trimmedName }
        // An emptied username is left as it was: a profile always has one. So is one the field
        // only tidied when it was loaded.
        if !handle.isEmpty, handle != Self.username(from: original.handle) { patch.handle = handle }
        let newBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        if newBio != original.bio { patch.bio = newBio }
        if showsAnniversary {
            let day = Self.day(for: anniversary)
            if day != original.anniversary { patch.anniversary = day }
        } else if original.anniversary != nil {
            patch.clearsAnniversary = true
        }
        return patch
    }

    /// What went wrong, in the app's own words: the server's messages are written for developers.
    private static func describe(_ error: Error) -> String {
        let fallback = "We couldn't save your changes. Try again in a few minutes."
        guard let error = error as? APIError else { return fallback }
        switch error {
        case .transport:
            return "Can't reach Pond. Check your connection and try again."
        case .rateLimited:
            return "Too many changes right now. Try again in a few minutes."
        case .server(_, "invalid_request", _):
            // Rare, since the fields keep to the server's limits: text it will not store.
            return "Something here can't be saved as it is. Check the name, username and bio, then try again."
        case .unauthorized, .notFound, .server, .decoding:
            return fallback
        }
    }

    // MARK: Limits

    /// What the server takes as a username out of whatever was typed.
    private static func username(from text: String) -> String {
        let allowed: String = text.lowercased().filter { (character: Character) -> Bool in
            guard character.isASCII else { return false }
            return character.isLetter || character.isNumber || character == "." || character == "_"
        }
        return String(allowed.prefix(handleLimit))
    }

    /// Cut back to `limit`. The server counts UTF-16 units, so an emoji is two or more.
    private static func capped(_ text: String, to limit: Int) -> String {
        var text = text
        while text.utf16.count > limit { text.removeLast() }
        return text
    }

    // MARK: Dates

    /// The anniversary is a Gregorian calendar day, whatever calendar the phone is set to.
    private static let calendar = Calendar(identifier: .gregorian)

    private static func date(for day: DayStamp) -> Date {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? Date()
    }

    private static func day(for date: Date) -> DayStamp {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return DayStamp(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }
}
