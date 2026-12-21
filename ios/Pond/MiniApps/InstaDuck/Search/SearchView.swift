import InstaDuckCore
import PondCore
import SwiftUI

/// The gap between mosaic tiles, the same hairline the profile grid uses.
private let mosaicGap: CGFloat = 1.5

/// The search tab: a shuffled mosaic of the whole library to wander through, and a field that
/// finds places, trips, years and months.
struct SearchView: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(Router.self) private var router
    @State private var query = ""
    /// Set when the field is tapped and cleared only by Cancel, so that scrolling the results
    /// (which puts the keyboard away) does not throw the reader back to the mosaic.
    @State private var isSearching = false
    @State private var blocks: [MosaicBlock] = []
    @State private var reshuffles = 0
    @FocusState private var fieldFocused: Bool

    private static let topID = "explore.top"
    private static let gridLimit = 240
    private static let modeChange = Animation.easeInOut(duration: 0.2)

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            GeometryReader { proxy in
                ZStack {
                    // The mosaic stays mounted under the results so Cancel returns to the same spot.
                    mosaic(width: proxy.size.width)
                        .accessibilityHidden(isSearching)
                    if isSearching {
                        results
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(.systemBackground))
                            .transition(.opacity)
                            // Without this a ZStack drops the leaving view behind the mosaic,
                            // and Cancel cuts instead of fading.
                            .zIndex(1)
                    }
                }
            }
        }
        .task(id: GridSeed(library: model.library.version, value: seed)) {
            let photos = model.search.exploreGrid(seed: seed).prefix(Self.gridLimit)
            blocks = MosaicBlock.blocks(from: Array(photos))
        }
        .onChange(of: fieldFocused) { _, focused in
            guard focused, !isSearching else { return }
            withAnimation(Self.modeChange) { isSearching = true }
        }
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search")
    }

    /// The same shuffle all day, and a new one for every pull to refresh.
    private var seed: UInt64 {
        let today = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let day = (today.year ?? 0) * 10_000 + (today.month ?? 0) * 100 + (today.day ?? 0)
        // Scaled so that a pull today can never land on tomorrow's shuffle.
        return UInt64(max(day, 0)) * 1_000 + UInt64(reshuffles)
    }

    /// A method rather than a line in the refresh action, so the change is made on the main
    /// actor however SwiftUI isolates that action.
    private func reshuffle() async {
        reshuffles += 1
        // A refresh that ends the instant it starts snaps the grid back under the finger.
        try? await Task.sleep(for: .milliseconds(400))
    }

    // MARK: Search field

    private var searchBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search places, trips, months", text: $query)
                    .scaledFont(size: 16)
                    .focused($fieldFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .accessibilityIdentifier("search.field")
                if !query.isEmpty {
                    Button {
                        query = ""
                        fieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainPressStyle())
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("search.clear")
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, query.isEmpty ? 10 : 2)
            .frame(height: 36)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            // The text field is only as tall as its text; the whole pill should focus it.
            .contentShape(Rectangle())
            .onTapGesture { fieldFocused = true }

            if isSearching {
                Button {
                    query = ""
                    fieldFocused = false
                    withAnimation(Self.modeChange) { isSearching = false }
                } label: {
                    Text("Cancel")
                        .scaledFont(size: 16)
                        .foregroundStyle(.primary)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .padding(.leading, 14)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .accessibilityIdentifier("search.cancel")
            } else {
                // "Cancel" takes this place while searching; the way out of the mini app
                // comes back when the search ends.
                PondButton()
                    .padding(.leading, 10)
                    .transition(.opacity)
            }
        }
        .padding(.leading, 16)
        // The Pond button's frame ends 6 points from the edge, as in the other headers.
        .padding(.trailing, isSearching ? 16 : 6)
        .frame(height: 44)
        .padding(.bottom, 6)
    }

    // MARK: Explore

    private func mosaic(width: CGFloat) -> some View {
        let small = max(0, (width - 2 * mosaicGap) / 3)
        return ScrollViewReader { proxy in
            ScrollView {
                if model.library.photos.isEmpty {
                    emptyLibrary
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
                } else {
                    LazyVStack(spacing: mosaicGap) {
                        ForEach(blocks) { block in
                            MosaicRow(block: block, small: small) { photo in
                                router.push(.posts(.everything, start: photo.key))
                            }
                        }
                    }
                    .id(Self.topID)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable {
                await reshuffle()
            }
            .onChange(of: router.scrollToTop[.search]) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
            }
            // A container of its own, so the identifier names the grid and not every tile in it.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("explore.grid")
        }
    }

    @ViewBuilder private var emptyLibrary: some View {
        if model.isLoadingLibrary {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "square.grid.3x3")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Nothing to explore yet")
                    .scaledFont(size: 19, weight: .semibold)
                Text("Photos from your shared album will show up here.")
                    .scaledFont(size: 14)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("explore.empty")
        }
    }

    // MARK: Suggestions and results

    private var results: some View {
        let text = query.trimmingCharacters(in: .whitespaces)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if text.isEmpty {
                    suggestions
                } else {
                    matches(for: text)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder private var suggestions: some View {
        // `places` is already ordered by photo count; `trips` is oldest first.
        let places = Array(model.library.places.prefix(8))
        let trips = Array(model.library.trips.suffix(8).reversed())
        if places.isEmpty && trips.isEmpty {
            message("Your places and trips will show up here.")
        }
        if !places.isEmpty {
            sectionTitle("Top places")
            ForEach(places) { place in
                SearchRow(
                    cover: place.cover, title: place.name,
                    detail: "\(Format.plural(place.photoCount, "photo")) · \(Format.plural(place.dayCount, "day"))"
                ) {
                    open(.collection(.place(place.name)))
                }
            }
        }
        if !trips.isEmpty {
            sectionTitle("Trips")
            ForEach(trips) { trip in
                SearchRow(
                    cover: trip.cover, title: trip.name,
                    detail: "\(trip.photos[0].localDay.monthTitle) · \(Format.plural(trip.photos.count, "photo"))"
                ) {
                    open(.collection(.trip(trip)))
                }
            }
        }
    }

    @ViewBuilder private func matches(for text: String) -> some View {
        let found = model.search.query(text)
        if found.isEmpty {
            message("No results for “\(text)”")
        } else {
            ForEach(found) { result in
                SearchRow(cover: result.cover, title: result.title, detail: detail(for: result)) {
                    open(.collection(.searchResult(result)))
                }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .scaledFont(size: 16, weight: .semibold)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 14)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)
            .padding(.top, 48)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("search.empty")
    }

    /// "Trip · 84 photos · June 2025"
    private func detail(for result: SearchResult) -> String {
        let kind: String
        switch result.kind {
        case .place: kind = "Place"
        case .trip: kind = "Trip"
        case .year: kind = "Year"
        case .month: kind = "Month"
        }
        let line = "\(kind) · \(Format.plural(result.photoCount, "photo"))"
        guard let subtitle = result.subtitle else { return line }
        return "\(line) · \(subtitle)"
    }

    private func open(_ route: Route) {
        fieldFocused = false
        router.push(route)
    }
}

/// What the mosaic was dealt from: it is dealt again when either part changes.
private struct GridSeed: Equatable {
    let library: String
    let value: UInt64
}

/// Three photos of the mosaic and how they are arranged.
private struct MosaicBlock: Identifiable {
    enum Shape {
        /// A 2×2 tile with two small ones stacked to its right.
        case largeLeading
        /// Three small tiles side by side.
        case row
        /// Two small tiles stacked, with a 2×2 tile to their right.
        case largeTrailing
    }

    /// A large tile every third block, on alternating sides.
    private static let pattern: [Shape] = [.largeLeading, .row, .row, .largeTrailing, .row, .row]

    let shape: Shape
    /// Three photos, except in the last block, which holds whatever is left.
    let photos: [Photo]

    var id: PhotoKey { photos[0].key }

    static func blocks(from photos: [Photo]) -> [MosaicBlock] {
        stride(from: 0, to: photos.count, by: 3).enumerated().map { index, start -> MosaicBlock in
            let chunk = Array(photos[start..<min(start + 3, photos.count)])
            // A short tail cannot fill a large block, so it ends the mosaic as a plain row.
            return MosaicBlock(shape: chunk.count == 3 ? pattern[index % pattern.count] : .row, photos: chunk)
        }
    }
}

/// One block of the mosaic, laid out from the side of a small tile.
private struct MosaicRow: View {
    let block: MosaicBlock
    let small: CGFloat
    let open: (Photo) -> Void

    private var large: CGFloat { 2 * small + mosaicGap }

    var body: some View {
        HStack(alignment: .top, spacing: mosaicGap) {
            switch block.shape {
            case .largeLeading:
                tile(block.photos[0], side: large, points: large)
                stack(block.photos[1], block.photos[2])
            case .largeTrailing:
                stack(block.photos[0], block.photos[1])
                tile(block.photos[2], side: large, points: large)
            case .row:
                ForEach(block.photos) { photo in
                    smallTile(photo)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stack(_ top: Photo, _ bottom: Photo) -> some View {
        VStack(spacing: mosaicGap) {
            smallTile(top)
            smallTile(bottom)
        }
    }

    /// Small tiles ask for the rendition the profile grid uses, so the two share one cache entry.
    private func smallTile(_ photo: Photo) -> some View {
        tile(photo, side: small, points: PhotoImage.screenWidth / 3)
    }

    private func tile(_ photo: Photo, side: CGFloat, points: CGFloat) -> some View {
        Button {
            open(photo)
        } label: {
            PhotoImage(photo: photo, size: .cropped(points: points, aspect: 1))
                .frame(width: side, height: side)
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel("Photo, \(photo.localDay.title)")
        .accessibilityIdentifier("explore.tile")
    }
}

/// A suggestion or a search result: cover, title and one line of detail.
private struct SearchRow: View {
    let cover: Photo
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PhotoImage(photo: cover, size: .cropped(points: 44, aspect: 1))
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(.primary)
                    Text(detail)
                        .scaledFont(size: 12)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityIdentifier("search.result")
    }
}
