import XCTest
@testable import InstaDuckCore
import PondCore

final class StoriesTests: XCTestCase {
    private let library = LibraryFixture.library
    private let yesterday = instant(2026, 12, 18, 0)

    private func reels(
        now: Date = LibraryFixture.now, likedKeys: Set<PhotoKey> = [], lastVisit: Date? = instant(2026, 12, 18, 0),
        in library: PhotoLibrary? = nil
    ) -> [StoryReel] {
        StoriesEngine.reels(
            library: library ?? self.library, now: now, timeZone: LibraryFixture.pacific,
            likedKeys: likedKeys, lastVisit: lastVisit
        )
    }

    /// One liked photo from each of the first few timeline posts.
    private var someLikes: Set<PhotoKey> { Set(library.timeline.prefix(6).map { $0.photos[0].key }) }

    func testTrayHasEveryKindInOrderWhenTheLibraryAllows() {
        let tray = reels(likedKeys: someLikes)
        XCTAssertEqual(tray.map(\.kind), [.onThisDay, .new, .trip, .trip, .month, .place, .day, .favorites])

        // Only 2024 has three photos on December 19th; 2025 has two, which is no reel.
        XCTAssertEqual(tray[0].title, "On this day")
        XCTAssertEqual(tray[0].subtitle, "2 years ago")
        XCTAssertEqual(tray[0].photos.map(\.localDay), Array(repeating: DayStamp(year: 2024, month: 12, day: 19), count: 3))

        XCTAssertEqual(tray[1].title, "New")
        XCTAssertEqual(tray[1].photos.map(\.addedAt), Array(repeating: instant(2026, 12, 18, 8), count: 3))

        let trips = Dictionary(uniqueKeysWithValues: library.trips.map { ($0.name, $0) })
        for reel in tray[2...3] {
            XCTAssertTrue(reel.photos.allSatisfy { trips[reel.title]?.photos.contains($0) ?? false }, reel.title)
        }
        XCTAssertNotEqual(tray[2].title, tray[3].title)

        XCTAssertTrue(["December 2024", "December 2025"].contains(tray[4].title))
        XCTAssertTrue(tray[4].photos.allSatisfy { $0.localDay.month == 12 && "December \($0.localDay.year)" == tray[4].title })
        XCTAssertEqual(tray[4].subtitle, tray[4].title == "December 2025" ? "1 year ago" : "2 years ago")

        XCTAssertTrue(tray[5].photos.allSatisfy { library.place(for: $0)?.hasPrefix(tray[5].title + ",") ?? false })
        XCTAssertEqual(Set(tray[6].photos.map(\.localDay)).count, 1)
        XCTAssertEqual(tray[6].title, tray[6].photos[0].localDay.title)
        XCTAssertEqual(tray[7].title, "Favorites")
        XCTAssertTrue(tray[7].photos.allSatisfy { someLikes.contains($0.key) })
    }

    func testReelsHoldThreeToTenDistinctShotsInDateOrder() {
        for day in 1...28 {
            let now = instant(2026, 11, day)
            let tray = reels(now: now, likedKeys: someLikes)
            XCTAssertTrue((5...8).contains(tray.count), "\(tray.count) reels on November \(day)")
            XCTAssertEqual(Set(tray.map(\.id)).count, tray.count)

            let all = tray.flatMap(\.photos)
            XCTAssertEqual(Set(all.map(\.key)).count, all.count, "a photo is in at most one reel per day")
            // No two takes of one shot anywhere in the tray.
            XCTAssertEqual(library.removingBurstDuplicates(from: all.sorted { $0.takenAt < $1.takenAt }).count, all.count)

            for reel in tray {
                XCTAssertTrue((3...10).contains(reel.photos.count), reel.id)
                XCTAssertEqual(reel.photos.map(\.takenAt), reel.photos.map(\.takenAt).sorted(), reel.id)
                XCTAssertTrue(reel.photos.contains(reel.cover))
                XCTAssertTrue(reel.id.hasPrefix(DayStamp(year: 2026, month: 11, day: day).description), reel.id)
            }
        }
    }

    func testSameLocalDayGivesTheSameTrayAndTheNextDayAnotherOne() {
        let morning = reels(now: instant(2026, 12, 19, 7))
        let night = reels(now: instant(2026, 12, 19, 23))
        XCTAssertEqual(morning, night)

        let tomorrow = reels(now: instant(2026, 12, 20, 7))
        XCTAssertTrue(Set(morning.map(\.id)).isDisjoint(with: tomorrow.map(\.id)), "yesterday's reels expire")
        let shared = Set(morning.flatMap(\.photos)).intersection(tomorrow.flatMap(\.photos)).count
        XCTAssertLessThan(shared, morning.flatMap(\.photos).count / 2)

        // The day is the viewer's: the same instant is already the 20th for someone in Seoul.
        let late = instant(2026, 12, 19, 20)
        let seoul = StoriesEngine.reels(library: library, now: late, timeZone: TimeZone(secondsFromGMT: 9 * 3600)!, likedKeys: [], lastVisit: yesterday)
        XCTAssertTrue(seoul.allSatisfy { $0.id.hasPrefix("2026-12-20") })
    }

    func testNewNeedsAPreviousVisitAndIsNotABulkImport() {
        XCTAssertFalse(reels(lastVisit: nil).contains { $0.kind == .new })
        // The day after the import, every photo in the library was added this week.
        XCTAssertFalse(reels(now: instant(2026, 12, 1), lastVisit: instant(2026, 11, 29)).contains { $0.kind == .new })
        // Nine days on, the three late arrivals are no longer news.
        XCTAssertFalse(reels(now: instant(2026, 12, 27)).contains { $0.kind == .new })
    }

    func testDaysAroundAnAnniversaryStandInForOnThisDay() throws {
        // Tuesday the 22nd has no photos in earlier years; the 19th and 20th of 2024 and 2025 are close.
        let tray = reels(now: instant(2026, 12, 22))
        let first = try XCTUnwrap(tray.first)
        XCTAssertEqual(first.kind, .thisWeek)
        XCTAssertEqual(first.title, "This week")
        for photo in first.photos {
            let day = photo.localDay
            XCTAssertTrue(day.month == 12 && (19...25).contains(day.day) && day.year < 2026)
            XCTAssertEqual(first.subtitle, day.year == 2025 ? "1 year ago" : "2 years ago")
        }
        XCTAssertFalse(tray.contains { $0.kind == .onThisDay })
    }

    func testFavoritesNeedFourLikes() {
        let three = Set(someLikes.prefix(3))
        XCTAssertFalse(reels(likedKeys: three).contains { $0.kind == .favorites })
        XCTAssertEqual(reels(likedKeys: someLikes).last?.kind, .favorites)
    }

    func testFavoritesSurviveWhenEveryLikedPhotoSitsInOneTrip() {
        // The nine Vancouver photos fit in one reel, so on the days that trip is picked its reel
        // would take all four liked photos and leave Favorites with nothing.
        let vancouver = library.trips[2]
        let liked = Set(vancouver.photos.prefix(4).map(\.key))
        var tripDays = 0
        for day in 1...28 {
            let tray = reels(now: instant(2026, 11, day), likedKeys: liked)
            let favorites = tray.last
            XCTAssertEqual(favorites?.kind, .favorites, "November \(day)")
            XCTAssertTrue(favorites?.photos.allSatisfy { liked.contains($0.key) } ?? false)
            if tray.contains(where: { $0.title == "Vancouver" }) { tripDays += 1 }
            let all = tray.flatMap(\.photos).map(\.key)
            XCTAssertEqual(Set(all).count, all.count)
        }
        XCTAssertGreaterThan(tripDays, 5, "the trip's own reel still shows")
    }

    func testAnotherTakeOfALikedShotNeverAppearsInASecondReel() throws {
        // Liking the first take of a shot puts that take in Favorites; the reel for that day
        // must then not show the last take of the same shot.
        let moment = try XCTUnwrap(library.moments.first { $0.photos.count == LibraryFixture.burstOffsets.count })
        let liked = Set([moment.photos[0], moment.photos[3]].map(\.key)).union(someLikes.prefix(2))
        var favoritesWithATake = 0
        for day in 1...28 {
            // February: the burst moment is a candidate for the "February 2025" reel.
            let tray = reels(now: instant(2026, 2, day), likedKeys: liked)
            let all = tray.flatMap(\.photos).sorted { ($0.takenAt, $0.key) < ($1.takenAt, $1.key) }
            XCTAssertEqual(library.removingBurstDuplicates(from: all), all, "February \(day): two takes of one shot")
            if tray.last?.photos.contains(moment.photos[0]) ?? false { favoritesWithATake += 1 }
        }
        XCTAssertGreaterThan(favoritesWithATake, 0)
    }

    func testLongReelsAreSampledDownToTenAndLeanTowardsLikedPhotos() throws {
        let portugal = library.trips[0]
        // The last eight, so that a liked cover is never simply the first photo. Three of them
        // are held back for Favorites, which leaves five for the trip's own reel.
        let liked = Set(portugal.photos.suffix(8).map(\.key))
        var likedShown = 0, reelsSeen = 0
        for day in 1...28 {
            guard let reel = reels(now: instant(2026, 10, day), likedKeys: liked).first(where: { $0.title == "Portugal" }) else { continue }
            XCTAssertEqual(reel.photos.count, 10)
            XCTAssertEqual(reel.cover, reel.photos.first { liked.contains($0.key) } ?? reel.photos[0])
            likedShown += reel.photos.filter { liked.contains($0.key) }.count
            reelsSeen += 1
        }
        XCTAssertGreaterThan(reelsSeen, 5)
        // 5 of the 37 photos on offer are liked: a blind sample of ten would hold 1.35 of them on average.
        XCTAssertGreaterThan(Double(likedShown) / Double(reelsSeen), 2)
    }

    func testSmallLibraryGivesWhatItCan() {
        // Nine photos, but only three shots: each was taken three times.
        var b = LibraryBuilder()
        let takes = b.add(.portland, 2026, 5, 1, offsets: [0, 2, 4, 60, 62, 64, 120, 122, 124])
        b.add(.portland, 2026, 5, 2, count: 2)
        let tray = reels(in: b.library)
        XCTAssertEqual(tray.map(\.kind), [.day])
        XCTAssertEqual(tray[0].photos, [takes[2], takes[5], takes[8]])
        XCTAssertEqual(reels(in: PhotoLibrary(manifest: .empty)), [])
    }

    func testTrayIsFilledWithExtraDaysUpToFiveReels() {
        // No trips, no regular place, nothing from December: only single days to offer.
        var b = LibraryBuilder()
        for day in 1...7 { b.add(.nowhere, 2026, 5, day, count: 3) }
        // Four more photos, each alone on its day, so they can only ever appear in Favorites.
        let liked = Set((1...4).map { b.add(.nowhere, 2026, 6, $0)[0].key })
        let library = b.library
        let tray = reels(in: library)
        XCTAssertEqual(tray.map(\.kind), [.day, .day, .day, .day, .day])
        XCTAssertEqual(Set(tray.map(\.title)).count, 5)

        // Favorites takes the last of the five places.
        XCTAssertEqual(reels(likedKeys: liked, in: library).map(\.kind), [.day, .day, .day, .day, .favorites])
    }
}
