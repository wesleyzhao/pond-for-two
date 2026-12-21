import XCTest
@testable import QuestionsCore

final class QuestionSettingsTests: XCTestCase {
    // MARK: Defaults

    func testACoupleStartsWithTheSevenDefaultPacksAndAReminderAtEight() throws {
        let settings = QuestionSettings()
        XCTAssertEqual(settings.packs, ["warmup", "memory", "dreams", "daily", "deep", "thanks", "play"])
        XCTAssertEqual(settings.reminderMinute, 480)
        XCTAssertEqual(try stored(settings), [
            "v": 1, "packs": ["warmup", "memory", "dreams", "daily", "deep", "thanks", "play"], "reminderMinute": 480,
        ])
    }

    func testForeverAndSparkAreOptIn() {
        XCTAssertFalse(QuestionSettings().enabledPacks.contains("forever"))
        XCTAssertFalse(QuestionSettings().enabledPacks.contains("spark"))
    }

    func testTheDefaultPacksAreAllInTheBundledFileAndHoldAtLeastThreeHundredQuestions() throws {
        let library = try QuestionLibrary.bundled()
        let packs = try QuestionSettings.defaultPacks.map { try XCTUnwrap(library.pack(id: $0), $0) }
        let count = packs.reduce(0) { $0 + $1.questions.count }
        XCTAssertGreaterThanOrEqual(count, 300)
        XCTAssertEqual(count, 302)
        XCTAssertEqual(Set(library.packs.map(\.id)).subtracting(QuestionSettings.defaultPacks), ["forever", "spark"])
    }

    // MARK: Changing packs

    func testAPackCanBeSwitchedOnAndOff() throws {
        let withSpark = try QuestionSettings().settingPack("spark", enabled: true).get()
        XCTAssertTrue(withSpark.enabledPacks.contains("spark"))
        let withoutDeep = try withSpark.settingPack("deep", enabled: false).get()
        XCTAssertEqual(withoutDeep.enabledPacks, ["warmup", "memory", "dreams", "daily", "thanks", "play", "spark"])
    }

    func testSwitchingAPackToTheStateItHasChangesNothing() throws {
        let settings = QuestionSettings()
        XCTAssertEqual(try settings.settingPack("warmup", enabled: true).get(), settings)
        XCTAssertEqual(try settings.settingPack("spark", enabled: false).get(), settings)
        XCTAssertEqual(try settings.settingPack(" ", enabled: true).get(), settings)
    }

    func testTheLastEnabledPackCannotBeSwitchedOff() throws {
        var settings = QuestionSettings()
        for pack in QuestionSettings.defaultPacks.dropLast() {
            settings = try settings.settingPack(pack, enabled: false).get()
        }
        XCTAssertEqual(settings.packs, ["play"])
        XCTAssertEqual(settings.settingPack("play", enabled: false), .failure(.lastEnabledPack))
        // Once another pack is on, it can go.
        let swapped = try settings.settingPack("forever", enabled: true).get().settingPack("play", enabled: false).get()
        XCTAssertEqual(swapped.packs, ["forever"])
    }

    // MARK: Changing the reminder

    func testTheReminderCanBeAnyMinuteOfTheDay() throws {
        XCTAssertEqual(try QuestionSettings().settingReminder(minute: 0).get().reminderMinute, 0)
        XCTAssertEqual(try QuestionSettings().settingReminder(minute: 1439).get().reminderMinute, 1439)
    }

    func testAReminderOutsideTheDayIsRefused() {
        for minute in [-1, 1440, Int.max, Int.min] {
            XCTAssertEqual(QuestionSettings().settingReminder(minute: minute), .failure(.reminderMinuteOutOfRange(minute)))
        }
    }

    // MARK: Settings from the server

    func testStoredSettingsReadBackEqual() throws {
        let settings = try QuestionSettings().settingPack("spark", enabled: true).get().settingReminder(minute: 1260).get()
        XCTAssertEqual(try JSONDecoder().decode(QuestionSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testAPackThisBuildDoesNotKnowIsKept() throws {
        let settings: QuestionSettings = try decoded(from: #"{"v": 1, "packs": ["travel", "warmup"], "reminderMinute": 600}"#)
        XCTAssertEqual(settings.packs, ["travel", "warmup"])
        XCTAssertEqual(try settings.settingPack("deep", enabled: true).get().packs, ["travel", "warmup", "deep"])
    }

    func testAnEmptyOrMissingPackListBecomesTheDefaultPacks() throws {
        let unusable = [
            #"{"v": 1, "packs": [], "reminderMinute": 600}"#, #"{"v": 1, "reminderMinute": 600}"#,
            #"{"v": 1, "packs": ["", "  "]}"#, #"{"v": 1, "packs": null}"#,
        ]
        for json in unusable {
            let settings: QuestionSettings = try decoded(from: json)
            XCTAssertEqual(settings.packs, QuestionSettings.defaultPacks, json)
        }
    }

    func testRepeatedPackIDsAreStoredOnce() throws {
        let settings: QuestionSettings = try decoded(from: #"{"v": 1, "packs": ["play", "deep", "play", "play"]}"#)
        XCTAssertEqual(settings.packs, ["play", "deep"])
        XCTAssertEqual(settings.settingPack("deep", enabled: false).map(\.packs), .success(["play"]))
    }

    func testAMissingOrImpossibleReminderTimeBecomesEight() throws {
        let unusable = [
            #"{"v": 1, "packs": ["play"]}"#, #"{"v": 1, "packs": ["play"], "reminderMinute": 1440}"#,
            #"{"v": 1, "packs": ["play"], "reminderMinute": -5}"#, #"{"v": 1, "packs": ["play"], "reminderMinute": null}"#,
        ]
        for json in unusable {
            let settings: QuestionSettings = try decoded(from: json)
            XCTAssertEqual(settings.reminderMinute, 480, json)
        }
    }

    func testSettingsOfAnotherVersionOrShapeAreRefused() {
        let refused = [
            #"{"v": 2, "packs": ["play"]}"#, #"{"packs": ["play"]}"#, #"{"v": 1, "packs": "play"}"#,
            #"{"v": 1, "packs": [1, 2]}"#, #"{"v": 1, "reminderMinute": "eight"}"#, "[]", "null",
        ]
        for json in refused {
            assertRefused(QuestionSettings.self, json)
        }
    }
}
