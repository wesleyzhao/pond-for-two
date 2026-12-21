import InstaDuckCore
import PondCore
import SwiftUI

/// A titled grid of one source's posts: a place, a trip, a search result, saved or liked photos.
struct CollectionView: View {
    let source: PostSource
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @Environment(Router.self) private var router

    var body: some View {
        let title = source.title(in: spaceModel.space)
        let tiles = source.tiles(in: model)
        ScrollView {
            if tiles.isEmpty {
                empty
                    .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
            } else {
                // Not a lazy stack: the grid is lazy by itself, and it stays that way most
                // reliably when nothing lazy wraps it.
                VStack(spacing: 0) {
                    header
                    PostGrid(tiles: tiles) { tile in
                        router.push(.posts(source, start: tile.photo.key))
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // A container of its own, as on the feed, so the tiles keep their identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("collection")
    }

    /// The navigation bar already carries the title; this adds what the grid cannot say.
    private var header: some View {
        HStack(spacing: 6) {
            if subject == .place {
                Image(systemName: "mappin.and.ellipse")
                    .scaledFont(size: 13, weight: .medium)
                    .accessibilityHidden(true)
            }
            Text(subtitle)
                .scaledFont(size: 14)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("collection.header")
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.secondary)
            Text("Nothing here yet")
                .scaledFont(size: 19, weight: .semibold)
            Text("Photos will show up here as your album grows.")
                .scaledFont(size: 14)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("collection.empty")
    }

    /// What the grid is of, as far as the header cares.
    private enum Subject {
        case place, trip, other
    }

    /// A place or a trip reads the same whether it was opened from its own list or from search.
    private var subject: Subject {
        switch source {
        case .place:
            return .place
        case .trip:
            return .trip
        case .searchResult(let result):
            switch result.kind {
            case .place: return .place
            case .trip: return .trip
            // The title already is the date.
            case .year, .month: return .other
            }
        case .everything, .saved, .liked:
            return .other
        }
    }

    /// "48 photos · June 2023 – May 2025" for a place, the days away for a trip, else the count.
    ///
    /// Counted and dated from the source's own photos, which is what the row that led here
    /// counted. The posts in the grid can also hold a neighbouring photo from another place or
    /// from the other side of midnight.
    private var subtitle: String {
        let photos = source.photos(in: model)
        let count = Format.plural(photos.count, "photo")
        guard let first = photos.first?.localDay, let last = photos.last?.localDay else { return count }
        switch subject {
        case .place: return "\(count) · \(span(first.monthTitle, last.monthTitle))"
        case .trip: return "\(count) · \(span(first.title, last.title))"
        case .other: return count
        }
    }

    private func span(_ first: String, _ last: String) -> String {
        first == last ? first : "\(first) – \(last)"
    }
}
