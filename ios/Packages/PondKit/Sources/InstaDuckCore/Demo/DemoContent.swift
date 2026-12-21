import Foundation
import PondCore

/// A made-up couple and library, so screenshots and UI tests never touch real photos.
/// Everything is a pure function of `now` and the time zone.
public enum DemoContent {
    public static let me = MemberID("juno")
    public static let partner = MemberID("miles")

    public static let session = Session(
        baseURL: URL(string: "demo://local")!, invite: Invite("demo.demo")!, me: me
    )

    /// About 90 photos: a six-day trip, weekends away, days at home, and photos taken on today's
    /// date one and two years ago. Photo URLs are `demo://photo/<n>?hue=<0-359>&label=<place>`,
    /// which the app draws itself.
    public static func manifest(now: Date, timeZone: TimeZone = .current) -> Manifest {
        let today = startOfToday(now: now, timeZone: timeZone)
        let calendar = Photo.utcCalendar
        var random = SeededRandom("demo-library")
        var photos: [Photo] = []

        for scene in scenes {
            let day: Date
            switch scene.day {
            case .daysAgo(let days): day = today.addingTimeInterval(-86_400 * Double(days))
            case .yearsAgo(let years): day = calendar.date(byAdding: .year, value: -years, to: today) ?? today
            }
            let place = scene.place
            var taken = day.addingTimeInterval(scene.hour * 3600 - Double(place.utcOffset))
            for index in 0..<scene.count {
                if index > 0 {
                    taken += index < scene.burst ? 2 : Double(Int.random(in: 45...540, using: &random))
                }
                let number = photos.count + 1
                let size = sizes[Int.random(in: 0..<sizes.count, using: &random)]
                let hue = (place.hue + Int.random(in: 0...24, using: &random)) % 360
                let label = scene.located ? place.name : "At home"
                let encodedLabel = label.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                photos.append(Photo(
                    key: PhotoKey(String(format: "demo_%03d", number)),
                    baseURL: "demo://photo/\(number)?hue=\(hue)&label=\(encodedLabel)",
                    width: size.width, height: size.height,
                    takenAt: taken, utcOffset: place.utcOffset,
                    addedAt: min(now, taken.addingTimeInterval(5400)),
                    coordinate: scene.located ? Coordinate(
                        latitude: place.latitude + Double.random(in: -0.008...0.008, using: &random),
                        longitude: place.longitude + Double.random(in: -0.008...0.008, using: &random)
                    ) : nil,
                    place: scene.located ? place.name : nil,
                    liveDurationMs: number % 9 == 0 ? 1800 + 100 * (number % 7) : nil
                ))
            }
        }

        let day = calendar.dateComponents([.year, .month, .day], from: today)
        return Manifest(
            version: String(format: "demo-%04d%02d%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0),
            generatedAt: now,
            albums: [Manifest.Album(id: "demo-album", title: "Juno & Miles", count: photos.count)],
            photos: photos
        )
    }

    /// The couple's profile. Avatars are photos from the demo library.
    public static func space(now: Date) -> Space {
        let year = Photo.utcCalendar.component(.year, from: now)
        return Space(
            id: session.invite.spaceID, name: "Juno & Miles", handle: "junoandmiles",
            bio: "Two people, one camera roll.", avatarKey: "demo_042",
            anniversary: DayStamp(year: year - 4, month: 3, day: 9),
            members: [
                Member(id: me, name: "Juno", handle: "juno", avatarKey: "demo_071"),
                Member(id: partner, name: "Miles", handle: "miles", avatarKey: "demo_023"),
            ]
        )
    }

    /// Midnight of today's calendar date as seen in `timeZone`, expressed in UTC. Scenes are
    /// laid out as plain dates from here, so "on this day" lines up with the device's date.
    private static func startOfToday(now: Date, timeZone: TimeZone) -> Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        let day = local.dateComponents([.year, .month, .day], from: now)
        return Photo.utcCalendar.date(from: day) ?? now
    }

    private struct Place {
        let name: String
        let latitude: Double
        let longitude: Double
        let utcOffset: Int
        let hue: Int
    }

    private enum Day {
        case daysAgo(Int)
        /// Today's month and day, this many years back.
        case yearsAgo(Int)
    }

    private struct Scene {
        let day: Day
        /// Local hour of the first photo.
        let hour: Double
        let place: Place
        let count: Int
        /// How many photos at the start are seconds apart.
        var burst = 0
        var located = true
    }

    private static let sizes: [(width: Int, height: Int)] = [
        (3024, 4032), (3024, 4032), (3024, 4032), (4032, 3024), (4032, 3024), (3024, 3024),
    ]

    private static let brooklyn = Place(name: "Brooklyn, NY", latitude: 40.68, longitude: -73.97, utcOffset: -18_000, hue: 18)
    private static let hudson = Place(name: "Hudson, NY", latitude: 42.25, longitude: -73.79, utcOffset: -18_000, hue: 95)
    private static let lisbon = Place(name: "Lisbon, Portugal", latitude: 38.72, longitude: -9.14, utcOffset: 3600, hue: 40)
    private static let sintra = Place(name: "Sintra, Portugal", latitude: 38.80, longitude: -9.39, utcOffset: 3600, hue: 140)
    private static let tokyo = Place(name: "Tokyo, Japan", latitude: 35.68, longitude: 139.76, utcOffset: 32_400, hue: 215)
    private static let kyoto = Place(name: "Kyoto, Japan", latitude: 35.01, longitude: 135.77, utcOffset: 32_400, hue: 345)
    private static let nara = Place(name: "Nara, Japan", latitude: 34.68, longitude: 135.83, utcOffset: 32_400, hue: 120)
    private static let osaka = Place(name: "Osaka, Japan", latitude: 34.69, longitude: 135.50, utcOffset: 32_400, hue: 280)

    private static let scenes: [Scene] = [
        // On this day.
        Scene(day: .yearsAgo(2), hour: 12, place: lisbon, count: 3),
        Scene(day: .yearsAgo(1), hour: 12, place: brooklyn, count: 4),
        // An older afternoon at home.
        Scene(day: .daysAgo(500), hour: 15, place: brooklyn, count: 4),
        // A weekend in Portugal.
        Scene(day: .daysAgo(300), hour: 11, place: lisbon, count: 5),
        Scene(day: .daysAgo(300), hour: 17.5, place: lisbon, count: 3, burst: 3),
        Scene(day: .daysAgo(299), hour: 13, place: sintra, count: 4),
        Scene(day: .daysAgo(220), hour: 20, place: brooklyn, count: 2, located: false),
        // Six days in Japan.
        Scene(day: .daysAgo(160), hour: 15, place: tokyo, count: 3),
        Scene(day: .daysAgo(160), hour: 20.5, place: tokyo, count: 2),
        Scene(day: .daysAgo(159), hour: 10, place: tokyo, count: 11, burst: 3),
        Scene(day: .daysAgo(158), hour: 9, place: kyoto, count: 12),
        Scene(day: .daysAgo(158), hour: 19, place: kyoto, count: 2),
        Scene(day: .daysAgo(157), hour: 11, place: kyoto, count: 4),
        Scene(day: .daysAgo(156), hour: 10, place: nara, count: 5, burst: 4),
        Scene(day: .daysAgo(155), hour: 12, place: osaka, count: 3),
        Scene(day: .daysAgo(155), hour: 19, place: osaka, count: 2),
        // Around home since. Nothing is newer than two days, so no photo is ever in the future
        // whichever time zone the device is in.
        Scene(day: .daysAgo(110), hour: 15, place: hudson, count: 3),
        Scene(day: .daysAgo(75), hour: 9, place: brooklyn, count: 4),
        Scene(day: .daysAgo(40), hour: 16, place: brooklyn, count: 3, located: false),
        Scene(day: .daysAgo(24), hour: 12, place: brooklyn, count: 1),
        Scene(day: .daysAgo(9), hour: 14, place: hudson, count: 6, burst: 3),
        Scene(day: .daysAgo(4), hour: 10, place: brooklyn, count: 2, located: false),
        Scene(day: .daysAgo(2), hour: 18.5, place: brooklyn, count: 3),
    ]
}
