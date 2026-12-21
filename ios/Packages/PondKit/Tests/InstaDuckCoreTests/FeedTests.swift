import XCTest
@testable import InstaDuckCore
import PondCore

private extension FeedEntry {
    var post: Post? {
        if case .post(let post) = self { return post }
        return nil
    }
}

final class FeedTests: XCTestCase {
    private let library = LibraryFixture.library
    /// Midnight before the fixture's three late arrivals were added.
    private let yesterday = instant(2026, 12, 18, 0)

    private func context(
        now: Date = LibraryFixture.now, timeZone: TimeZone = LibraryFixture.pacific, refreshCount: Int = 0,
        lastVisit: Date? = nil, impressions: [Post.ID: FeedContext.Impression] = [:], likedKeys: Set<PhotoKey> = []
    ) -> FeedContext {
        FeedContext(now: now, timeZone: timeZone, refreshCount: refreshCount, lastVisit: lastVisit, impressions: impressions, likedKeys: likedKeys)
    }

    private func forYou(_ context: FeedContext, in library: PhotoLibrary? = nil) -> [FeedEntry] {
        FeedEngine.feed(library: library ?? self.library, mode: .forYou, context: context)
    }

    /// The curated posts above the divider and the rest below it.
    private func sections(_ feed: [FeedEntry]) -> (top: [Post], rest: [Post]) {
        let parts = feed.split(separator: .caughtUp, omittingEmptySubsequences: false)
        return (parts[0].compactMap(\.post), parts[1].compactMap(\.post))
    }

    // MARK: Timeline modes

    func testLatestAndOldestAreTheTimelineInBothDirections() {
        let oldest = FeedEngine.feed(library: library, mode: .oldest, context: context())
        let latest = FeedEngine.feed(library: library, mode: .latest, context: context())
        XCTAssertEqual(oldest.compactMap(\.post), library.timeline)
        XCTAssertEqual(latest, oldest.reversed())
        XCTAssertFalse(latest.contains(.caughtUp))
    }

    // MARK: Structure

    func testEveryTimelinePostAppearsExactlyOnceAndTheDividerOnce() {
        for refresh in 0..<20 {
            let feed = forYou(context(refreshCount: refresh, lastVisit: yesterday))
            XCTAssertEqual(feed.filter { $0 == .caughtUp }.count, 1)
            let shown = feed.compactMap(\.post).filter { $0.kind == .moment }.map(\.id)
            XCTAssertEqual(shown.sorted(), library.timeline.map(\.id).sorted())
            XCTAssertEqual(Set(feed.map(\.id)).count, feed.count, "entry ids must be unique for SwiftUI")
        }
    }

    func testCuratedSectionsNeverRepeatAPhoto() {
        for refresh in 0..<50 {
            let top = sections(forYou(context(refreshCount: refresh, lastVisit: yesterday))).top
            let keys = top.flatMap(\.photos).map(\.key)
            XCTAssertEqual(Set(keys).count, keys.count, "refresh \(refresh)")
        }
    }

    func testEmptyLibraryGivesAnEmptyFeed() {
        XCTAssertEqual(forYou(context(), in: PhotoLibrary(manifest: .empty)), [])
    }

    // MARK: Determinism

    func testSameContextGivesTheIdenticalFeed() {
        let liked: Set<PhotoKey> = [library.photos[40].key]
        let a = forYou(context(refreshCount: 3, lastVisit: yesterday, likedKeys: liked))
        let b = forYou(context(refreshCount: 3, lastVisit: yesterday, likedKeys: liked))
        XCTAssertEqual(a, b)
        // Later the same morning is still the same feed.
        XCTAssertEqual(forYou(context(now: instant(2026, 12, 19, 9))), forYou(context(now: instant(2026, 12, 19, 10, 59))))
    }

    func testPartOfDayDateAndRefreshEachReshuffle() {
        // "Visibly different" means different posts in the daily mix, not the same dozen reordered.
        func mix(_ context: FeedContext) -> Set<String> {
            Set(sections(forYou(context)).top.filter { $0.reason == nil }.map(\.id))
        }
        let morning = mix(context(now: instant(2026, 12, 19, 9)))
        let variants = [
            "afternoon": context(now: instant(2026, 12, 19, 12)),
            "evening": context(now: instant(2026, 12, 19, 18)),
            "night": context(now: instant(2026, 12, 19, 23)),
            "next day": context(now: instant(2026, 12, 20, 9)),
            "refresh": context(now: instant(2026, 12, 19, 9), refreshCount: 1),
            // The part of day is the viewer's: 09:00 in Portland is the evening in Lisbon.
            "other time zone": context(now: instant(2026, 12, 19, 9), timeZone: TimeZone(secondsFromGMT: 3600)!),
        ]
        for (name, variant) in variants {
            XCTAssertLessThan(mix(variant).intersection(morning).count, 6, name)
        }
    }

    func testALikeOrANewArrivalMovesOnePostNotTheWholeMix() {
        // The timeline posts behind the mix, whether shown whole or as a hero.
        func mixSources(_ context: FeedContext) -> Set<String> {
            let mix = sections(forYou(context)).top.filter { $0.reason == nil && $0.kind != .collection }
            return Set(mix.map { library.timelinePost(containing: $0.photos[0].key)!.id })
        }
        let before = mixSources(context())
        for post in library.timeline.prefix(40) {
            let after = mixSources(context(likedKeys: [post.photos[0].key]))
            XCTAssertLessThanOrEqual(before.symmetricDifference(after).count, 2, post.id)
        }
        XCTAssertLessThanOrEqual(before.symmetricDifference(mixSources(context(lastVisit: yesterday))).count, 2)
    }

    func testPartsOfDay() {
        XCTAssertEqual((0..<24).map { PartOfDay(hour: $0) }, [
            .night, .night, .night, .night, .night,
            .morning, .morning, .morning, .morning, .morning, .morning,
            .afternoon, .afternoon, .afternoon, .afternoon, .afternoon, .afternoon,
            .evening, .evening, .evening, .evening, .evening,
            .night, .night,
        ])
    }

    // MARK: New

    func testNewPhotosLeadTheFeed() {
        let top = sections(forYou(context(lastVisit: yesterday))).top
        XCTAssertEqual(top[0].reason, .new)
        XCTAssertEqual(top[0].photos.map(\.localDay), Array(repeating: DayStamp(year: 2026, month: 12, day: 17), count: 3))
        XCTAssertEqual(top.filter { $0.reason == .new }.count, 1)
    }

    func testNothingIsNewOnFirstLaunchOrAfterABulkImport() {
        XCTAssertFalse(forYou(context(lastVisit: nil)).contains { $0.post?.reason == .new })
        // Last opened before the whole library was imported: hundreds of "new" photos.
        XCTAssertFalse(forYou(context(lastVisit: instant(2026, 11, 1))).contains { $0.post?.reason == .new })
    }

    func testAtMostFiveNewPostsNewestFirst() {
        var b = LibraryBuilder()
        for day in 1...8 { b.add(.portland, 2026, 12, day, added: yesterday) }
        let top = sections(forYou(context(lastVisit: instant(2026, 12, 17)), in: b.library)).top
        let fresh = top.filter { $0.reason == .new }
        XCTAssertEqual(fresh.map { $0.photos[0].localDay.day }, [8, 7, 6, 5, 4])
        XCTAssertEqual(Array(top.prefix(5)), fresh)
    }

    // MARK: On this day

    func testOnThisDayFollowsNewWithTheRightYears() {
        let top = sections(forYou(context(lastVisit: yesterday))).top
        XCTAssertEqual(top.dropFirst().prefix(2).map(\.reason), [.onThisDay(yearsAgo: 1), .onThisDay(yearsAgo: 2)])
        XCTAssertEqual(top.filter { $0.reason != nil && $0.reason != .new }.count, 2)
        XCTAssertEqual(top[1].photos[0].localDay, DayStamp(year: 2025, month: 12, day: 19))
    }

    func testOnThisDayUsesThePhotosLocalDayAndTheViewersLocalDate() {
        // Taken at 23:30 on December 19th in Portland, which is 07:30 on the 20th in UTC.
        var b = LibraryBuilder()
        let lateNight = b.add(.portland, 2025, 12, 19, 23, 30)[0]
        for day in 1...5 { b.add(.portland, 2026, 6, day) }
        let library = b.library
        XCTAssertEqual(lateNight.localDay, DayStamp(year: 2025, month: 12, day: 19))

        func reason(now: Date, utc hours: Int) -> Post.Reason? {
            forYou(context(now: now, timeZone: TimeZone(secondsFromGMT: hours * 3600)!), in: library)
                .compactMap(\.post).first { $0.photos.contains(lateNight) }?.reason
        }
        // Midday on the 19th for a viewer in Portland and for one in Seoul.
        XCTAssertEqual(reason(now: instant(2026, 12, 19, 12, utc: -8), utc: -8), .onThisDay(yearsAgo: 1))
        XCTAssertEqual(reason(now: instant(2026, 12, 19, 12, utc: 9), utc: 9), .onThisDay(yearsAgo: 1))
        // One instant, two viewers: still the 19th in Portland, already the 20th in Seoul.
        let instantInQuestion = instant(2026, 12, 19, 20, utc: -8)
        XCTAssertEqual(reason(now: instantInQuestion, utc: -8), .onThisDay(yearsAgo: 1))
        XCTAssertEqual(reason(now: instantInQuestion, utc: 9), .thisWeek(yearsAgo: 1))
    }

    func testAtMostThreeOnThisDayPosts() {
        var b = LibraryBuilder()
        for year in 2020...2025 { b.add(.portland, year, 12, 19) }
        let top = sections(forYou(context(), in: b.library)).top
        let memories = top.prefix { $0.reason != nil }
        XCTAssertEqual(memories.count, 3)
        XCTAssertEqual(memories.map(\.date), memories.map(\.date).sorted(by: >))
        for post in memories {
            XCTAssertEqual(post.reason, .onThisDay(yearsAgo: 2026 - post.photos[0].localDay.year))
        }
    }

    func testWithoutAnExactAnniversaryTheDaysAroundItStandIn() {
        var b = LibraryBuilder()
        b.add(.portland, 2024, 12, 16)   // three days before
        b.add(.portland, 2025, 12, 22)   // three days after
        b.add(.portland, 2025, 12, 23)   // four: too far
        b.add(.portland, 2023, 12, 20)
        b.add(.portland, 2026, 12, 17)   // two days ago is not a memory
        let library = b.library
        var seen = Set<Int>()
        for refresh in 0..<20 {
            let memories = sections(forYou(context(refreshCount: refresh), in: library)).top.filter { $0.reason != nil }
            XCTAssertEqual(memories.count, 2)
            for post in memories {
                let day = post.photos[0].localDay
                XCTAssertTrue([16, 20, 22].contains(day.day) && day.year < 2026, "\(day)")
                XCTAssertEqual(post.reason, .thisWeek(yearsAgo: 2026 - day.year))
                seen.insert(day.day)
            }
        }
        XCTAssertEqual(seen, [16, 20, 22], "which two are shown varies with the seed")
    }

    func testThisWeekCountsYearsAcrossNewYear() {
        var b = LibraryBuilder()
        b.add(.portland, 2025, 12, 30)
        b.add(.portland, 2026, 12, 30)   // three days ago
        let feed = forYou(context(now: instant(2027, 1, 2)), in: b.library).compactMap(\.post)
        XCTAssertEqual(feed.map(\.reason), [.thisWeek(yearsAgo: 1), nil])
    }

    // MARK: Daily mix

    func testDailyMixIsAboutADozenPostsWithHeroesAndCollections() throws {
        var singles = 0, carousels = 0
        for refresh in 0..<40 {
            let feed = forYou(context(refreshCount: refresh))
            let (top, rest) = sections(feed)
            let mix = top.filter { $0.reason == nil }
            XCTAssertEqual(mix.count, 12)

            let collections = mix.filter { $0.kind == .collection }
            XCTAssertEqual(collections.count, 2)
            for collection in collections {
                let place = try XCTUnwrap(library.places.first { $0.name == collection.place })
                XCTAssertGreaterThanOrEqual(place.photoCount, 12)
                XCTAssertTrue((3...8).contains(collection.photos.count))
                XCTAssertTrue(collection.photos.allSatisfy { library.place(for: $0) == place.name })
                let days = collection.photos.map(\.localDay)
                XCTAssertEqual(days, Set(days).sorted(), "one photo per day, in date order")
                XCTAssertNil(collection.caption)
            }

            for hero in mix where hero.kind == .single {
                XCTAssertEqual(hero.photos.count, 1)
                let source = try XCTUnwrap(library.timelinePost(containing: hero.photos[0].key))
                XCTAssertGreaterThan(source.photos.count, 1)
                XCTAssertTrue(rest.contains { $0.id == source.id }, "the whole moment still shows below the divider")
            }
            singles += mix.filter { $0.kind == .single }.count
            carousels += mix.filter { $0.kind == .moment && $0.photos.count > 1 }.count
        }
        let share = Double(singles) / Double(singles + carousels)
        XCTAssertEqual(share, 0.25, accuracy: 0.08, "about one in four multi-photo picks becomes a hero")
    }

    func testHeroAndCollectionPreferLikedPhotos() {
        // Like one photo in every multi-photo post; every hero must then be a liked one.
        let liked = Set(library.timeline.filter { $0.photos.count > 1 }.map { $0.photos[1].key })
        var heroes = 0
        for refresh in 0..<20 {
            for post in sections(forYou(context(refreshCount: refresh, likedKeys: liked))).top where post.kind == .single {
                XCTAssertTrue(liked.contains(post.photos[0].key))
                heroes += 1
            }
        }
        XCTAssertGreaterThan(heroes, 0)
    }

    func testNeighboursShareNeitherPlaceNorDayWhenThereIsAnAlternative() {
        // A second library where only the day can clash: three outings a day, none with a place.
        var b = LibraryBuilder()
        for day in 1...12 {
            for hour in [8, 13, 19] { b.add(.nowhere, 2025, 5, day, hour) }
        }
        func clash(_ a: Post, _ b: Post) -> Bool {
            let samePlace = a.place != nil && a.place == b.place
            let sameDay = a.kind != .collection && b.kind != .collection && a.photos[0].localDay == b.photos[0].localDay
            return samePlace || sameDay
        }
        for library in [self.library, b.library] {
            for refresh in 0..<10 {
                let (top, rest) = sections(forYou(context(refreshCount: refresh), in: library))
                for section in [top.filter { $0.reason == nil }, rest] {
                    for index in section.indices.dropFirst() where clash(section[index - 1], section[index]) {
                        // Allowed only when everything still to come would have clashed as well.
                        XCTAssertTrue(section[index...].allSatisfy { clash(section[index - 1], $0) })
                    }
                }
            }
        }
    }

    func testCollectionsNeedAPlaceWithTwelvePhotosAcrossThreeDays() {
        var b = LibraryBuilder()
        for day in 1...8 { b.add(.portland, 2025, 5, day, count: 2) }   // 16 photos, 8 days
        for day in 1...8 { b.add(.vancouver, 2025, 6, day) }              // 8 photos, 8 days
        for day in 1...2 { b.add(.lisbon, 2025, 7, day, count: 8) }     // 16 photos, 2 days
        for day in 1...28 { b.add(.nowhere, 2025, 8, day) }
        let library = b.library
        var collections: [Post] = []
        for refresh in 0..<20 {
            collections += sections(forYou(context(refreshCount: refresh), in: library)).top.filter { $0.kind == .collection }
        }
        XCTAssertGreaterThan(collections.count, 10)
        XCTAssertTrue(collections.allSatisfy { $0.place == "Portland, OR" })
    }

    // MARK: Weights

    /// Mean position of a post in the feed over many reshuffles; lower is closer to the top.
    private func meanPosition(of post: Post, _ make: (Int) -> FeedContext) -> Double {
        let positions = (0..<150).map { refresh in
            Double(forYou(make(refresh)).firstIndex { $0.id == post.id }!)
        }
        return positions.reduce(0, +) / Double(positions.count)
    }

    func testFatigueSinksAPostAndFadesOverAWeek() {
        let post = library.timeline[60]
        func position(seen ago: TimeInterval?) -> Double {
            let impressions = ago.map { [post.id: FeedContext.Impression(count: 1, lastSeen: LibraryFixture.now - $0)] } ?? [:]
            return meanPosition(of: post) { self.context(refreshCount: $0, impressions: impressions) }
        }
        let never = position(seen: nil)
        let anHourAgo = position(seen: 3600)
        let twoDaysAgo = position(seen: 2 * 86400)
        let fiveDaysAgo = position(seen: 5 * 86400)
        let lastMonth = position(seen: 30 * 86400)
        // Out of roughly 190 rows: seen an hour ago costs a post dozens of places.
        XCTAssertGreaterThan(anHourAgo, never + 30)
        XCTAssertGreaterThan(anHourAgo, twoDaysAgo)
        XCTAssertGreaterThan(twoDaysAgo, fiveDaysAgo)
        XCTAssertGreaterThan(fiveDaysAgo, lastMonth)
        XCTAssertGreaterThan(lastMonth, never)
    }

    func testLikedRecentAndSeasonalPostsRise() {
        // Identical single-photo posts, one a month for three years, so only the factor under test differs.
        var b = LibraryBuilder()
        for year in 2024...2026 {
            for month in 1...12 { b.add(.portland, year, month, 3) }
        }
        let library = b.library
        let likedPost = library.timeline[15]
        /// Mean feed position, over many reshuffles, of the posts taken in the given months.
        func position(_ months: [(Int, Int)], liked: Set<PhotoKey> = []) -> Double {
            let days = months.map { DayStamp(year: $0.0, month: $0.1, day: 3) }
            let ids = Set(library.timeline.filter { days.contains($0.photos[0].localDay) }.map(\.id))
            var total = 0, count = 0
            for refresh in 0..<300 {
                let feed = forYou(context(refreshCount: refresh, likedKeys: liked), in: library)
                for (index, entry) in feed.enumerated() where ids.contains(entry.id) {
                    total += index
                    count += 1
                }
            }
            return Double(total) / Double(count)
        }
        // Seen from December 19th, 2026. Nothing special about these months:
        let plain = position([(2024, 4), (2024, 7), (2025, 3), (2025, 5), (2025, 8), (2026, 3), (2026, 5), (2026, 8)])
        // November to January, a year or more back (January 2026 is eleven months ago).
        let seasonal = position([(2024, 1), (2024, 11), (2024, 12), (2025, 1), (2025, 11), (2025, 12), (2026, 1)])
        let lastThirtyDays = position([(2026, 12)])
        let lastNinetyDays = position([(2026, 10), (2026, 11)])
        XCTAssertLessThan(seasonal, plain - 2)
        XCTAssertLessThan(lastThirtyDays, plain - 2)
        XCTAssertLessThan(lastNinetyDays, plain - 0.8)
        XCTAssertLessThan(lastThirtyDays, lastNinetyDays - 0.8)

        let day = likedPost.photos[0].localDay
        let unliked = position([(day.year, day.month)])
        XCTAssertLessThan(position([(day.year, day.month)], liked: [likedPost.photos[0].key]), unliked - 1.5)
    }

    func testCarouselsArePickedForTheMixMoreOftenThanSinglePhotos() {
        // Forty posts that differ only in size: single photos on even days, three photos on odd days.
        var b = LibraryBuilder()
        for day in 1...40 { b.add(.nowhere, 2025, 3 + day / 29, day % 28 + 1, count: day.isMultiple(of: 2) ? 1 : 3) }
        let library = b.library
        var carousels = 0, singles = 0
        for refresh in 0..<300 {
            // A hero counts for the carousel it was cut from.
            for post in sections(forYou(context(refreshCount: refresh), in: library)).top {
                let source = library.timelinePost(containing: post.photos[0].key)!
                if source.photos.count > 1 { carousels += 1 } else { singles += 1 }
            }
        }
        // 3,600 picks; an even split would be 1,800 each, give or take 30.
        XCTAssertGreaterThan(carousels, singles + 120)
    }
}
