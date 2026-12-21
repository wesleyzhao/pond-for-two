import Foundation
@testable import InstaDuckCore
import PondCore

/// A made-up city with a fixed UTC offset (no daylight saving, to keep the arithmetic readable).
struct City {
    let place: String?
    let coordinate: Coordinate?
    let utcOffset: Int

    init(_ place: String?, _ latitude: Double, _ longitude: Double, utc hours: Int) {
        self.place = place
        self.coordinate = Coordinate(latitude: latitude, longitude: longitude)
        self.utcOffset = hours * 3600
    }

    private init(utc hours: Int) {
        place = nil
        coordinate = nil
        utcOffset = hours * 3600
    }

    static let portland = City("Portland, OR", 45.52, -122.68, utc: -8)
    /// 10 km from Portland: a different place, the same home.
    static let beaverton = City("Beaverton, OR", 45.49, -122.80, utc: -8)
    /// 70 km from Portland: a day out, but not far enough to be a trip.
    static let salem = City("Salem, OR", 44.94, -123.04, utc: -8)
    static let vancouver = City("Vancouver, Canada", 49.28, -123.12, utc: -8)
    static let lisbon = City("Lisbon, Portugal", 38.72, -9.14, utc: 1)
    static let sintra = City("Sintra, Portugal", 38.80, -9.38, utc: 1)
    static let evora = City("Évora, Portugal", 38.57, -7.91, utc: 1)
    static let saoPaulo = City("São Paulo, Brazil", -23.55, -46.63, utc: -3)
    /// Photos with no GPS, taken on a Portland clock.
    static let nowhere = City(utc: -8)
}

/// The instant at which a wall clock in a zone `utc` hours from Greenwich shows the given time.
func instant(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, utc hours: Int = -8) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: hours * 3600)!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

/// Builds synthetic manifests. Keys are sequential, so the same calls always give the same library.
struct LibraryBuilder {
    private(set) var photos: [Photo] = []
    /// `addedAt` for photos that do not say otherwise.
    var importedAt = instant(2026, 11, 30)

    /// Adds one photo per entry of `offsets` (seconds after the given local wall-clock time).
    @discardableResult
    mutating func add(
        _ city: City, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0,
        offsets: [TimeInterval], added: Date? = nil
    ) -> [Photo] {
        let start = instant(year, month, day, hour, minute, utc: city.utcOffset / 3600)
        let batch = offsets.enumerated().map { index, offset in
            Photo(
                key: PhotoKey(String(format: "p%04d", photos.count + index)),
                baseURL: "demo://photo/\(photos.count + index)",
                width: index.isMultiple(of: 2) ? 3024 : 4032,
                height: index.isMultiple(of: 2) ? 4032 : 3024,
                takenAt: start.addingTimeInterval(offset),
                utcOffset: city.utcOffset,
                addedAt: added ?? importedAt,
                coordinate: city.coordinate,
                place: city.place
            )
        }
        photos += batch
        return batch
    }

    /// Adds `count` photos five minutes apart.
    @discardableResult
    mutating func add(
        _ city: City, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0,
        count: Int = 1, added: Date? = nil
    ) -> [Photo] {
        add(city, year, month, day, hour, minute, offsets: (0..<count).map { TimeInterval($0) * 300 }, added: added)
    }

    var manifest: Manifest {
        Manifest(version: "fixture", generatedAt: importedAt, albums: [], photos: photos)
    }

    var library: PhotoLibrary { PhotoLibrary(manifest: manifest) }
}

/// Two and a half years of a made-up couple living in Portland.
enum LibraryFixture {
    /// Saturday noon in Portland. Tests pass this as "now"; nothing reads the real clock.
    static let now = instant(2026, 12, 19)
    static let pacific = TimeZone(secondsFromGMT: -8 * 3600)!

    /// Takes of three shots: three, two and one.
    static let burstOffsets: [TimeInterval] = [0, 3, 6, 60, 63, 300]
    /// 25 photos in runs of 6, 9 and 10, a minute apart inside a run and half an hour between runs.
    static let bigMomentOffsets: [TimeInterval] =
        (0..<6).map { TimeInterval($0) * 60 }
        + (0..<9).map { 2400 + TimeInterval($0) * 60 }
        + (0..<10).map { 5000 + TimeInterval($0) * 60 }

    static let library = builder.library

    static let builder: LibraryBuilder = {
        var b = LibraryBuilder()

        // Everyday life: something every Saturday evening, mostly in Portland.
        // The two Saturdays spent abroad (see the trips below) are skipped.
        let abroad = [instant(2025, 6, 14, 18), instant(2026, 3, 7, 18)]
        for week in 0..<130 {
            let saturday = instant(2024, 6, 1, 18).addingTimeInterval(TimeInterval(week) * 7 * 86400)
            guard !abroad.contains(saturday) else { continue }
            let c = Calendar(identifier: .gregorian).dateComponents(in: pacific, from: saturday)
            b.add(week.isMultiple(of: 5) ? .beaverton : .portland, c.year!, c.month!, c.day!, 18, count: week % 4 + 1)
        }

        b.add(.portland, 2025, 2, 9, 10, offsets: burstOffsets)
        b.add(.nowhere, 2025, 3, 3, 9, count: 3)
        // One photo without GPS in the middle of a located moment.
        b.add(.portland, 2025, 3, 10, 12, count: 2)
        b.add(.nowhere, 2025, 3, 10, 12, 12)
        b.add(.portland, 2025, 3, 10, 12, 20)
        b.add(.portland, 2025, 5, 18, 14, offsets: bigMomentOffsets)
        b.add(.beaverton, 2025, 9, 7, 11, count: 11)

        // A week in Portugal.
        for day in 10...12 {
            b.add(.lisbon, 2025, 6, day, 10, count: 4)
            b.add(.lisbon, 2025, 6, day, 16, count: 3)
        }
        b.add(.sintra, 2025, 6, 13, 11, count: 6)
        b.add(.evora, 2025, 6, 14, 12, count: 5)
        b.add(.evora, 2025, 6, 15, 12, count: 5)
        b.add(.lisbon, 2025, 6, 16, 9, count: 3)

        for day in 5...8 {
            b.add(.saoPaulo, 2026, 3, day, 13, count: 5)
        }

        // One busy afternoon in Vancouver is a trip; three photos on the way through are not, and
        // neither is a busy afternoon in Salem, which is too close to home.
        b.add(.vancouver, 2026, 8, 16, 13, count: 9)
        b.add(.vancouver, 2025, 10, 5, 13, count: 3)
        b.add(.salem, 2026, 9, 13, 13, count: 9)

        // December 19th in earlier years; the second sits half an hour before local midnight,
        // which is already the 20th in UTC.
        b.add(.portland, 2024, 12, 19, 12, count: 3)
        b.add(.portland, 2025, 12, 19, 23, 30, offsets: [0, 600])

        // The only photos that arrived after the big import.
        b.add(.portland, 2026, 12, 17, 19, count: 3, added: instant(2026, 12, 18, 8))
        return b
    }()
}
