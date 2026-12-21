import XCTest
@testable import InstaDuckCore
import PondCore

final class SearchTests: XCTestCase {
    private let library = LibraryFixture.library
    private lazy var index = SearchIndex(library: library)

    private func titles(_ query: String) -> [String] {
        index.query(query).map { "\($0.kind.rawValue): \($0.title)" }
    }

    func testFindsNamesWithDiacriticsFromPlainTyping() {
        XCTAssertEqual(titles("evora"), ["place: Évora, Portugal"])
        XCTAssertEqual(titles("sao paulo"), ["trip: São Paulo", "place: São Paulo, Brazil"])
        XCTAssertEqual(titles("SÃO"), titles("sao"))
        XCTAssertEqual(titles("ÉVORA"), titles("evora"))
    }

    func testFindsLettersWithStrokesFromPlainTyping() {
        // ø, ł, đ and ð are letters of their own, not a base letter plus an accent, so
        // stripping combining marks leaves them alone. Nobody types them on a phone either.
        var b = LibraryBuilder()
        let names = ["Tromsø, Norway", "Łódź, Poland", "Đà Nẵng, Vietnam", "Ísafjörður, Iceland", "東京, 日本"]
        for (day, name) in names.enumerated() { b.add(City(name, Double(day), 0, utc: 0), 2025, 6, day + 1) }
        let index = SearchIndex(library: b.library)
        func places(_ query: String) -> [String] { index.query(query).filter { $0.kind == .place }.map(\.title) }
        XCTAssertEqual(places("tromso"), ["Tromsø, Norway"])
        XCTAssertEqual(places("lodz"), ["Łódź, Poland"])
        XCTAssertEqual(places("da nang"), ["Đà Nẵng, Vietnam"])
        XCTAssertEqual(places("isafjordur"), ["Ísafjörður, Iceland"])
        XCTAssertEqual(places("TROMSØ"), ["Tromsø, Norway"])
        // Other scripts are searched as they are written.
        XCTAssertEqual(places("東京"), ["東京, 日本"])
    }

    func testMatchesPrefixesAndSubstringsBestFirst() {
        // An exact title, then titles that start with the query, then words that do.
        XCTAssertEqual(titles("portugal"), [
            "trip: Portugal", "place: Lisbon, Portugal", "place: Évora, Portugal", "place: Sintra, Portugal",
        ])
        XCTAssertEqual(titles("port"), [
            "place: Portland, OR", "trip: Portugal", "place: Lisbon, Portugal", "place: Évora, Portugal", "place: Sintra, Portugal",
        ])
        // Word starts beat matches in the middle of a word: "or" is Oregon before it is ÉvORa or pORtland's neighbours.
        let oregon = titles("or")
        XCTAssertEqual(Array(oregon.prefix(3)), ["place: Portland, OR", "place: Beaverton, OR", "place: Salem, OR"])
        XCTAssertTrue(oregon.contains("place: Évora, Portugal"))
        // The trip called exactly "Vancouver" has fewer photos than the place, and still comes first.
        XCTAssertEqual(titles("vancouver"), ["trip: Vancouver", "place: Vancouver, Canada"])
        XCTAssertEqual(titles("tland"), ["place: Portland, OR"])
        XCTAssertEqual(titles("  "), [])
        XCTAssertEqual(titles("atlantis"), [])
    }

    func testTitleStartingWithTheQueryBeatsALaterWordThatDoes() {
        var b = LibraryBuilder()
        b.add(City("Porto, Portugal", 41.15, -8.61, utc: 1), 2025, 6, 1, count: 2)
        b.add(.lisbon, 2025, 6, 3, count: 5)
        let places = SearchIndex(library: b.library).query("port").filter { $0.kind == .place }
        XCTAssertEqual(places.map(\.title), ["Porto, Portugal", "Lisbon, Portugal"])
    }

    func testYearsAndMonthsAreSearchable() throws {
        XCTAssertEqual(titles("2025").first, "year: 2025")
        XCTAssertEqual(titles("june 2025"), ["month: June 2025"])
        XCTAssertEqual(Array(titles("jun").prefix(3)), ["month: June 2025", "month: June 2024", "month: June 2026"])

        let june = try XCTUnwrap(index.query("june 2025").first)
        XCTAssertEqual(june.photoCount, library.photos.filter { $0.localDay.year == 2025 && $0.localDay.month == 6 }.count)
        XCTAssertTrue(index.photos(for: june).contains(june.cover))
    }

    func testResultsResolveToTheirPhotosAndTimelinePosts() throws {
        let lisbon = try XCTUnwrap(index.query("lisbon").first)
        XCTAssertEqual(lisbon.kind, .place)
        XCTAssertEqual(lisbon.photoCount, 24)
        XCTAssertEqual(index.photos(for: lisbon), library.photos(inPlace: "Lisbon, Portugal"))
        let posts = index.posts(for: lisbon)
        XCTAssertEqual(posts.flatMap(\.photos), index.photos(for: lisbon))
        XCTAssertTrue(posts.allSatisfy { library.timeline.contains($0) })

        let trip = try XCTUnwrap(index.query("portugal").first)
        XCTAssertEqual(trip.subtitle, "June 2025")
        XCTAssertEqual(index.photos(for: trip), library.trips[0].photos)
        XCTAssertEqual(index.posts(for: trip).flatMap(\.photos), library.trips[0].photos)

        XCTAssertEqual(Set(index.query("o").map(\.id)).count, index.query("o").count)
    }

    func testExploreGridIsASeededShuffleOfDistinctShots() {
        let grid = index.exploreGrid(seed: 7)
        XCTAssertEqual(grid, index.exploreGrid(seed: 7))
        XCTAssertNotEqual(grid, index.exploreGrid(seed: 8))
        XCTAssertEqual(Set(grid.map(\.key)).count, grid.count)
        // Exactly one photo from every burst, nothing else left out.
        let shots = library.removingBurstDuplicates(from: library.photos)
        XCTAssertEqual(Set(grid), Set(shots))
        XCTAssertLessThan(shots.count, library.photos.count)
        XCTAssertNotEqual(grid, shots, "shuffled, not chronological")
    }

    func testExploreGridDoesNotLetOneBigMomentCrowdTheTop() {
        // One 40-shot afternoon among 40 single-shot days: unweighted, it would fill half of any prefix.
        var b = LibraryBuilder()
        b.add(.lisbon, 2025, 6, 1, 10, count: 40)
        for day in 1...28 { b.add(.portland, 2025, 7, day) }
        for day in 1...12 { b.add(.portland, 2025, 8, day) }
        let index = SearchIndex(library: b.library)
        let fromBigMoment = (0..<50).map { seed in
            index.exploreGrid(seed: UInt64(seed)).prefix(20).filter { $0.place == "Lisbon, Portugal" }.count
        }.reduce(0, +)
        XCTAssertLessThan(Double(fromBigMoment) / 50, 6)
        XCTAssertGreaterThan(fromBigMoment, 0)
    }
}
