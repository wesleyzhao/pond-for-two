import InstaDuckCore
import PondCore
import SwiftUI

/// What the feed shows while the space has no album: what the feed is, and the one thing to
/// do about it. A space is started without an album, so this is the first screen of a new one.
struct LinkAlbumView: View {
    @Environment(InstaDuckModel.self) private var model
    /// False until "Link a Google Photos album" is tapped: the field and the keyboard come
    /// when they are asked for.
    @State private var isEntering: Bool
    @State private var link: String
    @State private var isLinking = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    /// The arguments are for a snapshot that shows the screen halfway through.
    init(entering: Bool = false, link: String = "", problem: String? = nil) {
        _isEntering = State(initialValue: entering)
        _link = State(initialValue: link)
        _problem = State(initialValue: problem)
    }

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.largeTitle.weight(.light))
                    .imageScale(.large)
                    .foregroundStyle(PondColor.textSecondary)
                    .accessibilityHidden(true)
                Text("No album yet")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(PondColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("InstaDuck turns a shared Google Photos album into a feed for the two of you.")
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textSecondary)
            }
            .multilineTextAlignment(.center)
            if isEntering {
                entry
            } else {
                Button("Link a Google Photos album") {
                    isEntering = true
                }
                .buttonStyle(.pondPrimary)
                .accessibilityIdentifier("feed.linkAlbum")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, PondSpacing.xl)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed.noAlbum")
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Shared album link", text: $link, prompt: Text("Paste the link"))
                .font(.body)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focused)
                .onSubmit { linkAlbum() }
                .disabled(isLinking)
                .accessibilityIdentifier("feed.linkAlbum.field")
                .padding(.horizontal, PondSpacing.l)
                .frame(minHeight: 50)
                .background(PondColor.fill, in: RoundedRectangle(cornerRadius: PondRadius.button, style: .continuous))
                // A text field is only as tall as its line; the whole box takes the tap.
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
            if let problem {
                SettingsErrorFooter(problem)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feed.linkAlbum.error")
            } else {
                Text("In Google Photos, open the album → Share → Create link, then paste it here.")
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                linkAlbum()
            } label: {
                WorkingLabel(title: "Link album", working: "Reading your album…", isWorking: isLinking)
            }
            .buttonStyle(.pondPrimary)
            .disabled(!canLink)
            .accessibilityIdentifier("feed.linkAlbum.submit")
            if isLinking {
                Text("This can take a minute.")
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            // Asked for by a tap, the field takes the keyboard at once.
            if link.isEmpty { focused = true }
        }
        .onChange(of: link) {
            problem = nil
        }
    }

    private var trimmed: String {
        link.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canLink: Bool {
        !isLinking && !trimmed.isEmpty
    }

    private func linkAlbum() {
        guard canLink else { return }
        guard trimmed.lowercased().hasPrefix("https://") else {
            problem = "That doesn't look like an album link."
            return
        }
        focused = false
        isLinking = true
        problem = nil
        Task {
            do {
                // On success the feed has photos, and this screen is replaced by them.
                try await model.addAlbum(url: trimmed)
            } catch {
                problem = Self.message(for: error)
            }
            isLinking = false
        }
    }

    /// Why an album could not be linked, in the app's own words. The same sentences as in
    /// the feed's settings, where a second album is added.
    private static func message(for error: Error) -> String {
        let fallback = "We couldn't add that album. Try again in a few minutes."
        guard let error = error as? APIError else { return fallback }
        switch error {
        case .transport:
            return "Can't reach Pond. Check your connection and try again."
        case .rateLimited:
            return "Too many album changes in the last hour. Try again later."
        case .server(_, "invalid_album_url", _):
            return "That link doesn't open a shared Google Photos album. Copy it again from Google Photos."
        case .server(_, "google_unavailable", _):
            return "We couldn't read that album. Make sure link sharing is on, then try again."
        case .server(_, "invalid_request", _):
            return "That doesn't look like an album link."
        case .unauthorized, .notFound, .server, .decoding:
            return fallback
        }
    }
}
