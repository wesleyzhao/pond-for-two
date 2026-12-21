import InstaDuckCore
import PondCore
import SwiftUI

/// The photo feed's own settings: the feed's order and the shared albums. Pushed from the
/// profile and, the same view, from Pond settings. Who is using the phone, the invite and
/// leaving the space are Pond's, in Pond settings.
struct SettingsView: View {
    /// Where a row's one-off request stands.
    private enum RequestState: Equatable {
        case idle
        case running
        case succeeded(String)
        case failed(String)
    }

    @Environment(InstaDuckModel.self) private var model
    @State private var rescanState = RequestState.idle
    @State private var albumState = RequestState.idle
    @State private var enteringAlbum = false
    @State private var albumLink = ""
    @State private var albumToRemove: Manifest.Album?
    @State private var removingAlbum: String?
    /// The album that could not be removed and why, shown under its row.
    @State private var removeFailure: (album: String, message: String)?

    var body: some View {
        List {
            feedSection
            albumsSection
            aboutSection
        }
        .listStyle(.insetGrouped)
        // On the list, not on the section: a section hands its modifiers to each of its rows.
        .confirmationDialog(
            "Remove \u{201C}\(Self.title(of: albumToRemove))\u{201D}?",
            isPresented: Binding(get: { albumToRemove != nil }, set: { if !$0 { albumToRemove = nil } }),
            titleVisibility: .visible, presenting: albumToRemove
        ) { album in
            Button("Remove album", role: .destructive) {
                remove(album)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its photos leave InstaDuck unless another album has them too. Nothing is deleted from Google Photos, and likes and comments are kept.")
        }
        .navigationTitle("InstaDuck settings")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings")
    }

    // MARK: Feed

    private var feedSection: some View {
        Section {
            Picker("Home feed order", selection: Binding(get: { model.feedMode }, set: { model.setFeedMode($0) })) {
                Text("For you").tag(FeedMode.forYou)
                Text("Latest").tag(FeedMode.latest)
                Text("From the start").tag(FeedMode.oldest)
            }
            .accessibilityIdentifier("settings.feedMode")
        } header: {
            Text("Feed")
        } footer: {
            Text("For you shows new photos and memories first and reshuffles through the day. Latest and From the start are in strict date order.")
        }
    }

    // MARK: Albums

    private var albumsSection: some View {
        Section {
            ForEach(model.library.albums, id: \.id) { album in
                albumRow(album)
            }
            Button {
                rescan()
            } label: {
                requestLabel("Check for new photos", rescanState)
            }
            .disabled(rescanState == .running)
            .accessibilityIdentifier("settings.rescan")
            Button {
                albumLink = ""
                enteringAlbum = true
            } label: {
                requestLabel("Add a shared album…", albumState)
            }
            .disabled(albumState == .running)
            .alert("Add a shared album", isPresented: $enteringAlbum) {
                TextField("Album link", text: $albumLink)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    addAlbum()
                }
            } message: {
                Text("In Google Photos, open the album → Share → Create link, then paste it here.")
            }
            .accessibilityIdentifier("settings.addAlbum")
        } header: {
            Text("Albums")
        } footer: {
            Text("New photos you add to your shared albums appear here automatically. Check now if you've just added some.")
        }
    }

    /// One shared album. The last one cannot be removed: the space would be left with nothing
    /// to show, and adding the replacement first is always possible.
    private func albumRow(_ album: Manifest.Album) -> some View {
        let canRemove = model.library.albums.count > 1 && removingAlbum == nil
        return HStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(of: album))
                Text("\(Format.count(album.count)) photo\(album.count == 1 ? "" : "s")")
                    .scaledFont(size: 13, upTo: .accessibility5)
                    .foregroundStyle(.secondary)
                if let removeFailure, removeFailure.album == album.id {
                    Text(removeFailure.message)
                        .scaledFont(size: 13, upTo: .accessibility5)
                        .foregroundStyle(.red)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.album")
            Spacer(minLength: 8)
            if removingAlbum == album.id {
                ProgressView()
            } else if canRemove {
                Menu {
                    Button("Remove album", systemImage: "minus.circle", role: .destructive) {
                        albumToRemove = album
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(Self.title(of: album))")
                .accessibilityIdentifier("settings.album.more")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canRemove {
                // Not a destructive role: the row must stay until the question is answered.
                Button("Remove") {
                    albumToRemove = album
                }
                .tint(.red)
            }
        }
    }

    private static func title(of album: Manifest.Album?) -> String {
        guard let title = album?.title.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return "Shared album" }
        return title
    }

    /// A row that runs a request: a spinner while it runs, then a checkmark or what went wrong.
    private func requestLabel(_ title: String, _ state: RequestState) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                switch state {
                case .idle, .running:
                    EmptyView()
                case .succeeded(let message):
                    Text(message)
                        .scaledFont(size: 13, upTo: .accessibility5)
                        .foregroundStyle(.secondary)
                case .failed(let message):
                    Text(message)
                        .scaledFont(size: 13, upTo: .accessibility5)
                        .foregroundStyle(.red)
                }
            }
            Spacer(minLength: 8)
            switch state {
            case .idle, .failed:
                EmptyView()
            case .running:
                ProgressView()
            case .succeeded:
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.link)
            }
        }
    }

    private func rescan() {
        rescanState = .running
        Task {
            do {
                try await model.rescanAlbums()
                let count = model.library.stats.photoCount
                rescanState = .succeeded("Up to date · \(Format.count(count)) photo\(count == 1 ? "" : "s")")
            } catch {
                rescanState = .failed(Self.rescanProblem(error))
            }
        }
    }

    private func addAlbum() {
        let link = albumLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        guard link.lowercased().hasPrefix("https://") else {
            albumState = .failed("That doesn't look like an album link.")
            return
        }
        albumState = .running
        Task {
            do {
                try await model.addAlbum(url: link)
                albumState = .succeeded("Album added")
            } catch {
                albumState = .failed(Self.albumProblem(error))
            }
        }
    }

    private func remove(_ album: Manifest.Album) {
        removingAlbum = album.id
        removeFailure = nil
        Task {
            do {
                try await model.removeAlbum(id: album.id)
            } catch APIError.notFound {
                // Already gone, from the other phone. The list just needs to catch up.
                await model.fetchUpdates()
            } catch {
                removeFailure = (album: album.id, message: Self.removeProblem(error))
            }
            removingAlbum = nil
        }
    }

    private static let unreachable = "Can't reach Pond. Check your connection and try again."

    private static func removeProblem(_ error: Error) -> String {
        let fallback = "We couldn't remove that album. Try again in a few minutes."
        guard let error = error as? APIError else { return fallback }
        switch error {
        case .transport: return unreachable
        case .rateLimited: return "Too many album changes in the last hour. Try again later."
        default: return fallback
        }
    }

    /// Why "Check for new photos" failed, in the app's own words: the server's messages are
    /// written for developers. Its limit on reading the albums is counted by the hour, for both
    /// phones together.
    private static func rescanProblem(_ error: Error) -> String {
        let fallback = "We couldn't check your albums. Try again in a few minutes."
        guard let error = error as? APIError else { return fallback }
        switch error {
        case .transport:
            return unreachable
        case .rateLimited:
            return "Your albums have been checked a lot in the last hour. Try again later."
        case .server(_, "invalid_album_url", _), .server(_, "google_unavailable", _):
            return "We couldn't read your albums in Google Photos. Make sure link sharing is still on, then try again."
        case .unauthorized, .notFound, .server, .decoding:
            return fallback
        }
    }

    /// Why an album could not be added, in the app's own words.
    private static func albumProblem(_ error: Error) -> String {
        let fallback = "We couldn't add that album. Try again in a few minutes."
        guard let error = error as? APIError else { return fallback }
        switch error {
        case .transport:
            return unreachable
        case .rateLimited:
            return "Too many album changes in the last hour. Try again later."
        case .server(_, "invalid_album_url", _):
            return "That link doesn't open a shared Google Photos album. Copy it again from Google Photos."
        case .server(_, "google_unavailable", _):
            return "We couldn't read that album. Make sure link sharing is on, then try again."
        case .server(_, "conflict", _):
            return "Your space already has five albums, which is as many as it can hold."
        case .server(_, "invalid_request", _):
            return "That doesn't look like an album link."
        case .unauthorized, .notFound, .server, .decoding:
            return fallback
        }
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            LabeledContent("Photos", value: Format.count(model.library.stats.photoCount))
                .accessibilityIdentifier("settings.photos")
        } header: {
            Text("About")
        } footer: {
            Text("Switching person, your invite code and leaving this space are in Pond settings. Tap the Pond button, then the gear.")
        }
    }
}
