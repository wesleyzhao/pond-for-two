import XCTest
import PondCore
@testable import QuestionsCore

/// Couples using Deep End for two years on the shipped questions, held against the rules.
final class QuestionPickerSimulationTests: XCTestCase {
    private let twoYears = 730
    private let defaults = Set(QuestionSettings.defaultPacks)

    private func defaultQuestionIDs(_ library: QuestionLibrary) -> Set<String> {
        Set(library.packs.filter { defaults.contains($0.id) }.flatMap(\.questions).map(\.id))
    }

    func testTwoYearsOnTheDefaultPacksFollowEveryRule() throws {
        let library = try QuestionLibrary.bundled()
        for space in ["space-1", "space-2", "space-3"] {
            var couple = Couple(space: space, library: library, enabled: defaults)
            try couple.open(days: twoYears)
            couple.assertEveryDayFollowsTheRules()

            // No repeat before every one of the 302 default questions has been asked.
            XCTAssertEqual(Set(couple.asked.prefix(302)), defaultQuestionIDs(library), space)
            // Then the oldest come round again: the second round is the first, in order.
            XCTAssertEqual(Array(couple.asked[302..<604]), Array(couple.asked[0..<302]), space)
            XCTAssertEqual(Array(couple.asked[604..<730]), Array(couple.asked[0..<126]), space)
            // Only depth 1 and 2 in the first 14 days, and depth 3 does come later.
            let depths = couple.asked.compactMap { library.question(id: $0)?.depth }
            XCTAssertLessThanOrEqual(try XCTUnwrap(depths.prefix(14).max()), 2, space)
            XCTAssertTrue(depths[14..<302].contains(3), space)
            // Packs are mixed. The rule that holds on every day (a pack repeats only when no
            // other pack has a candidate) is checked above. The longest run is a measurement
            // for these three couples, not a promise: a run grows only at the end of a round,
            // when one pack has questions left. Of 150 other couples, 148 stayed at 3 or less
            // and the longest run was 5.
            XCTAssertLessThanOrEqual(couple.longestPackRun, 3, space)
            XCTAssertGreaterThanOrEqual(Set(couple.packs.prefix(14)).count, 4, "the first two weeks use several packs, \(space)")
        }
    }

    func testTwoPhonesSimulatingTheSameCoupleGetTheSameTwoYears() throws {
        var one = Couple(library: try QuestionLibrary.bundled(), enabled: defaults)
        var other = Couple(library: try QuestionLibrary.bundled(), enabled: defaults)
        XCTAssertEqual(try one.open(days: twoYears), try other.open(days: twoYears))
    }

    func testTwoCouplesGetDifferentYears() throws {
        var one = Couple(space: "space-1", library: try QuestionLibrary.bundled(), enabled: defaults)
        var other = Couple(space: "space-2", library: try QuestionLibrary.bundled(), enabled: defaults)
        let same = zip(try one.open(days: 302), try other.open(days: 302)).filter { $0.0 == $0.1 }.count
        XCTAssertLessThan(same, 30)
    }

    func testChangingPacksMidwayNeverDrawsADisabledPackAndNeverRepeatsEarly() throws {
        let library = try QuestionLibrary.bundled()
        var couple = Couple(library: library, enabled: defaults)
        try couple.open(days: 60)
        let playAskedEarly = Set(zip(couple.asked, couple.packs).filter { $0.1 == "play" }.map(\.0))
        XCTAssertFalse(playAskedEarly.isEmpty)

        // Play goes off and spark comes on.
        couple.enabled.remove("play")
        couple.enabled.insert("spark")
        try couple.open(days: 140)
        XCTAssertFalse(couple.packs[60...].contains("play"))
        XCTAssertTrue(couple.packs[60...].contains("spark"))

        // Play comes back: what was asked from it before it went off stays asked.
        couple.enabled.insert("play")
        try couple.open(days: 100)
        XCTAssertTrue(couple.packs[200...].contains("play"))
        XCTAssertTrue(playAskedEarly.isDisjoint(with: couple.asked[60...]))
        XCTAssertEqual(Set(couple.asked).count, 300, "300 days, 300 different questions")

        // On to two years: 344 questions are enabled, so the first repeat is on day 345.
        try couple.open(days: twoYears - 300)
        XCTAssertEqual(Set(couple.asked.prefix(344)).count, 344)
        XCTAssertEqual(couple.asked[344], couple.asked[0])
        couple.assertEveryDayFollowsTheRules()
    }

    func testAPackEnabledAfterEverythingWasAskedIsDrawnBeforeAnyRepeat() throws {
        let library = try QuestionLibrary.bundled()
        var couple = Couple(library: library, enabled: defaults)
        try couple.open(days: 310)
        couple.enabled.insert("forever")
        let next = try couple.open(days: 43)
        XCTAssertEqual(Set(next.map(\.pack)), ["forever"])
        XCTAssertEqual(Set(next.map(\.question)).count, 43)
        couple.assertEveryDayFollowsTheRules()
    }

    func testWithOnlyForeverEnabledTwoYearsStayInThatPack() throws {
        let library = try QuestionLibrary.bundled()
        var couple = Couple(library: library, enabled: ["forever"])
        try couple.open(days: twoYears)
        couple.assertEveryDayFollowsTheRules()
        XCTAssertEqual(Set(couple.packs), ["forever"])
        XCTAssertEqual(Set(couple.asked.prefix(43)).count, 43)
        XCTAssertLessThanOrEqual(try XCTUnwrap(couple.asked.prefix(14).compactMap { library.question(id: $0)?.depth }.max()), 2)
        for index in 43..<twoYears {
            XCTAssertEqual(couple.asked[index], couple.asked[index - 43])
        }
    }

    func testEveryShippedPackAloneCanFillTheFirstFourteenDaysWithLightQuestions() throws {
        // What makes "only depth 1 and 2 in the first 14 days" hold whatever a couple enables.
        for pack in try QuestionLibrary.bundled().packs {
            XCTAssertGreaterThanOrEqual(pack.questions.filter { $0.depth <= QuestionPicker.gentleDepth }.count, QuestionPicker.gentleDays, pack.id)
        }
    }

    func testACoupleThatOpensEveryThirdDayFollowsTheSameRules() throws {
        var couple = Couple(library: try QuestionLibrary.bundled(), enabled: defaults)
        try couple.open(days: twoYears / 3, every: 3)
        couple.assertEveryDayFollowsTheRules()
        XCTAssertEqual(Set(couple.asked).count, twoYears / 3)
        // 243 days opened; the last is 726 days after December 27, 2026, across a leap day.
        XCTAssertEqual(couple.log.last?.day, DayStamp(year: 2028, month: 12, day: 22))
    }
}
