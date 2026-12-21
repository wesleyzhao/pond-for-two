import XCTest
import PondCore
@testable import QuestionsCore

final class QuestionDaysTests: XCTestCase {
    private let today = DayStamp(year: 2027, month: 1, day: 2)
    private var mine: Answer { get throws { try Fixtures.answer(to: Fixtures.openDay, "Mine.") } }
    private var theirs: Answer { get throws { try Fixtures.answer(to: Fixtures.openDay, "Theirs.") } }

    // MARK: Phases

    func testWithoutAnAnswerOfMineTheDayIsUnansweredAndSaysWhetherMyPartnerAnswered() {
        XCTAssertEqual(QuestionDays.phase(of: DayAnswers(), revealSeen: false), .unanswered(partnerAnswered: false))
        XCTAssertEqual(QuestionDays.phase(of: DayAnswers(partnerAnswered: true), revealSeen: false), .unanswered(partnerAnswered: true))
    }

    func testMyPartnersAnswerIsNeverShownBeforeIAnswer() throws {
        // The server would not send it; if a phone holds it anyway, the phase still hides it.
        let leaked = DayAnswers(partnerAnswered: false, theirs: try theirs)
        XCTAssertEqual(QuestionDays.phase(of: leaked, revealSeen: false), .unanswered(partnerAnswered: true))
        XCTAssertEqual(QuestionDays.phase(of: leaked, revealSeen: true), .unanswered(partnerAnswered: true))
    }

    func testAnAnswerLockedInButNotYetAcceptedIsSending() throws {
        XCTAssertEqual(QuestionDays.phase(of: DayAnswers(mine: try mine, mineIsPending: true), revealSeen: false), .sending(mine: try mine))
    }

    func testWhileMyAnswerIsSendingMyPartnersStaysHidden() throws {
        let answers = DayAnswers(mine: try mine, mineIsPending: true, partnerAnswered: true, theirs: try theirs)
        XCTAssertEqual(QuestionDays.phase(of: answers, revealSeen: false), .sending(mine: try mine))
    }

    func testOnceMyAnswerIsAcceptedIWaitForMyPartner() throws {
        XCTAssertEqual(QuestionDays.phase(of: DayAnswers(mine: try mine), revealSeen: false), .waiting(mine: try mine))
        // My partner has answered but this phone has not been sent the unsealed answer yet.
        XCTAssertEqual(QuestionDays.phase(of: DayAnswers(mine: try mine, partnerAnswered: true), revealSeen: false), .waiting(mine: try mine))
    }

    func testWithBothAnswersThePairIsRevealedAndTheFirstLookHappensOnce() throws {
        let answers = DayAnswers(mine: try mine, partnerAnswered: true, theirs: try theirs)
        XCTAssertEqual(QuestionDays.phase(of: answers, revealSeen: false), .revealed(mine: try mine, theirs: try theirs, firstLook: true))
        XCTAssertEqual(QuestionDays.phase(of: answers, revealSeen: true), .revealed(mine: try mine, theirs: try theirs, firstLook: false))
    }

    func testAPickIsRevealedWithBothChoices() throws {
        let tea = try Fixtures.answer(to: Fixtures.pickDay, "", choice: 0)
        let coffee = try Fixtures.answer(to: Fixtures.pickDay, "Obviously.", choice: 1)
        guard case .revealed(let mine, let theirs, _) = QuestionDays.phase(of: DayAnswers(mine: tea, theirs: coffee), revealSeen: false) else {
            return XCTFail("expected the pair")
        }
        XCTAssertEqual(mine.chosenOption(in: Fixtures.pickDay), "Tea")
        XCTAssertEqual(theirs.chosenOption(in: Fixtures.pickDay), "Coffee")
        XCTAssertEqual(theirs.text, "Obviously.")
    }

    // MARK: One day

    func testADayWithoutAPinnedQuestionHasNoState() throws {
        XCTAssertNil(QuestionDays.state(of: today, question: nil, answers: DayAnswers(), revealSeen: false))
        XCTAssertNil(QuestionDays.state(of: today, question: nil, answers: DayAnswers(mine: try mine, theirs: try theirs), revealSeen: false))
    }

    func testADayWithAPinnedQuestionShowsItWithItsPhase() throws {
        let state = try XCTUnwrap(QuestionDays.state(of: today, question: Fixtures.openDay, answers: DayAnswers(partnerAnswered: true), revealSeen: false))
        XCTAssertEqual(state.day, today)
        XCTAssertEqual(state.id, today)
        XCTAssertEqual(state.question, Fixtures.openDay)
        XCTAssertEqual(state.phase, .unanswered(partnerAnswered: true))
        XCTAssertFalse(state.iAnswered)
        XCTAssertTrue(state.partnerAnswered)
    }

    func testWhoHasAnsweredIsKnownInEveryPhase() throws {
        let cases: [(DayAnswers, me: Bool, partner: Bool)] = [
            (DayAnswers(), false, false),
            (DayAnswers(partnerAnswered: true), false, true),
            (DayAnswers(mine: try mine, mineIsPending: true), true, false),
            (DayAnswers(mine: try mine, mineIsPending: true, partnerAnswered: true), true, true),
            (DayAnswers(mine: try mine), true, false),
            (DayAnswers(mine: try mine, partnerAnswered: true), true, true),
            (DayAnswers(mine: try mine, theirs: try theirs), true, true),
        ]
        for (answers, me, partner) in cases {
            let state = try XCTUnwrap(QuestionDays.state(of: today, question: Fixtures.openDay, answers: answers, revealSeen: false))
            XCTAssertEqual(state.iAnswered, me, "\(answers)")
            XCTAssertEqual(state.partnerAnswered, partner, "\(answers)")
        }
    }

    // MARK: History

    private func day(_ offset: Int) throws -> DayStamp {
        try XCTUnwrap(GregorianDay.day(today, adding: offset))
    }

    func testHistoryListsPastDaysNewestFirstAcrossAYearEnd() throws {
        // Given out of order, with a gap, across December 31.
        let questions = [try day(-5): Fixtures.openDay, try day(-1): Fixtures.pickDay, try day(-2): Fixtures.openDay, try day(-9): Fixtures.openDay]
        let history = QuestionDays.history(questions: questions, answers: [:], seenReveals: [], before: today)
        XCTAssertEqual(history.map(\.day), [
            DayStamp(year: 2027, month: 1, day: 1), DayStamp(year: 2026, month: 12, day: 31),
            DayStamp(year: 2026, month: 12, day: 28), DayStamp(year: 2026, month: 12, day: 24),
        ])
        XCTAssertEqual(history.map(\.question), [Fixtures.pickDay, Fixtures.openDay, Fixtures.openDay, Fixtures.openDay])
    }

    func testHistoryLeavesOutTodayAndLaterDays() throws {
        let questions = [today: Fixtures.openDay, try day(1): Fixtures.openDay, try day(-1): Fixtures.openDay]
        XCTAssertEqual(QuestionDays.history(questions: questions, answers: [:], seenReveals: [], before: today).map(\.day), [try day(-1)])
    }

    func testHistoryIsEmptyWithoutPinnedDays() throws {
        XCTAssertEqual(QuestionDays.history(questions: [:], answers: [:], seenReveals: [], before: today), [])
        // Answers for a day that has no pinned question do not make a row.
        let answers = [try day(-1): DayAnswers(mine: try mine)]
        XCTAssertEqual(QuestionDays.history(questions: [:], answers: answers, seenReveals: [], before: today), [])
    }

    func testEachPastDayHasItsOwnPhase() throws {
        let questions = [try day(-1): Fixtures.openDay, try day(-2): Fixtures.openDay, try day(-3): Fixtures.openDay, try day(-4): Fixtures.openDay]
        let answers = [
            try day(-1): DayAnswers(partnerAnswered: true),
            try day(-2): DayAnswers(mine: try mine),
            try day(-3): DayAnswers(mine: try mine, partnerAnswered: true, theirs: try theirs),
        ]
        let history = QuestionDays.history(questions: questions, answers: answers, seenReveals: [try day(-3)], before: today)
        XCTAssertEqual(history.map(\.phase), [
            .unanswered(partnerAnswered: true),
            .waiting(mine: try mine),
            .revealed(mine: try mine, theirs: try theirs, firstLook: false),
            .unanswered(partnerAnswered: false),
        ])
    }

    func testAnUnansweredPastDayCanBeAnsweredLaterWhichRevealsItsPair() throws {
        let past = try day(-6)
        let questions = [past: Fixtures.openDay]
        // My partner answered that day; I did not.
        var answers = [past: DayAnswers(partnerAnswered: true)]
        XCTAssertEqual(
            QuestionDays.history(questions: questions, answers: answers, seenReveals: [], before: today).map(\.phase),
            [.unanswered(partnerAnswered: true)]
        )
        // Six days later I lock mine in.
        answers[past] = DayAnswers(mine: try mine, mineIsPending: true, partnerAnswered: true)
        XCTAssertEqual(
            QuestionDays.history(questions: questions, answers: answers, seenReveals: [], before: today).map(\.phase),
            [.sending(mine: try mine)]
        )
        // The server accepts it and sends back my partner's.
        answers[past] = DayAnswers(mine: try mine, partnerAnswered: true, theirs: try theirs)
        XCTAssertEqual(
            QuestionDays.history(questions: questions, answers: answers, seenReveals: [], before: today).map(\.phase),
            [.revealed(mine: try mine, theirs: try theirs, firstLook: true)]
        )
    }
}
