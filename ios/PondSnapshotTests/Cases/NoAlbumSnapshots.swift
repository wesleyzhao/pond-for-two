import SwiftUI
@testable import Pond

/// The photo feed in a space that has no album yet, which is how every new space starts.
enum NoAlbumSnapshots {
    static let cases: [SnapshotCase] = [
        SnapshotCase("feed-no-album", start: .noAlbum),
        SnapshotCase("feed-no-album-dark", start: .noAlbum, scheme: .dark),
        SnapshotCase("feed-no-album-large-type", start: .noAlbum, textSize: .accessibility3),

        // After "Link a Google Photos album": the field, and a link that did not open an
        // album. The screen is mounted on its own, because nothing here can tap the button.
        SnapshotCase("feed-no-album-link", start: .noAlbum).mounting { _ in
            page(LinkAlbumView(entering: true))
        },
        SnapshotCase("feed-no-album-link-refused", start: .noAlbum).mounting { _ in
            page(LinkAlbumView(
                entering: true, link: "https://photos.app.goo.gl/kT4wq",
                problem: "That link doesn't open a shared Google Photos album. Copy it again from Google Photos."
            ))
        },
    ]

    @MainActor private static func page(_ view: LinkAlbumView) -> AnyView {
        AnyView(
            ScrollView { view.padding(.top, 40) }
                .background(Color(.systemBackground))
        )
    }
}
