import XCTest
@testable import InstaDuckCore
import PondCore

final class MapFrameTests: XCTestCase {
    private func place(_ name: String, _ latitude: Double?, _ longitude: Double?, photos: Int) -> PlaceSummary {
        let coordinate = latitude.flatMap { lat in longitude.map { Coordinate(latitude: lat, longitude: $0) } }
        var builder = LibraryBuilder()
        let cover = builder.add(.portland, 2026, 1, 1, offsets: [0])[0]
        return PlaceSummary(
            name: name, photoCount: photos, dayCount: 1, cover: cover, centroid: coordinate,
            firstDate: cover.takenAt, lastDate: cover.takenAt
        )
    }

    func testNothingToFrameWithoutCoordinates() {
        XCTAssertNil(MapFrame.opening(on: []))
        XCTAssertNil(MapFrame.opening(on: [place("Somewhere", nil, nil, photos: 9)]))
    }

    func testOnePlaceGetsATownsWorthOfMap() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [place("Portland, OR", 45.52, -122.68, photos: 3)]))
        XCTAssertEqual(frame.center, Coordinate(latitude: 45.52, longitude: -122.68))
        XCTAssertEqual(frame.latitudeSpan, MapFrame.smallestSpan)
        XCTAssertEqual(frame.longitudeSpan, MapFrame.smallestSpan)
    }

    func testNeighboursShareTheOpeningViewWithRoomAround() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("Portland, OR", 45.52, -122.68, photos: 40),
            place("Salem, OR", 44.94, -123.04, photos: 6),
            place("Astoria, OR", 46.19, -123.83, photos: 5),
        ]))
        XCTAssertEqual(frame.center.latitude, (44.94 + 46.19) / 2, accuracy: 1e-9)
        XCTAssertEqual(frame.center.longitude, (-123.83 + -122.68) / 2, accuracy: 1e-9)
        XCTAssertEqual(frame.latitudeSpan, (46.19 - 44.94) * MapFrame.margin, accuracy: 1e-9)
        XCTAssertEqual(frame.longitudeSpan, (123.83 - 122.68) * MapFrame.margin, accuracy: 1e-9)
    }

    /// The regression this type exists for: New York, Lisbon and Japan in one library opened
    /// on a map zoomed out past the edge of the world.
    func testFarawayTripsDoNotWidenTheOpeningView() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("Kyoto, Japan", 35.01, 135.77, photos: 18),
            place("Brooklyn, NY", 40.68, -73.94, photos: 16),
            place("Osaka, Japan", 34.69, 135.50, photos: 16),
            place("Lisbon, Portugal", 38.72, -9.14, photos: 11),
        ]))
        XCTAssertEqual(frame.center.longitude, (135.77 + 135.50) / 2, accuracy: 1e-9)
        XCTAssertLessThan(frame.longitudeSpan, 1)
        XCTAssertLessThan(frame.latitudeSpan, 1)
    }

    /// A day's drive is not next door: the view stays on the area, and the next city is a
    /// pan away.
    func testACityBeyondTheNeighbourhoodIsLeftOut() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("Portland, OR", 45.52, -122.68, photos: 40),
            place("Salem, OR", 44.94, -123.04, photos: 6),
            place("Vancouver, Canada", 49.28, -123.12, photos: 5),
        ]))
        XCTAssertEqual(frame.center.latitude, (44.94 + 45.52) / 2, accuracy: 1e-9)
        XCTAssertEqual(frame.latitudeSpan, (45.52 - 44.94) * MapFrame.margin, accuracy: 1e-9)
    }

    /// A common library's shape (made-up counts): one city far away has more photos than any
    /// single town around home, but home is several towns, and together they hold far more.
    func testHomeLeadsOverTheOneBiggestCityFarAway() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("Austin, TX", 30.27, -97.74, photos: 120),
            place("Portland, OR", 45.52, -122.68, photos: 100),
            place("Beaverton, OR", 45.49, -122.80, photos: 90),
            place("Vancouver, WA", 45.64, -122.66, photos: 70),
            place("Gresham, OR", 45.50, -122.43, photos: 60),
            place("Denver, CO", 39.74, -104.99, photos: 14),
            place("Round Rock, TX", 30.51, -97.68, photos: 10),
        ]))
        XCTAssertEqual(frame.center.latitude, (45.49 + 45.64) / 2, accuracy: 1e-9)
        XCTAssertEqual(frame.center.longitude, (-122.80 + -122.43) / 2, accuracy: 1e-9)
        // The towns around home are told apart: the view is a region, not a continent.
        XCTAssertEqual(frame.latitudeSpan, (45.64 - 45.49) * MapFrame.margin, accuracy: 1e-9)
        XCTAssertEqual(frame.longitudeSpan, (122.80 - 122.43) * MapFrame.margin, accuracy: 1e-9)
    }

    func testTheMostPhotographedPlaceLeadsWhenNoAreaHoldsMore() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("Somewhere", nil, nil, photos: 90),
            place("São Paulo, Brazil", -23.55, -46.63, photos: 30),
            place("Lisbon, Portugal", 38.72, -9.14, photos: 20),
            place("Sintra, Portugal", 38.80, -9.38, photos: 9),
        ]))
        XCTAssertEqual(frame.center, Coordinate(latitude: -23.55, longitude: -46.63))
    }

    func testOfTwoAreasWithAsManyPhotosTheOneAroundTheBiggerPlaceLeads() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("São Paulo, Brazil", -23.55, -46.63, photos: 30),
            place("Lisbon, Portugal", 38.72, -9.14, photos: 20),
            place("Sintra, Portugal", 38.80, -9.38, photos: 10),
        ]))
        XCTAssertEqual(frame.center, Coordinate(latitude: -23.55, longitude: -46.63))
    }

    func testANeighbourhoodAcrossTheAntimeridianStaysNarrow() throws {
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("Taveuni, Fiji", -16.85, -179.97, photos: 12),
            place("Suva, Fiji", -17.60, 179.10, photos: 8),
        ]))
        XCTAssertEqual(frame.longitudeSpan, (360 - 179.97 - 179.10) * MapFrame.margin, accuracy: 1e-6)
        XCTAssertEqual(frame.center.longitude, 179.565, accuracy: 1e-6)
        XCTAssertTrue((-180...180).contains(frame.center.longitude))
    }

    func testSpansNeverExceedWhatAMapCanShow() throws {
        // So close to the pole that a short walk crosses most of the longitudes.
        let frame = try XCTUnwrap(MapFrame.opening(on: [
            place("A", 89.9, 0, photos: 5), place("B", 89.9, 150, photos: 4), place("C", 89.9, -150, photos: 3),
        ]))
        XCTAssertLessThanOrEqual(frame.latitudeSpan, 120)
        XCTAssertEqual(frame.longitudeSpan, 180)
    }

    // MARK: Piles

    private let equator = [
        Coordinate(latitude: 0, longitude: 0),
        Coordinate(latitude: 0, longitude: 0.1),
        Coordinate(latitude: 0, longitude: 1),
        Coordinate(latitude: 0.05, longitude: 0.05),
    ]

    func testPinsCloserThanTheGapShareAPileUnderTheFirst() {
        // 100 points a degree: the second and fourth are 10 and 7 points from the first.
        XCTAssertEqual(MapFrame.piles(of: equator, pointsPerDegree: 100, gap: 46), [[0, 1, 3], [2]])
    }

    func testZoomingInOpensThePile() {
        XCTAssertEqual(MapFrame.piles(of: equator, pointsPerDegree: 500, gap: 46), [[0, 3], [1], [2]])
        XCTAssertEqual(MapFrame.piles(of: equator, pointsPerDegree: 1000, gap: 46), [[0], [1], [2], [3]])
    }

    func testZoomingOutLeavesOnePile() {
        XCTAssertEqual(MapFrame.piles(of: equator, pointsPerDegree: 10, gap: 46), [[0, 1, 2, 3]])
    }

    func testAHiddenPinJoinsTheNearestPile() {
        let points = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0, longitude: 0.5),
            Coordinate(latitude: 0, longitude: 0.3),
        ]
        // 30 points from the first and 20 from the second.
        XCTAssertEqual(MapFrame.piles(of: points, pointsPerDegree: 100, gap: 46), [[0], [1, 2]])
    }

    func testPilesAreMeasuredAsTheMapDrawsThem() {
        // A degree of latitude is drawn twice as tall at 60° north as at the equator.
        let south = [Coordinate(latitude: 0, longitude: 10), Coordinate(latitude: 1, longitude: 10)]
        let north = [Coordinate(latitude: 60, longitude: 10), Coordinate(latitude: 61, longitude: 10)]
        XCTAssertEqual(MapFrame.piles(of: south, pointsPerDegree: 30, gap: 46), [[0, 1]])
        XCTAssertEqual(MapFrame.piles(of: north, pointsPerDegree: 30, gap: 46), [[0], [1]])
    }

    func testPilesReachAcrossTheAntimeridian() {
        let points = [Coordinate(latitude: -17, longitude: 179.95), Coordinate(latitude: -17, longitude: -179.95)]
        XCTAssertEqual(MapFrame.piles(of: points, pointsPerDegree: 100, gap: 46), [[0, 1]])
    }

    func testWithoutAScaleEveryPinStandsAlone() {
        for scale in [0, -1, Double.nan, .infinity] {
            XCTAssertEqual(MapFrame.piles(of: equator, pointsPerDegree: scale, gap: 46), [[0], [1], [2], [3]])
        }
        XCTAssertEqual(MapFrame.piles(of: [], pointsPerDegree: 100, gap: 46), [])
    }

    // MARK: Glimpse

    private func keys(_ photos: [Photo]) -> [String] { photos.map(\.key.rawValue) }

    func testAGlimpseOfASmallPlaceIsAllOfItNewestFirst() {
        var builder = LibraryBuilder()
        let first = builder.add(.salem, 2026, 5, 1, count: 2)
        let second = builder.add(.salem, 2026, 5, 2, count: 1)
        builder.add(.portland, 2026, 5, 3, count: 4)
        let glimpse = builder.library.glimpse(ofPlace: "Salem, OR", limit: 12)
        XCTAssertEqual(keys(glimpse), keys([second[0], first[1], first[0]]))
        XCTAssertEqual(builder.library.glimpse(ofPlace: "Nowhere", limit: 12), [])
    }

    func testAGlimpseShowsOneTakeOfEachShot() {
        var builder = LibraryBuilder()
        // Takes of three shots: three, two and one. The last take of each is the keeper.
        let takes = builder.add(.salem, 2026, 5, 1, offsets: LibraryFixture.burstOffsets)
        let glimpse = builder.library.glimpse(ofPlace: "Salem, OR", limit: 12)
        XCTAssertEqual(keys(glimpse), keys([takes[5], takes[4], takes[2]]))
    }

    func testAGlimpseOfABigPlaceGivesEveryDayAPhotoBeforeAnyDayASecond() {
        var builder = LibraryBuilder()
        let monday = builder.add(.salem, 2026, 5, 4, count: 5)
        let tuesday = builder.add(.salem, 2026, 5, 5, count: 1)
        let wednesday = builder.add(.salem, 2026, 5, 6, count: 7)
        let library = builder.library

        // One each: the middle of the day rather than its last few takes.
        XCTAssertEqual(keys(library.glimpse(ofPlace: "Salem, OR", limit: 3)), keys([wednesday[3], tuesday[0], monday[2]]))
        // Fewer than there are days: the newest days.
        XCTAssertEqual(keys(library.glimpse(ofPlace: "Salem, OR", limit: 2)), keys([wednesday[3], tuesday[0]]))
        // More: a day with nothing left to give passes its turn, and what a day gives is spread over it.
        XCTAssertEqual(
            keys(library.glimpse(ofPlace: "Salem, OR", limit: 6)),
            keys([wednesday[5], wednesday[3], wednesday[1], tuesday[0], monday[3], monday[1]])
        )
        XCTAssertEqual(library.glimpse(ofPlace: "Salem, OR", limit: 0), [])
    }
}
