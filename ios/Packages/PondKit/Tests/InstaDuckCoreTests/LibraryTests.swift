import XCTest
@testable import InstaDuckCore
import PondCore

final class LibraryTests: XCTestCase {
    private let library = LibraryFixture.library

    // MARK: Moments

    func testMomentsSplitOnAGapOverThreeHoursButNotOnExactlyThree() {
        var b = LibraryBuilder()
        b.add(.portland, 2025, 4, 1, 9, offsets: [0, 3 * 3600, 6 * 3600 + 1])
        XCTAssertEqual(b.library.moments.map(\.photos.count), [2, 1])
    }

    func testMomentsSplitOnAMoveOverTwentyKilometres() {
        var b = LibraryBuilder()
        b.add(.portland, 2025, 4, 1, 9)
        b.add(.beaverton, 2025, 4, 1, 9, 20)   // 10 km on: still the same outing
        b.add(.salem, 2025, 4, 1, 10)          // 70 km on: a new one
        let moments = b.library.moments
        XCTAssertEqual(moments.map(\.photos.count), [2, 1])
        XCTAssertEqual(moments.last?.place, "Salem, OR")
    }

    func testPhotoWithoutLocationDoesNotGlueTwoDistantPlacesTogether() {
        var b = LibraryBuilder()
        b.add(.portland, 2025, 4, 1, 9)
        b.add(.nowhere, 2025, 4, 1, 9, 30)
        b.add(.vancouver, 2025, 4, 1, 11)
        XCTAssertEqual(b.library.moments.map(\.photos.count), [2, 1])
    }

    func testMomentTakesItsMostCommonPlaceAndLendsItToPhotosWithoutOne() throws {
        let moment = try XCTUnwrap(library.moments.first { $0.photos.count == 4 && $0.photos.contains { $0.place == nil } })
        let unlocated = try XCTUnwrap(moment.photos.first { $0.place == nil })
        XCTAssertEqual(moment.place, "Portland, OR")
        XCTAssertEqual(library.place(for: unlocated), "Portland, OR")
        XCTAssertEqual(moment.id, moment.photos[0].key)
        XCTAssertEqual(moment.centroid?.latitude ?? 0, City.portland.coordinate!.latitude, accuracy: 0.001)

        let noGPS = try XCTUnwrap(library.moments.first { $0.photos.allSatisfy { $0.coordinate == nil } })
        XCTAssertNil(noGPS.place)
        XCTAssertNil(noGPS.centroid)
        XCTAssertNil(library.place(for: noGPS.photos[0]))
    }

    func testMostCommonBreaksTiesTowardsTheFirstSeen() {
        XCTAssertEqual(["b", "a", "a", "b", "c"].mostCommon, "b")
        XCTAssertEqual(["c", "a", "a"].mostCommon, "a")
        XCTAssertNil([String]().mostCommon)
    }

    func testCentroidOfAClusterAcrossTheAntimeridianStaysThere() throws {
        let centroid = try XCTUnwrap([
            Coordinate(latitude: -17, longitude: 179.8), Coordinate(latitude: -17, longitude: -179.8),
        ].centroid)
        XCTAssertEqual(abs(centroid.longitude), 180, accuracy: 0.001)
    }

    func testBurstsAreRunsOfPhotosAtMostEightSecondsApart() throws {
        let moment = try XCTUnwrap(library.moments.first { $0.photos.count == LibraryFixture.burstOffsets.count })
        XCTAssertEqual(moment.bursts.map(\.count), [3, 2, 1])
        XCTAssertEqual(moment.bursts.flatMap { $0 }, moment.photos)
        // One photo per shot survives, and it is the last take.
        XCTAssertEqual(
            library.removingBurstDuplicates(from: moment.photos),
            [moment.photos[2], moment.photos[4], moment.photos[5]]
        )
    }

    // MARK: Timeline

    func testEveryPhotoIsInExactlyOneTimelinePost() {
        XCTAssertEqual(library.timeline.flatMap(\.photos), library.photos)
        for photo in library.photos {
            XCTAssertTrue(library.timelinePost(containing: photo.key)?.photos.contains(photo) ?? false)
        }
    }

    func testTimelinePostsHoldOneToTenPhotosAndHaveUniqueIDs() {
        for post in library.timeline {
            XCTAssertTrue((1...10).contains(post.photos.count), "\(post.id) has \(post.photos.count) photos")
            XCTAssertEqual(post.kind, .moment)
            XCTAssertEqual(post.date, post.photos[0].takenAt)
            XCTAssertNil(post.reason)
        }
        XCTAssertEqual(Set(library.timeline.map(\.id)).count, library.timeline.count)
        XCTAssertTrue(library.timeline.contains { $0.photos.count == 10 }, "the fixture should exercise the limit")
    }

    func testMomentOfUpToTenPhotosIsOnePostAndPostIDsSurviveARebuild() {
        let small = library.moments.filter { $0.photos.count <= 10 }
        for moment in small {
            XCTAssertEqual(library.timelinePost(containing: moment.photos[0].key)?.photos, moment.photos)
        }
        XCTAssertEqual(LibraryFixture.builder.library.timeline.map(\.id), library.timeline.map(\.id))
    }

    func testLargeMomentIsCutAtItsLongestPauses() throws {
        let moment = try XCTUnwrap(library.moments.first { $0.photos.count == 25 })
        let posts = library.timelinePosts(containing: moment.photos)
        XCTAssertEqual(posts.map(\.photos.count), [6, 9, 10])
    }

    func testEvenlySpacedMomentIsCutIntoBalancedPosts() {
        let gaps = [TimeInterval](repeating: 60, count: 24)
        XCTAssertEqual(Grouping.postSizes(gaps: gaps).sorted(), [8, 8, 9])
        XCTAssertEqual(Grouping.postSizes(gaps: [TimeInterval](repeating: 60, count: 10)).sorted(), [5, 6])
        XCTAssertEqual(Grouping.postSizes(gaps: [TimeInterval](repeating: 60, count: 9)), [10])
    }

    func testCutsAvoidBurstsEvenWhenThatUnbalancesThePosts() {
        // Twelve photos a minute apart, except that photos 4...8 are one burst: the even 6 | 6
        // split would land inside it.
        var gaps = [TimeInterval](repeating: 60, count: 11)
        for index in 4..<8 { gaps[index] = 2 }
        let sizes = Grouping.postSizes(gaps: gaps)
        XCTAssertEqual(sizes.reduce(0, +), 12)
        XCTAssertGreaterThan(gaps[sizes[0] - 1], Grouping.burstGap)

        // One photo, a pause, then a ten-take burst: the only clean cut is far from balanced.
        XCTAssertEqual(Grouping.postSizes(gaps: [60] + [TimeInterval](repeating: 2, count: 9)), [1, 10])
        // Twenty takes of one shot cannot be cut cleanly at all; the size limit still holds.
        XCTAssertEqual(Grouping.postSizes(gaps: [TimeInterval](repeating: 2, count: 19)), [10, 10])
    }

    func testCutsAvoidBurstsWheneverAnyCutOfTheRightSizesDoes() {
        /// Fewest cuts inside a burst over every way to cut the photos from `start` on into `parts` posts of 1...10.
        func fewestBurstCuts(_ gaps: [TimeInterval], from start: Int = 0, parts: Int) -> Int? {
            let left = gaps.count + 1 - start
            guard parts > 1 else { return (1...Post.maxPhotos).contains(left) ? 0 : nil }
            return (1...Post.maxPhotos).filter { $0 < left }.compactMap { size in
                fewestBurstCuts(gaps, from: start + size, parts: parts - 1)
                    .map { $0 + (gaps[start + size - 1] <= Grouping.burstGap ? 1 : 0) }
            }.min()
        }
        var rng = SeededRandom(seed: 11)
        for _ in 0..<300 {
            let count = 11 + Int(rng.unit() * 20)
            let gaps = (1..<count).map { _ in [2, 5, 60, 600, 3000][Int(rng.unit() * 5)] as TimeInterval }
            let sizes = Grouping.postSizes(gaps: gaps)
            XCTAssertEqual(sizes.count, (count + 9) / 10, "\(gaps)")
            XCTAssertEqual(sizes.reduce(0, +), count, "\(gaps)")
            XCTAssertTrue(sizes.allSatisfy { (1...10).contains($0) }, "\(gaps)")
            let cutsAfter = sizes.dropLast().reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1) }
            let burstCuts = cutsAfter.filter { gaps[$0 - 1] <= Grouping.burstGap }.count
            XCTAssertEqual(burstCuts, fewestBurstCuts(gaps, parts: sizes.count), "\(gaps)")
        }
    }

    // MARK: Places

    func testPlacesAreSummarisedAndSortedByPhotoCount() throws {
        XCTAssertEqual(library.places.map(\.photoCount), library.places.map(\.photoCount).sorted(by: >))
        XCTAssertEqual(library.places.first?.name, "Portland, OR")

        let lisbon = try XCTUnwrap(library.places.first { $0.name == "Lisbon, Portugal" })
        XCTAssertEqual(lisbon.photoCount, 24)
        XCTAssertEqual(lisbon.dayCount, 4)
        XCTAssertEqual(lisbon.firstDate, instant(2025, 6, 10, 10, utc: 1))
        XCTAssertEqual(lisbon.lastDate, instant(2025, 6, 16, 9, 10, utc: 1))
        XCTAssertEqual(lisbon.centroid?.longitude ?? 0, City.lisbon.coordinate!.longitude, accuracy: 0.001)
        XCTAssertEqual(library.place(for: lisbon.cover), "Lisbon, Portugal")
        XCTAssertEqual(library.photos(inPlace: "Lisbon, Portugal").count, 24)

        // The photo without GPS in a Portland moment counts towards Portland.
        let located = library.photos.filter { $0.place == "Portland, OR" }.count
        XCTAssertEqual(library.places[0].photoCount, located + 1)
    }

    // MARK: Trips

    func testTripsAreStaysAwayFromHome() {
        XCTAssertEqual(library.trips.map(\.name), ["Portugal", "São Paulo", "Vancouver"])
        XCTAssertEqual(library.trips.map(\.photos.count), [40, 20, 9])

        let portugal = library.trips[0]
        XCTAssertEqual(portugal.start, instant(2025, 6, 10, 10, utc: 1))
        XCTAssertEqual(portugal.end, instant(2025, 6, 16, 9, 10, utc: 1))
        XCTAssertTrue(portugal.photos.contains(portugal.cover))
        XCTAssertEqual(portugal.id, portugal.photos[0].key)
        // Nine photos in Salem (70 km away) and three on one day in Vancouver are outings, not trips.
        XCTAssertFalse(library.trips.flatMap(\.photos).contains { $0.place == "Salem, OR" })
        XCTAssertEqual(library.trips.flatMap(\.photos).filter { $0.place == "Vancouver, Canada" }.count, 9)
    }

    func testHomeIsWhereMostDaysAreSpentNotWhereMostPhotosAreTaken() {
        // One long day in Lisbon: more photos and more moments than four quiet days in Portland.
        var b = LibraryBuilder()
        for hour in [0, 4, 8, 12, 16, 20] { b.add(.lisbon, 2025, 6, 10, hour, count: 5) }
        for day in 1...4 { b.add(.portland, 2025, 7, day) }
        let library = b.library
        XCTAssertEqual(library.moments.count, 10)
        XCTAssertEqual(library.trips.map(\.name), ["Lisbon"])
    }

    func testShortStayIsATripWhenItSpansTwoDaysOrHasEightPhotos() {
        var b = LibraryBuilder()
        for day in 1...9 { b.add(.portland, 2025, 1, day) }
        b.add(.vancouver, 2025, 3, 1, 20, count: 2)   // two days, four photos
        b.add(.vancouver, 2025, 3, 2, 9, count: 2)
        b.add(.portland, 2025, 3, 3)
        b.add(.lisbon, 2025, 4, 1, 10, count: 7)    // one day, seven photos
        b.add(.portland, 2025, 4, 3)
        b.add(.saoPaulo, 2025, 5, 1, 10, count: 8)  // one day, eight photos
        XCTAssertEqual(b.library.trips.map(\.name), ["Vancouver", "São Paulo"])
    }

    func testTripEndsAfterThreeQuietDaysOrAJumpToAnotherPartOfTheWorld() {
        var b = LibraryBuilder()
        for day in 1...9 { b.add(.portland, 2025, 1, day) }
        // Two stays in Lisbon five days apart, then straight on to São Paulo.
        b.add(.lisbon, 2025, 6, 1, 10, count: 8)
        b.add(.lisbon, 2025, 6, 6, 10, count: 8)
        b.add(.saoPaulo, 2025, 6, 7, 10, count: 8)
        XCTAssertEqual(b.library.trips.map(\.name), ["Lisbon", "Lisbon", "São Paulo"])
    }

    func testPhotosWithoutLocationRideAlongInsideATripOnly() {
        var b = LibraryBuilder()
        for day in 1...9 { b.add(.portland, 2025, 1, day) }
        b.add(.lisbon, 2025, 6, 1, 10, count: 4)
        b.add(.nowhere, 2025, 6, 2, 10, count: 2)
        b.add(.lisbon, 2025, 6, 3, 10, count: 4)
        b.add(.nowhere, 2025, 6, 4, 10, count: 2)   // on the way home? nobody knows
        b.add(.portland, 2025, 6, 5, 10)
        XCTAssertEqual(b.library.trips.map(\.photos.count), [10])
    }

    func testTripNames() {
        let june = DayStamp(year: 2025, month: 6, day: 1)
        func name(_ places: [(String, Int)]) -> String {
            TripDetector.name(places: places.flatMap { Array(repeating: $0.0, count: $0.1) }, start: june)
        }
        XCTAssertEqual(name([("Austin, TX", 8)]), "Austin")
        XCTAssertEqual(name([("Lisbon, Portugal", 5), ("Sintra, Portugal", 4)]), "Portugal")
        // Google spells a state out when it knows nothing more precise.
        XCTAssertEqual(name([("Austin, TX", 9), ("Texas", 2)]), "Austin")
        XCTAssertEqual(name([("Texas", 15), ("Marfa, TX", 1)]), "Texas")
        XCTAssertEqual(name([("Reno, NV", 5), ("Sparks, NV", 6)]), "Nevada")
        // A layover does not rename the trip; an even split falls back to the busiest stop.
        XCTAssertEqual(name([("Lisbon, Portugal", 30), ("Sintra, Portugal", 20), ("Madrid, Spain", 3)]), "Portugal")
        XCTAssertEqual(name([("Boston, MA", 18), ("Providence, RI", 14)]), "Boston")
        XCTAssertEqual(name([]), "June 2025")
    }

    // MARK: Hostile input

    func testDuplicateKeysCollapseToOnePhoto() {
        // Decoding a manifest drops duplicates, but one built in code (demo data, a merge of
        // two albums) can still carry the same photo twice.
        var b = LibraryBuilder()
        let photos = b.add(.portland, 2025, 4, 1, 9, count: 3)
        let manifest = Manifest(version: "dup", generatedAt: b.importedAt, albums: [], photos: photos + [photos[1]])
        let library = PhotoLibrary(manifest: manifest)
        XCTAssertEqual(library.photos, photos)
        XCTAssertEqual(library.timeline.map(\.photos), [photos])
        XCTAssertEqual(library.stats.photoCount, 3)
    }

    func testCoordinatesThatAreNotOnTheGlobeCountAsNoLocation() throws {
        // Valid JSON, absurd numbers: the manifest decodes, so the library has to cope.
        func row(_ key: String, _ minute: Int, _ latitude: String, _ longitude: String) -> String {
            let t = Int(instant(2025, 4, 1, 9, minute).timeIntervalSince1970 * 1000)
            return #"{"key": "\#(key)", "url": "demo://\#(key)", "w": 4, "h": 3, "t": \#(t), "tz": -28800000, "lat": \#(latitude), "lng": \#(longitude)}"#
        }
        let json = #"{"version": "v", "photos": [\#(row("a", 0, "45.52", "-122.68")), \#(row("b", 5, "1e300", "5")), \#(row("c", 10, "91", "0")), \#(row("d", 15, "0", "-180.5")), \#(row("e", 20, "45.52", "-122.68"))]}"#
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.photos.count, 5)

        let library = PhotoLibrary(manifest: manifest)
        // One outing in Portland; the three impossible positions neither split it nor move its centre.
        XCTAssertEqual(library.moments.map(\.photos.count), [5])
        XCTAssertEqual(library.moments[0].centroid, City.portland.coordinate)
        XCTAssertTrue(library.trips.isEmpty)
    }

    // MARK: Scale

    /// Seconds to run `body`; the scale tests compare this with bounds a quadratic pass misses by far.
    private func seconds(_ body: () -> Void) -> TimeInterval {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }

    func testFiveThousandTakesOfOneShotAreCutInLinearTime() {
        // One moment, one burst: every cut is as bad as any other, so the only job is to be quick.
        let gaps = [TimeInterval](repeating: 1, count: 4999)
        var sizes: [Int] = []
        let elapsed = seconds { sizes = Grouping.postSizes(gaps: gaps) }
        XCTAssertEqual(sizes, [Int](repeating: 10, count: 500))
        XCTAssertLessThan(elapsed, 0.5, "an unoptimised build takes milliseconds when the pass is linear")

        // Awkward sizes still give ceil(n / 10) posts of 1...10 photos.
        var mixed = [TimeInterval](repeating: 60, count: 4990)
        for index in stride(from: 7, to: mixed.count, by: 13) { mixed[index] = 2 }
        let cut = Grouping.postSizes(gaps: mixed)
        XCTAssertEqual(cut.count, 500)
        XCTAssertEqual(cut.reduce(0, +), 4991)
        XCTAssertTrue(cut.allSatisfy { (1...10).contains($0) })
    }

    func testHomeIsFoundQuicklyWhenEveryMomentIsInADifferentTown() {
        // 10,000 single-photo moments, six a day, each in its own town on a grid the size of
        // Europe; then thirty days in one place far to the east.
        func moment(_ number: Int, _ latitude: Double, _ longitude: Double) -> Moment {
            let coordinate = Coordinate(latitude: latitude, longitude: longitude)
            let takenAt = instant(2020, 1, 1, 0, utc: 0).addingTimeInterval(TimeInterval(number) * 4 * 3600)
            let photo = Photo(
                key: PhotoKey("g\(number)"), baseURL: "demo://g", width: 4, height: 3,
                takenAt: takenAt, utcOffset: 0, addedAt: takenAt, coordinate: coordinate
            )
            return Moment(photos: [photo], place: nil, centroid: coordinate)
        }
        var moments = (0..<10_000).map { moment($0, 36 + Double($0 % 50) * 0.35, -30 + Double($0 / 50) * 0.45) }
        moments += (0..<30).map { moment(10_000 + $0 * 6, 60, 80) }
        let days = moments.map { Set([$0.photos[0].localDay]) }

        var home: Coordinate?
        let elapsed = seconds { home = TripDetector.home(of: moments, days: days) }
        XCTAssertEqual(home, Coordinate(latitude: 60, longitude: 80))
        XCTAssertLessThan(elapsed, 3, "measuring every town against every other takes several times longer than this")
    }

    func testHomeClusterReachesSixtyKilometresInEveryDirection() {
        /// Home for a library with one photo a day, each at the next of `spots`.
        func home(_ spots: [(Double, Double)]) -> Coordinate? {
            var b = LibraryBuilder()
            for (day, spot) in spots.enumerated() {
                b.add(City(nil, spot.0, spot.1, utc: 0), 2025, 1, day + 1)
            }
            let moments = b.library.moments
            return TripDetector.home(of: moments, days: moments.map { Set($0.photos.map(\.localDay)) })
        }
        // Each cluster below holds one day more than this spot, but only when all of it is found.
        let twoDays = [(10.0, 10.0), (10.0, 10.0)]
        // 59 km apart north to south.
        XCTAssertEqual(home([(40.09, 10), (40.62, 10), (40.62, 10)] + twoDays)?.latitude ?? 0, 40.443, accuracy: 0.001)
        // 59 km apart east to west at 60 degrees north, where that is a whole degree of longitude.
        XCTAssertEqual(home([(60, 10.09), (60, 11.15), (60, 11.15)] + twoDays)?.latitude ?? 0, 60, accuracy: 0.001)
        // Either side of the antimeridian.
        let dateLine = home([(-17, 179.93), (-17, 179.97), (-17, -179.95), (-17, -179.85)] + twoDays + [(10, 10)])
        XCTAssertEqual(dateLine?.latitude ?? 0, -17, accuracy: 0.001)
        // Around the pole, where opposite meridians are 22 km apart.
        XCTAssertEqual(home([(89.9, 0), (89.9, 180), (89.9, -90)] + twoDays)?.latitude ?? 0, 89.9, accuracy: 0.001)
    }

    // MARK: Stats

    func testStatsCountPhotosPostsPlacesAndDays() {
        let stats = library.stats
        XCTAssertEqual(stats.photoCount, library.photos.count)
        XCTAssertEqual(stats.postCount, library.timeline.count)
        XCTAssertEqual(stats.placeCount, 8)
        XCTAssertEqual(stats.dayCount, Set(library.photos.map(\.localDay)).count)
        XCTAssertEqual(stats.dayCount, library.days.count)
        XCTAssertEqual(stats.firstDate, instant(2024, 6, 1, 18))
        XCTAssertEqual(stats.lastDate, instant(2026, 12, 17, 19, 10))
        XCTAssertEqual(library.photos(on: DayStamp(year: 2025, month: 6, day: 13)).count, 6)

        let empty = PhotoLibrary(manifest: .empty)
        XCTAssertEqual(empty.stats.photoCount, 0)
        XCTAssertNil(empty.stats.firstDate)
        XCTAssertTrue(empty.timeline.isEmpty && empty.trips.isEmpty && empty.places.isEmpty)
    }
}
