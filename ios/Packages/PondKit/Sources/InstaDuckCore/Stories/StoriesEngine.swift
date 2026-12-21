import Foundation
import PondCore

/// One circle in the stories tray.
public struct StoryReel: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case onThisDay, thisWeek, new, trip, month, place, day, favorites
    }

    public static let minPhotos = 3
    public static let maxPhotos = 10

    /// Starts with the viewer's local day, so yesterday's "seen" state never carries over.
    public let id: String
    public let kind: Kind
    public let title: String
    public let subtitle: String?
    public let cover: Photo
    /// 3...10 photos, oldest first, one per burst.
    public let photos: [Photo]
}

/// Picks the day's reels. The selection is a pure function of the viewer's local day, what they
/// liked and what arrived this week, so it changes overnight. To hold still all day it has to be
/// given the same likes all day: `InstaDuckModel` passes the ones the day's first tray was dealt from.
public enum StoriesEngine {
    static let minReels = 5
    static let thisWeekRadius = 3
    static let newWindow: TimeInterval = 7 * 86400
    static let favoritesMinLikes = 4
    static let frequentPlaceMinPhotos = 12
    static let frequentPlaceMinDays = 3

    static let highlightMaxPhotos = 30

    /// A whole trip as a reel that never expires, for the profile's highlights row: one take
    /// per shot, thinned evenly when the trip is longer than a reel should be.
    public static func highlight(for trip: Trip, in library: PhotoLibrary) -> StoryReel {
        let shots = library.removingBurstDuplicates(from: trip.photos)
        let stride = max(1, Int((Double(shots.count) / Double(highlightMaxPhotos)).rounded(.up)))
        let photos = shots.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
        return StoryReel(
            id: "highlight:\(trip.id)", kind: .trip, title: trip.name,
            subtitle: library.localDay(of: trip.photos[0]).monthTitle, cover: trip.cover,
            photos: photos.isEmpty ? [trip.cover] : photos
        )
    }

    public static func reels(
        library: PhotoLibrary, now: Date, timeZone: TimeZone, likedKeys: Set<PhotoKey>, lastVisit: Date?
    ) -> [StoryReel] {
        let today = ViewerClock(now: now, timeZone: timeZone).today
        var tray = Tray(library: library, today: today, likedKeys: likedKeys)

        let liked = likedKeys.compactMap(library.photo(for:)).sorted { ($0.takenAt, $0.key) < ($1.takenAt, $1.key) }
        let enoughLikes = liked.count >= favoritesMinLikes
        if enoughLikes { tray.holdForFavorites(liked) }

        func memories(_ title: String, daysOff: ClosedRange<Int>) -> [Candidate] {
            var daysByYearsAgo: [Int: [DayStamp]] = [:]
            for day in library.days {
                let memory = day.anniversary(seenOn: today)
                if memory.yearsAgo >= 1, daysOff.contains(memory.daysOff) {
                    daysByYearsAgo[memory.yearsAgo, default: []].append(day)
                }
            }
            return daysByYearsAgo.map { years, days in
                Candidate(title: title, subtitle: yearsAgo(years), photos: days.flatMap(library.photos(on:)))
            }
        }
        tray.add(.onThisDay, from: memories("On this day", daysOff: 0...0))
        // Most dates have no exact anniversary in a young library; the days around it are the
        // next best memory, exactly as in the feed.
        if tray.reels.isEmpty {
            tray.add(.thisWeek, from: memories("This week", daysOff: 1...thisWeekRadius))
        }

        // On first launch the whole library is new to the viewer, which makes none of it news.
        if lastVisit != nil {
            let added = library.photos.filter { now.timeIntervalSince($0.addedAt) <= newWindow && $0.addedAt <= now }
            if added.count < FeedEngine.bulkImportSize {
                tray.add(.new, from: [Candidate(title: "New", subtitle: "Added this week", photos: added)])
            }
        }

        let trips = library.trips.map { trip in
            Candidate(title: trip.name, subtitle: library.localDay(of: trip.photos[0]).monthTitle, photos: trip.photos)
        }
        tray.add(.trip, from: trips, count: 2)

        let sameMonth = library.days.filter { $0.month == today.month && $0.year < today.year }
        tray.add(.month, from: Dictionary(grouping: sameMonth, by: \.year).map { year, days in
            Candidate(title: days[0].monthTitle, subtitle: yearsAgo(today.year - year), photos: days.flatMap(library.photos(on:)))
        })

        let regulars = library.places.filter {
            $0.photoCount >= frequentPlaceMinPhotos && $0.dayCount >= frequentPlaceMinDays
        }
        tray.add(.place, from: regulars.map { place in
            Candidate(title: place.name.placeCity, subtitle: "\(place.photoCount) photos", photos: library.photos(inPlace: place.name))
        })

        let days = library.days.map { day -> Candidate in
            let photos = library.photos(on: day)
            let place = photos.compactMap(library.place(for:)).mostCommon
            return Candidate(title: day.title, subtitle: place?.placeCity, photos: photos)
        }
        tray.add(.day, from: days)

        // Favorites closes the tray, but whether it exists decides how many extra days are needed
        // to reach the minimum, so it is built before them and appended after.
        let favorites = enoughLikes
            ? tray.reel(.favorites, Candidate(title: "Favorites", subtitle: nil, photos: liked))
            : nil
        tray.add(.day, from: days, count: minReels - tray.reels.count - (favorites == nil ? 0 : 1))
        return tray.reels + (favorites.map { [$0] } ?? [])
    }

    private static func yearsAgo(_ years: Int) -> String {
        years == 1 ? "1 year ago" : "\(years) years ago"
    }
}

private struct Candidate {
    let title: String
    let subtitle: String?
    let photos: [Photo]
}

/// The reels chosen so far and the shots they used. A shot is in at most one reel per day, in
/// one take: counting photos instead would let two takes of one shot into two reels.
private struct Tray {
    let library: PhotoLibrary
    let today: DayStamp
    let likedKeys: Set<PhotoKey>
    private(set) var reels: [StoryReel] = []
    private var usedShots = Set<Int>()
    private var shotsHeldForFavorites = Set<Int>()

    init(library: PhotoLibrary, today: DayStamp, likedKeys: Set<PhotoKey>) {
        self.library = library
        self.today = today
        self.likedKeys = likedKeys
    }

    /// Keeps three liked shots out of every other reel. Those reels are built first and lean
    /// towards liked photos, so a handful of likes in one trip would otherwise all go to the
    /// trip's reel and leave Favorites without enough to exist.
    mutating func holdForFavorites(_ liked: [Photo]) {
        var rng = SeededRandom(today, StoryReel.Kind.favorites.rawValue)
        shotsHeldForFavorites = Set(
            library.removingBurstDuplicates(from: liked)
                .weightedSample(StoryReel.minPhotos, using: &rng, weight: { _ in 1 })
                .compactMap(library.shot(of:))
        )
    }

    /// Appends the first `count` candidates, in an order shuffled for today, that still have
    /// enough unused photos for a reel.
    mutating func add(_ kind: StoryReel.Kind, from candidates: [Candidate], count: Int = 1) {
        guard count > 0 else { return }
        // Shuffled per kind and offset by how many reels exist, so asking for more days later
        // continues with different ones. Sorted first because some callers build from a dictionary.
        var rng = SeededRandom(today, kind.rawValue, reels.count)
        let ordered = candidates.filter { !$0.photos.isEmpty }
            .sorted { ($0.title, $0.photos[0].key) < ($1.title, $1.photos[0].key) }
        var added = 0
        for candidate in ordered.weightedSample(ordered.count, using: &rng, weight: { _ in 1 }) {
            if added == count { break }
            if let reel = reel(kind, candidate) {
                reels.append(reel)
                added += 1
            }
        }
    }

    /// Builds a reel from the candidate's unused photos, or nil when fewer than three are left.
    mutating func reel(_ kind: StoryReel.Kind, _ candidate: Candidate) -> StoryReel? {
        var photos = library.removingBurstDuplicates(from: candidate.photos).filter { photo in
            guard let shot = library.shot(of: photo) else { return false }
            return !usedShots.contains(shot) && (kind == .favorites || !shotsHeldForFavorites.contains(shot))
        }
        guard photos.count >= StoryReel.minPhotos else { return nil }
        if photos.count > StoryReel.maxPhotos {
            var rng = SeededRandom(today, kind.rawValue, candidate.title, photos[0].key)
            photos = photos
                .weightedSample(StoryReel.maxPhotos, using: &rng) { likedKeys.contains($0.key) ? 3 : 1 }
                .sorted { ($0.takenAt, $0.key) < ($1.takenAt, $1.key) }
        }
        usedShots.formUnion(photos.compactMap(library.shot(of:)))
        return StoryReel(
            id: "\(today)/\(kind.rawValue)/\(photos[0].key)",
            kind: kind,
            title: candidate.title,
            subtitle: candidate.subtitle,
            cover: photos.first { likedKeys.contains($0.key) } ?? photos[0],
            photos: photos
        )
    }
}
