import Foundation
import PondCore

/// Something the search field can find: a place, a trip, a year or a month.
public struct SearchResult: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case place, trip, year, month
    }

    public let id: String
    public let kind: Kind
    public let title: String
    /// Tells apart results that share a title, such as two trips to the same city.
    public let subtitle: String?
    public let photoCount: Int
    public let cover: Photo
}

/// Search over a library, plus the shuffled grid shown before anything is typed.
public struct SearchIndex: Sendable {
    private struct Entry: Sendable {
        let result: SearchResult
        /// The title's words, lowercased and stripped of diacritics.
        let words: [Substring]
        /// `words` joined by single spaces.
        let phrase: String
        let photos: [Photo]
    }

    private let library: PhotoLibrary
    private let entries: [Entry]
    private let photosByID: [String: [Photo]]
    /// One photo per burst with its Explore weight.
    private let shots: [(photo: Photo, weight: Double)]

    public init(library: PhotoLibrary) {
        var entries: [Entry] = []
        func add(_ kind: SearchResult.Kind, _ key: String, title: String, subtitle: String? = nil, photos: [Photo]) {
            guard let cover = library.cover(of: photos) else { return }
            let words = SearchIndex.words(in: title)
            entries.append(Entry(
                result: SearchResult(
                    id: "\(kind.rawValue):\(key)", kind: kind, title: title, subtitle: subtitle,
                    photoCount: photos.count, cover: cover
                ),
                words: words,
                phrase: words.joined(separator: " "),
                photos: photos
            ))
        }

        for place in library.places {
            add(.place, place.name, title: place.name, photos: library.photos(inPlace: place.name))
        }
        for trip in library.trips {
            let month = library.localDay(of: trip.photos[0]).monthTitle
            add(.trip, trip.id.rawValue, title: trip.name, subtitle: month, photos: trip.photos)
        }
        for (year, days) in Dictionary(grouping: library.days, by: \.year).sorted(by: { $0.key < $1.key }) {
            add(.year, String(year), title: String(year), photos: days.flatMap(library.photos(on:)))
            for (month, days) in Dictionary(grouping: days, by: \.month).sorted(by: { $0.key < $1.key }) {
                add(.month, "\(year)-\(month)", title: days[0].monthTitle, photos: days.flatMap(library.photos(on:)))
            }
        }

        self.library = library
        self.entries = entries
        self.photosByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.result.id, $0.photos) })
        // A forty-photo afternoon should not own forty tiles: each moment counts for about the
        // square root of its size.
        self.shots = library.moments.flatMap { moment -> [(photo: Photo, weight: Double)] in
            let shots = library.removingBurstDuplicates(from: moment.photos)
            return shots.map { ($0, 1 / Double(shots.count).squareRoot()) }
        }
    }

    /// Results whose title contains every word of `text`, ignoring case and diacritics.
    /// Exact titles first, then titles starting with the query, then word starts, then any
    /// substring; within a tier, the result with more photos wins.
    public func query(_ text: String) -> [SearchResult] {
        let terms = SearchIndex.words(in: text)
        guard !terms.isEmpty else { return [] }
        let phrase = terms.joined(separator: " ")
        let ranked = entries.compactMap { entry -> (tier: Int, result: SearchResult)? in
            guard terms.allSatisfy({ entry.phrase.contains($0) }) else { return nil }
            let tier: Int
            if entry.phrase == phrase {
                tier = 0
            } else if entry.phrase.hasPrefix(phrase) {
                tier = 1
            } else if terms.allSatisfy({ term in entry.words.contains { $0.hasPrefix(term) } }) {
                tier = 2
            } else {
                tier = 3
            }
            return (tier, entry.result)
        }
        return ranked.sorted {
            ($0.tier, $1.result.photoCount, $0.result.title, $0.result.id) < ($1.tier, $0.result.photoCount, $1.result.title, $1.result.id)
        }.map(\.result)
    }

    /// The result's photos, oldest first.
    public func photos(for result: SearchResult) -> [Photo] {
        photosByID[result.id] ?? []
    }

    /// The timeline posts that hold the result's photos, oldest first.
    public func posts(for result: SearchResult) -> [Post] {
        library.timelinePosts(containing: photos(for: result))
    }

    /// Every distinct shot (one photo per burst) in a shuffle that is stable for `seed`.
    public func exploreGrid(seed: UInt64) -> [Photo] {
        var rng = SeededRandom(seed: seed)
        return shots.weightedSample(shots.count, using: &rng, weight: \.weight).map(\.photo)
    }

    /// "São Paulo, Brazil" becomes ["sao", "paulo", "brazil"].
    private static func words(in text: String) -> [Substring] {
        // Latin-ASCII first: ø, ł, đ and ð are letters of their own rather than a letter plus
        // a mark, so diacritic folding alone leaves "Tromsø" unreachable from "tromso".
        (text.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? text)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
    }
}
