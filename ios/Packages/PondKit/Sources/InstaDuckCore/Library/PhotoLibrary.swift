import Foundation
import PondCore

/// The manifest, organised: moments, timeline posts, places, trips and the lookups the feed,
/// stories and search engines share. Built once per manifest and never mutated.
public struct PhotoLibrary: Sendable {
    /// The manifest version this was built from.
    public let version: String
    /// The shared albums the photos come from, in the order they were added.
    public let albums: [Manifest.Album]
    /// Every photo, oldest first.
    public let photos: [Photo]
    /// Oldest first.
    public let moments: [Moment]
    /// Oldest first. Every photo is in exactly one of these posts.
    public let timeline: [Post]
    /// Most photographed first.
    public let places: [PlaceSummary]
    /// Oldest first.
    public let trips: [Trip]
    /// Distinct local days with at least one photo, oldest first.
    public let days: [DayStamp]
    public let stats: LibraryStats

    private let indexByKey: [PhotoKey: Int]
    // The arrays below are parallel to `photos`.
    private let localDays: [DayStamp]
    private let effectivePlaces: [String?]
    private let postOfPhoto: [Int]
    private let burstOfPhoto: [Int]
    private let indicesByDay: [DayStamp: [Int]]
    private let indicesByPlace: [String: [Int]]

    public init(manifest: Manifest) {
        // A decoded manifest is unique by key; one assembled in code is not held to that.
        var keys = Set<PhotoKey>()
        let photos = manifest.photos.filter { keys.insert($0.key).inserted }
        // `Photo.localDay` goes through Calendar, so it is computed once per photo here and reused everywhere.
        let localDays = photos.map(\.localDay)

        var moments: [Moment] = []
        var momentRanges: [Range<Int>] = []
        var timeline: [Post] = []
        var effectivePlaces: [String?] = []
        var postOfPhoto: [Int] = []
        var burstOfPhoto: [Int] = []
        var burstCount = 0
        for range in Grouping.moments(in: photos) {
            let momentPhotos = Array(photos[range])
            let place = momentPhotos.compactMap(\.place).mostCommon
            moments.append(Moment(photos: momentPhotos, place: place, centroid: momentPhotos.compactMap(\.location).centroid))
            momentRanges.append(range)
            effectivePlaces.append(contentsOf: momentPhotos.map { $0.place ?? place })

            for burst in Grouping.bursts(in: momentPhotos) {
                burstOfPhoto.append(contentsOf: repeatElement(burstCount, count: burst.count))
                burstCount += 1
            }

            let gaps = zip(momentPhotos.dropFirst(), momentPhotos).map { $0.takenAt.timeIntervalSince($1.takenAt) }
            var start = range.lowerBound
            for size in Grouping.postSizes(gaps: gaps) {
                let postRange = start..<(start + size)
                postOfPhoto.append(contentsOf: repeatElement(timeline.count, count: size))
                timeline.append(Post(
                    kind: .moment,
                    photos: Array(photos[postRange]),
                    place: effectivePlaces[postRange].compactMap { $0 }.mostCommon
                ))
                start += size
            }
        }

        var indicesByDay: [DayStamp: [Int]] = [:]
        var indicesByPlace: [String: [Int]] = [:]
        for index in photos.indices {
            indicesByDay[localDays[index], default: []].append(index)
            if let place = effectivePlaces[index] {
                indicesByPlace[place, default: []].append(index)
            }
        }

        let cover = { (indices: [Int]) in photos[PhotoLibrary.coverIndex(of: indices, days: localDays)] }

        let places = indicesByPlace.map { name, indices in
            PlaceSummary(
                name: name,
                photoCount: indices.count,
                dayCount: Set(indices.map { localDays[$0] }).count,
                cover: cover(indices),
                centroid: indices.compactMap { photos[$0].location }.centroid,
                firstDate: photos[indices[0]].takenAt,
                lastDate: photos[indices[indices.count - 1]].takenAt
            )
        }.sorted { ($1.photoCount, $0.name) < ($0.photoCount, $1.name) }

        var trips: [Trip] = []
        let momentDays = momentRanges.map { Set(localDays[$0]) }
        if let home = TripDetector.home(of: moments, days: momentDays) {
            for run in TripDetector.runs(of: moments, home: home) {
                let range = momentRanges[run.lowerBound].lowerBound..<momentRanges[run.upperBound - 1].upperBound
                let dayCount = momentDays[run].reduce(into: Set<DayStamp>()) { $0.formUnion($1) }.count
                guard dayCount >= TripDetector.minDays || range.count >= TripDetector.minPhotos else { continue }
                trips.append(Trip(
                    name: TripDetector.name(places: effectivePlaces[range].compactMap { $0 }, start: localDays[range.lowerBound]),
                    photos: Array(photos[range]),
                    cover: cover(Array(range))
                ))
            }
        }

        self.version = manifest.version
        self.albums = manifest.albums
        self.photos = photos
        self.moments = moments
        self.timeline = timeline
        self.places = places
        self.trips = trips
        self.days = indicesByDay.keys.sorted()
        self.stats = LibraryStats(
            photoCount: photos.count,
            postCount: timeline.count,
            placeCount: places.count,
            dayCount: indicesByDay.count,
            firstDate: photos.first?.takenAt,
            lastDate: photos.last?.takenAt
        )
        self.indexByKey = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($1.key, $0) })
        self.localDays = localDays
        self.effectivePlaces = effectivePlaces
        self.postOfPhoto = postOfPhoto
        self.burstOfPhoto = burstOfPhoto
        self.indicesByDay = indicesByDay
        self.indicesByPlace = indicesByPlace
    }

    public func photo(for key: PhotoKey) -> Photo? {
        indexByKey[key].map { photos[$0] }
    }

    /// The photo's own place, else the place of the moment it belongs to.
    public func place(for photo: Photo) -> String? {
        indexByKey[photo.key].map { effectivePlaces[$0] } ?? photo.place
    }

    /// The timeline post that holds this photo.
    public func timelinePost(containing key: PhotoKey) -> Post? {
        timelineIndex(containing: key).map { timeline[$0] }
    }

    /// The timeline posts that hold any of `photos`, oldest first, each once.
    public func timelinePosts(containing photos: [Photo]) -> [Post] {
        Set(photos.compactMap { timelineIndex(containing: $0.key) }).sorted().map { timeline[$0] }
    }

    /// Photos taken on a local day, oldest first.
    public func photos(on day: DayStamp) -> [Photo] {
        (indicesByDay[day] ?? []).map { photos[$0] }
    }

    /// Photos whose place (see `place(for:)`) is `name`, oldest first.
    public func photos(inPlace name: String) -> [Photo] {
        (indicesByPlace[name] ?? []).map { photos[$0] }
    }

    /// Keeps one photo per burst, in the order given. The last take wins: people keep shooting
    /// until they are happy with the shot.
    public func removingBurstDuplicates(from photos: [Photo]) -> [Photo] {
        var lastTake: [Int: Int] = [:]
        for photo in photos {
            guard let index = indexByKey[photo.key] else { continue }
            lastTake[burstOfPhoto[index]] = max(index, lastTake[burstOfPhoto[index]] ?? index)
        }
        return photos.filter { photo in
            guard let index = indexByKey[photo.key] else { return true }
            return lastTake[burstOfPhoto[index]] == index
        }
    }

    /// The shot a photo is a take of: the same number for every photo of one burst.
    func shot(of photo: Photo) -> Int? {
        indexByKey[photo.key].map { burstOfPhoto[$0] }
    }

    func timelineIndex(containing key: PhotoKey) -> Int? {
        indexByKey[key].map { postOfPhoto[$0] }
    }

    /// `photo.localDay` without the Calendar round trip for photos of this library.
    func localDay(of photo: Photo) -> DayStamp {
        indexByKey[photo.key].map { localDays[$0] } ?? photo.localDay
    }

    /// A representative photo for a set: the middle one of its busiest day, which is usually the
    /// main event rather than the arrival or the trip home.
    func cover(of photos: [Photo]) -> Photo? {
        let indices = photos.compactMap { indexByKey[$0.key] }
        return indices.isEmpty ? photos.first : self.photos[PhotoLibrary.coverIndex(of: indices, days: localDays)]
    }

    /// `indices` must be non-empty and ascending.
    private static func coverIndex(of indices: [Int], days: [DayStamp]) -> Int {
        let byDay = Dictionary(grouping: indices) { days[$0] }
        let busiest = byDay.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }!.value
        return busiest[busiest.count / 2]
    }
}
