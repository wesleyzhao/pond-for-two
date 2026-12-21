import XCTest
import PondCore
@testable import QuestionsCore

/// A couple opening Deep End day after day and pinning what the picker gives, with a record
/// of each day so that a test can hold the whole run against the rules.
struct Couple {
    /// What happened on one day.
    struct Opened {
        var day: DayStamp
        var enabled: Set<String>
        var pinned: QuestionOfDay
    }

    let space: String
    let library: QuestionLibrary
    /// The packs that are on. A test changes this between calls to `open` to change packs midway.
    var enabled: Set<String>
    private(set) var history: [DayStamp: QuestionOfDay] = [:]
    private(set) var log: [Opened] = []
    private var nextDay: DayStamp

    /// Runs start five days before a year ends, so every run of some length crosses one.
    init(space: String = "space-1", library: QuestionLibrary, enabled: Set<String>, from start: DayStamp = DayStamp(year: 2026, month: 12, day: 27)) {
        self.space = space
        self.library = library
        self.enabled = enabled
        self.nextDay = start
    }

    /// Opens `count` days, one every `step` calendar days, and returns what was pinned.
    @discardableResult
    mutating func open(days count: Int, every step: Int = 1) throws -> [QuestionOfDay] {
        var pinned: [QuestionOfDay] = []
        for _ in 0..<count {
            let question = try XCTUnwrap(QuestionPicker.question(
                for: nextDay, space: space, library: library, enabledPacks: enabled, history: history
            ))
            history[nextDay] = question
            log.append(Opened(day: nextDay, enabled: enabled, pinned: question))
            pinned.append(question)
            nextDay = try XCTUnwrap(GregorianDay.day(nextDay, adding: step))
        }
        return pinned
    }

    /// The ids pinned so far, in order.
    var asked: [String] { log.map(\.pinned.question) }
    /// The pack ids pinned so far, in order.
    var packs: [String] { log.map(\.pinned.pack) }
}

extension Couple {
    /// Holds every day of the run against the picker's rules, worked out here a second time
    /// and without the draw: which questions were allowed that day, given the days before.
    ///
    /// For each day: the question is from an enabled pack; it is not a repeat while an unasked
    /// one remained; when none remained it is the one asked longest ago; in the first 14 days
    /// it is not depth 3 if a lighter one was allowed; and it is not from the previous day's
    /// pack if another pack had an allowed question.
    func assertEveryDayFollowsTheRules(file: StaticString = #filePath, line: UInt = #line) {
        var lastAsked: [String: Int] = [:]
        for (index, opened) in log.enumerated() {
            let at = "day \(index + 1) (\(opened.day)): \(opened.pinned.question)"
            let enabled = library.packs.filter { opened.enabled.contains($0.id) }
                .flatMap { pack in pack.questions.map { (id: $0.id, depth: $0.depth, pack: pack.id) } }
            XCTAssertTrue(enabled.contains { $0.id == opened.pinned.question }, "disabled or unknown, \(at)", file: file, line: line)

            var allowed = enabled.filter { lastAsked[$0.id] == nil }
            if allowed.isEmpty {
                let oldest = enabled.compactMap { lastAsked[$0.id] }.min()
                allowed = enabled.filter { lastAsked[$0.id] == oldest }
            }
            XCTAssertTrue(allowed.contains { $0.id == opened.pinned.question }, "a repeat, or not the oldest, \(at)", file: file, line: line)

            if index < 14, allowed.contains(where: { $0.depth <= 2 }) {
                allowed = allowed.filter { $0.depth <= 2 }
                XCTAssertTrue(allowed.contains { $0.id == opened.pinned.question }, "depth 3 too early, \(at)", file: file, line: line)
            }
            if index > 0, allowed.contains(where: { $0.pack != log[index - 1].pinned.pack }) {
                XCTAssertNotEqual(opened.pinned.pack, log[index - 1].pinned.pack, "same pack twice, \(at)", file: file, line: line)
            }
            lastAsked[opened.pinned.question] = index
        }
    }

    /// The longest run of consecutive days from one pack.
    var longestPackRun: Int {
        var longest = 0
        var run = 0
        for (index, pack) in packs.enumerated() {
            run = index > 0 && packs[index - 1] == pack ? run + 1 : 1
            longest = max(longest, run)
        }
        return longest
    }
}
