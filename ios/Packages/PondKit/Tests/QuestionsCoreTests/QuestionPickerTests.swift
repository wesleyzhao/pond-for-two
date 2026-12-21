import XCTest
import PondCore
@testable import QuestionsCore

/// The picker's rules one at a time, on libraries small enough to reason about by hand.
final class QuestionPickerTests: XCTestCase {
    private let day = DayStamp(year: 2026, month: 12, day: 31)

    /// A history of `count` days ending the day before `day`, each pinned to a question this
    /// build does not have, from pack `pack`.
    private func foreignHistory(days count: Int, pack: String = "elsewhere") throws -> [DayStamp: QuestionOfDay] {
        var history: [DayStamp: QuestionOfDay] = [:]
        for offset in 1...count {
            let past = try XCTUnwrap(GregorianDay.day(day, adding: -offset))
            history[past] = try decoded(from: """
            {"v": 1, "question": "\(pack)-\(900 + offset)", "pack": "\(pack)", "packTitle": "Elsewhere", "kind": "open", "text": "From a newer build?"}
            """)
        }
        return history
    }

    // MARK: What is drawn from

    func testADayThatIsAlreadyPinnedKeepsItsQuestion() throws {
        let library = try Fixtures.library([("a", [1, 1, 1])])
        let pinned = QuestionOfDay(Fixtures.question("gone", 7), in: Fixtures.pack("gone", depths: []))
        XCTAssertEqual(
            QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: ["a"], history: [day: pinned]),
            pinned
        )
    }

    func testThePinnedQuestionIsACopyOfTheLibraryQuestionAndItsPack() throws {
        let library = try QuestionLibrary(packs: [QuestionPack(id: "a", title: "Pack A", blurb: "B", questions: [Fixtures.question("a", 1, pick: true)])])
        let pinned = try XCTUnwrap(QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: ["a"], history: [:]))
        XCTAssertEqual(pinned, QuestionOfDay(Fixtures.question("a", 1, pick: true), in: try XCTUnwrap(library.pack(id: "a"))))
        XCTAssertEqual(pinned.options, ["This", "That"])
        XCTAssertEqual(pinned.packTitle, "Pack A")
    }

    func testAQuestionFromADisabledPackIsNeverDrawn() throws {
        var couple = Couple(library: try Fixtures.library([("on", [1, 2, 3]), ("off", [1, 1, 1, 1, 1, 1])]), enabled: ["on"])
        try couple.open(days: 12)
        XCTAssertEqual(Set(couple.packs), ["on"])
    }

    func testNoQuestionWhenThisBuildHasNoneOfTheEnabledPacks() throws {
        let library = try Fixtures.library([("a", [1])])
        for enabled in [[], ["travel"], ["A"], [""]] as [Set<String>] {
            XCTAssertNil(QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: enabled, history: [:]))
        }
    }

    func testEnabledPacksThisBuildDoesNotHaveAreIgnored() throws {
        let library = try Fixtures.library([("a", [1])])
        let pinned = QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: ["travel", "a"], history: [:])
        XCTAssertEqual(pinned?.question, "a-001")
    }

    // MARK: No repeats, then the oldest again

    func testNoQuestionRepeatsWhileAnUnaskedOneRemains() throws {
        var couple = Couple(library: try Fixtures.library([("a", [1, 1, 1, 1]), ("b", [1, 1, 1])]), enabled: ["a", "b"])
        try couple.open(days: 7)
        XCTAssertEqual(Set(couple.asked).count, 7)
    }

    func testWhenEverythingHasBeenAskedTheOldestComeRoundAgainInTheSameOrder() throws {
        var couple = Couple(library: try Fixtures.library([("a", [1, 2, 3]), ("b", [1, 2])]), enabled: ["a", "b"])
        try couple.open(days: 15)
        XCTAssertEqual(Array(couple.asked[5..<10]), Array(couple.asked[0..<5]))
        XCTAssertEqual(Array(couple.asked[10..<15]), Array(couple.asked[0..<5]))
    }

    func testAQuestionAskedTwiceCountsFromItsLatestDay() throws {
        // a-001 was asked first and again last, so a-002 is now the one asked longest ago.
        let library = try Fixtures.library([("a", [1, 1])])
        let pack = try XCTUnwrap(library.pack(id: "a"))
        var history: [DayStamp: QuestionOfDay] = [:]
        for (offset, question) in [(3, 0), (2, 1), (1, 0)] {
            history[try XCTUnwrap(GregorianDay.day(day, adding: -offset))] = QuestionOfDay(pack.questions[question], in: pack)
        }
        let pinned = QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: ["a"], history: history)
        XCTAssertEqual(pinned?.question, "a-002")
    }

    func testALibraryOfOneQuestionAsksItEveryDay() throws {
        var couple = Couple(library: try Fixtures.library([("a", [3])]), enabled: ["a"])
        try couple.open(days: 5)
        XCTAssertEqual(couple.asked, Array(repeating: "a-001", count: 5))
    }

    // MARK: The first 14 days

    func testTheFirstFourteenDaysDrawOnlyDepthOneAndTwo() throws {
        let depths = Array(repeating: 3, count: 30) + Array(repeating: 1, count: 7) + Array(repeating: 2, count: 7)
        for space in ["s1", "s2", "s3", "s4", "s5"] {
            var couple = Couple(space: space, library: try Fixtures.library([("a", depths), ("b", depths)]), enabled: ["a", "b"])
            let pinned = try couple.open(days: 15)
            let ids = Set(pinned.prefix(14).map(\.question))
            XCTAssertEqual(ids.compactMap { couple.library.question(id: $0) }.filter { $0.depth <= 2 }.count, 14, space)
            couple.assertEveryDayFollowsTheRules()
        }
    }

    func testDepthThreeIsDrawnFromTheFifteenthDayOn() throws {
        // 14 light questions and 40 deep ones: after two weeks only deep ones are left.
        var couple = Couple(library: try Fixtures.library([("a", Array(repeating: 1, count: 14) + Array(repeating: 3, count: 40))]), enabled: ["a"])
        let pinned = try couple.open(days: 20)
        XCTAssertEqual(pinned.map { couple.library.question(id: $0.question)?.depth }, Array(repeating: 1, count: 14) + Array(repeating: 3, count: 6))
    }

    func testQuestionDaysAreCountedNotCalendarDays() throws {
        // A couple that opens Deep End once a week is still in its first 14 days after 13 weeks.
        var couple = Couple(library: try Fixtures.library([("a", Array(repeating: 3, count: 40) + Array(repeating: 2, count: 14))]), enabled: ["a"])
        let pinned = try couple.open(days: 14, every: 7)
        XCTAssertEqual(pinned.compactMap { couple.library.question(id: $0.question)?.depth }, Array(repeating: 2, count: 14))
    }

    func testWithFewerThanFourteenLightQuestionsDepthThreeComesBeforeARepeat() throws {
        // 3 light questions and 13 deep ones, 16 in all.
        var couple = Couple(library: try Fixtures.library([("a", [1, 3, 3, 2, 3, 3, 3, 1, 3, 3, 3, 3, 3, 3, 3, 3])]), enabled: ["a"])
        let pinned = try couple.open(days: 17)
        let depths = pinned.compactMap { couple.library.question(id: $0.question)?.depth }
        XCTAssertEqual(depths.prefix(3).sorted(), [1, 1, 2], "the light ones come first")
        XCTAssertEqual(Array(depths[3..<16]), Array(repeating: 3, count: 13), "then the deep ones, before any repeat")
        XCTAssertEqual(Set(couple.asked.prefix(16)).count, 16)
        XCTAssertEqual(couple.asked[16], couple.asked[0], "and only then the oldest again")
        couple.assertEveryDayFollowsTheRules()
    }

    func testInTheFirstFourteenDaysALightQuestionComesBeforeAChangeOfPack() throws {
        // One pack has only light questions and the other only deep ones. Mixing alone would
        // send day 2 to the deep pack; the depth rule is applied first and keeps it out.
        let library = try Fixtures.library([("light", Array(repeating: 1, count: 20)), ("deep", Array(repeating: 3, count: 20))])
        for space in ["s1", "s2", "s3", "s4", "s5"] {
            var couple = Couple(space: space, library: library, enabled: ["light", "deep"])
            try couple.open(days: 16)
            XCTAssertEqual(Array(couple.packs.prefix(14)), Array(repeating: "light", count: 14), space)
            XCTAssertEqual(Array(couple.packs[14...]), ["deep", "light"], "from day 15 on the packs take turns, \(space)")
            couple.assertEveryDayFollowsTheRules()
        }
    }

    func testWithOnlyDepthThreeQuestionsADayStillGetsOne() throws {
        var couple = Couple(library: try Fixtures.library([("a", [3, 3, 3])]), enabled: ["a"])
        try couple.open(days: 3)
        XCTAssertEqual(Set(couple.asked).count, 3)
    }

    // MARK: Mixing packs

    func testTwoPacksAlternateWhileBothHaveUnaskedQuestions() throws {
        let ten = Array(repeating: 1, count: 10)
        for space in ["s1", "s2", "s3"] {
            var couple = Couple(space: space, library: try Fixtures.library([("a", ten), ("b", ten)]), enabled: ["a", "b"])
            try couple.open(days: 20)
            XCTAssertEqual(couple.longestPackRun, 1, space)
        }
    }

    func testAPackRepeatsOnlyOnceTheOtherPacksAreUsedUp() throws {
        // 2 questions in one pack and 6 in the other: the small pack runs out, then the big one runs alone.
        var couple = Couple(library: try Fixtures.library([("small", [1, 1]), ("big", [1, 1, 1, 1, 1, 1])]), enabled: ["small", "big"])
        try couple.open(days: 8)
        XCTAssertEqual(Set(couple.asked).count, 8)
        couple.assertEveryDayFollowsTheRules()
        let lastSmall = try XCTUnwrap(couple.packs.lastIndex(of: "small"))
        XCTAssertEqual(Array(couple.packs[(lastSmall + 1)...]), Array(repeating: "big", count: 7 - lastSmall))
    }

    func testThePackOfAQuestionThisBuildDoesNotHaveStillCountsAsYesterdaysPack() throws {
        let library = try Fixtures.library([("a", Array(repeating: 1, count: 30)), ("b", [1])])
        let history = try foreignHistory(days: 1, pack: "a")
        for space in (1...40).map({ "space-\($0)" }) {
            let pinned = QuestionPicker.question(for: day, space: space, library: library, enabledPacks: ["a", "b"], history: history)
            XCTAssertEqual(pinned?.question, "b-001", space)
        }
    }

    func testThePreviousQuestionDayIsTheLastOneBeforeTheDayBeingOpened() throws {
        // The partner's phone already pinned tomorrow, from pack b. Yesterday was pack a, and
        // yesterday is the day that counts: today comes from b, not from a.
        let library = try Fixtures.library([("a", Array(repeating: 1, count: 30)), ("b", Array(repeating: 1, count: 30))])
        let packA = try XCTUnwrap(library.pack(id: "a"))
        let packB = try XCTUnwrap(library.pack(id: "b"))
        let history = [
            try XCTUnwrap(GregorianDay.day(day, adding: -1)): QuestionOfDay(packA.questions[0], in: packA),
            try XCTUnwrap(GregorianDay.day(day, adding: 1)): QuestionOfDay(packB.questions[0], in: packB),
        ]
        for space in (1...40).map({ "space-\($0)" }) {
            let pinned = QuestionPicker.question(for: day, space: space, library: library, enabledPacks: ["a", "b"], history: history)
            XCTAssertEqual(pinned?.pack, "b", space)
        }
    }

    // MARK: History this build does not know

    func testDaysPinnedToQuestionsThisBuildDoesNotHaveCountTowardTheFirstFourteen() throws {
        let library = try Fixtures.library([("a", [1, 3, 3, 3, 3, 3, 3, 3, 3, 3])])
        let spaces = (1...40).map { "space-\($0)" }
        let after13 = try foreignHistory(days: 13)
        XCTAssertEqual(
            Set(spaces.map { QuestionPicker.question(for: day, space: $0, library: library, enabledPacks: ["a"], history: after13)?.question }),
            ["a-001"], "still one of the first 14 days: only the light question"
        )
        let after14 = try foreignHistory(days: 14)
        let drawn = Set(spaces.compactMap { QuestionPicker.question(for: day, space: $0, library: library, enabledPacks: ["a"], history: after14)?.question })
        XCTAssertGreaterThan(drawn.count, 5, "day 15: the deep ones are in the draw")
    }

    func testDaysAfterTheOneBeingOpenedAlsoCountAsAsked() throws {
        // The partner's phone already pinned tomorrow; today must not get the same question.
        let library = try Fixtures.library([("a", [1, 1])])
        let pack = try XCTUnwrap(library.pack(id: "a"))
        let tomorrow = try XCTUnwrap(GregorianDay.day(day, adding: 1))
        let pinned = QuestionPicker.question(
            for: day, space: "s", library: library, enabledPacks: ["a"], history: [tomorrow: QuestionOfDay(pack.questions[0], in: pack)]
        )
        XCTAssertEqual(pinned?.question, "a-002")
    }

    // MARK: The same on both phones

    func testTheSameInputsAlwaysGiveTheSameQuestion() throws {
        let library = try QuestionLibrary.bundled()
        let enabled = Set(QuestionSettings.defaultPacks)
        let first = QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: enabled, history: [:])
        for _ in 0..<20 {
            XCTAssertEqual(QuestionPicker.question(for: day, space: "s", library: library, enabledPacks: enabled, history: [:]), first)
        }
    }

    func testTwoPhonesThatBuiltTheSameHistoryInDifferentOrdersAgree() throws {
        var couple = Couple(library: try QuestionLibrary.bundled(), enabled: Set(QuestionSettings.defaultPacks))
        try couple.open(days: 40)
        let next = try XCTUnwrap(GregorianDay.day(try XCTUnwrap(couple.log.last).day, adding: 1))

        // The other phone loaded its own library and received the same days newest first.
        var otherHistory: [DayStamp: QuestionOfDay] = [:]
        for opened in couple.log.reversed() { otherHistory[opened.day] = opened.pinned }
        let otherEnabled = Set(QuestionSettings.defaultPacks.reversed())

        XCTAssertEqual(
            QuestionPicker.question(for: next, space: couple.space, library: couple.library, enabledPacks: couple.enabled, history: couple.history),
            QuestionPicker.question(for: next, space: couple.space, library: try QuestionLibrary.bundled(), enabledPacks: otherEnabled, history: otherHistory)
        )
    }

    func testTheOrderOfPacksInTheFileDoesNotChangeTheDraw() throws {
        let packs = [("a", [1, 2, 1, 2]), ("b", [2, 1, 2, 1]), ("c", [1, 1, 2, 2])]
        var forward = Couple(library: try Fixtures.library(packs), enabled: ["a", "b", "c"])
        var backward = Couple(library: try Fixtures.library(packs.reversed()), enabled: ["a", "b", "c"])
        XCTAssertEqual(try forward.open(days: 24).map(\.question), try backward.open(days: 24).map(\.question))
    }

    func testTheDrawIsTheOneBuildsInTheFieldAlreadyMake() throws {
        // Known answers, written down from the first build. A failure here means the draw
        // changed: a phone on this build and a phone on an earlier one would pin different
        // questions for the same day. Do not update the ids to make this pass. Give the draw
        // a new name and decide first what two builds that disagree should do.
        let ten = Array(repeating: 1, count: 10)
        var small = Couple(space: "space-1", library: try Fixtures.library([("a", ten), ("b", ten), ("c", ten)]), enabled: ["a", "b", "c"])
        XCTAssertEqual(try small.open(days: 8).map(\.question), [
            "a-007", "c-009", "a-002", "b-005", "c-002", "b-001", "c-004", "a-005",
        ])

        // The same for the shipped packs. This also fails when a default pack gains, loses or
        // renames a question, which changes what is drawn just as much.
        var shipped = Couple(space: "space-1", library: try QuestionLibrary.bundled(), enabled: Set(QuestionSettings.defaultPacks))
        XCTAssertEqual(try shipped.open(days: 8).map(\.question), [
            "deep-030", "warmup-029", "daily-022", "dreams-037", "play-033", "memory-015", "thanks-012", "deep-021",
        ])
        XCTAssertEqual(shipped.log.first?.day, DayStamp(year: 2026, month: 12, day: 27))
    }

    func testAnotherSpaceOrAnotherDayGetsAnotherDraw() throws {
        let library = try QuestionLibrary.bundled()
        let enabled = Set(QuestionSettings.defaultPacks)
        let bySpace = Set((1...40).map { QuestionPicker.question(for: day, space: "space-\($0)", library: library, enabledPacks: enabled, history: [:])?.question })
        XCTAssertGreaterThan(bySpace.count, 20)
        let byDay = Set(try (1...40).map { offset in
            QuestionPicker.question(for: try XCTUnwrap(GregorianDay.day(day, adding: offset)), space: "s", library: library, enabledPacks: enabled, history: [:])?.question
        })
        XCTAssertGreaterThan(byDay.count, 20)
    }
}
