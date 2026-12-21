import XCTest
@testable import LiftCore

/// Weight suggestions and reps placeholders for every row of 119 exercises (19 written by hand,
/// 100 generated from a fixed seed), against the page's `daySuggest`, `lastW`, `suggestW`, the
/// placeholders it renders, and what its tick stores.
final class ParitySuggestTests: XCTestCase {
    func testTheWeightFromAnEarlierSetOfTheSessionIsThePages() throws {
        try forEachRow { book, item, sets, index, _, expected, place in
            let weight = book.weightFromEarlierSet(for: item.exercise, sets: sets, index: index)
            XCTAssertEqual(weight.map(JSNumber.text), expected["day"].string, place)
        }
    }

    func testTheWeightFromLastTimeIsThePages() throws {
        try forEachRow { book, item, sets, index, lastTime, expected, place in
            XCTAssertEqual(book.weightFromLastTime(for: item.exercise, sets: sets, index: index, lastTime: lastTime), expected["last"].string, place)
        }
    }

    func testTheSuggestionAndItsSourceAreThePages() throws {
        let sources: [WeightSuggestion.Source: String] = [.earlierSet: "day", .target: "target", .lastTime: "last"]
        var seen: Set<String> = []
        try forEachRow { book, item, sets, index, lastTime, expected, place in
            let suggestion = book.weightSuggestion(for: item.exercise, sets: sets, index: index, lastTime: lastTime)
            XCTAssertEqual(suggestion?.text, expected["sug"][0].string, place)
            XCTAssertEqual(suggestion.flatMap { sources[$0.source] }, expected["sug"][1].string, place)
            XCTAssertEqual(suggestion?.text ?? "–", expected["wph"].string, "\(place): the weight field's placeholder")
            seen.insert(expected["sug"][1].string ?? "none")
        }
        XCTAssertEqual(seen, ["day", "target", "last", "none"], "the fixture should reach every source")
    }

    func testTheRepsPlaceholderIsThePages() throws {
        try forEachRow { book, item, sets, index, lastTime, expected, place in
            let placeholder = book.repsPlaceholder(for: item.exercise, sets: sets, index: index, lastTime: lastTime)
            XCTAssertEqual(placeholder ?? "–", expected["rph"].string, place)
        }
    }

    func testTickingAnOpenRowStoresTheWeightAndRepsThePageStores() throws {
        var ticked = 0
        try forEachRow { book, item, sets, index, _, expected, place in
            guard !expected["ticked"].isNull else { return XCTAssertTrue(sets[index].done, "\(place): only a ticked row is left alone") }
            var session = LiftSession(book: book)
            let ids = IDs()
            let day = try XCTUnwrap(DayKey(place.split(separator: " ").first.map(String.init) ?? ""))
            try session.tick(SetRef(day: day, exercise: item.key, set: sets[index].id), now: Date(timeIntervalSince1970: 1_797_872_400), today: "2026-12-21", newID: ids.next)
            let stored = try XCTUnwrap(session.book.days[day]?.exercises[item.key]?.sets[index])
            XCTAssertEqual([stored.weight, stored.reps], expected["ticked"].strings, place)
            XCTAssertTrue(stored.done, place)
            ticked += 1
        }
        XCTAssertGreaterThan(ticked, 400)
    }

    func testRepsCountedTowardARepTotalAreThePages() throws {
        var totals = 0
        for fixture in try Fixtures.parity.get()["suggest"].array {
            let (book, day, item) = try subject(fixture)
            guard item.exercise.kind == .total else { continue }
            XCTAssertEqual(book.repsDone(in: book.sets(of: item, on: day)), fixture["repsDone"].int, fixture["name"].string ?? "?")
            totals += 1
        }
        XCTAssertGreaterThan(totals, 3)
    }

    func testRepsDoneIgnoresUntickedRowsFractionsAndWords() throws {
        let book = LiftBook(program: try Fixtures.program(.full))
        let rows = [
            SetLog(id: "a", reps: "40", done: true), SetLog(id: "b", reps: "35", done: false), SetLog(id: "c", reps: "12.9", done: true),
            SetLog(id: "d", reps: "many", done: true), SetLog(id: "e", reps: " 8 each", done: true), SetLog(id: "f", reps: "", done: true),
        ]
        XCTAssertEqual(book.repsDone(in: rows), 60)
        XCTAssertEqual(book.repsDone(in: []), 0)
    }

    private func subject(_ fixture: JSON) throws -> (LiftBook, DayKey, DayExercise) {
        let book = try Fixtures.book(fixture)
        let day = DayKey(week: try XCTUnwrap(fixture["w"].int), day: try XCTUnwrap(fixture["d"].int))
        return (book, day, try XCTUnwrap(book.exercise(fixture["key"].string ?? "", on: day)))
    }

    private func forEachRow(_ check: (LiftBook, DayExercise, [SetLog], Int, LastTime?, JSON, String) throws -> Void) throws {
        let cases = try Fixtures.parity.get()["suggest"].array
        XCTAssertEqual(cases.count, 119)
        var rows = 0
        for (number, fixture) in cases.enumerated() {
            let (book, day, item) = try subject(fixture)
            let sets = book.sets(of: item, on: day)
            let lastTime = book.lastTime(before: day, named: book.displayName(of: item, on: day))
            XCTAssertEqual(sets.count, fixture["rows"].array.count, fixture["name"].string ?? "?")
            for (index, expected) in fixture["rows"].array.enumerated() where index < sets.count {
                try check(book, item, sets, index, lastTime, expected, "\(day.text) \(item.key) row \(index), case \(number): \(fixture["name"].string ?? "?")")
                rows += 1
            }
        }
        XCTAssertEqual(rows, 770)
    }
}
