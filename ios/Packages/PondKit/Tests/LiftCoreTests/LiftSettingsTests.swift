import XCTest
@testable import LiftCore

/// Settings: the defaults are the source program's, and the stored shape is lean §7.3's with the PLAN's changes.
final class LiftSettingsTests: XCTestCase {
    func testDefaultSettingsMatchTheSourceProgramsSettingsBlock() throws {
        let rules = try Fixtures.rules.get()
        let settings = LiftSettings()
        XCTAssertEqual(settings.round, rules["defaults"]["round"].string)
        XCTAssertEqual(settings.unit, rules["defaults"]["unit"].string)
        XCTAssertEqual(settings.restSeconds, rules["defaults"]["restSeconds"].int)
        XCTAssertEqual(rules["defaults"].object.count, 3, "the source has a default the app does not know")
        XCTAssertEqual(LiftSettings.roundOptions, rules["roundOptions"].strings)
        XCTAssertEqual(LiftSettings.unitOptions, rules["unitOptions"].strings)
        XCTAssertEqual(LiftSettings.restOptions, rules["restGoalSeconds"].array.compactMap(\.int))
    }

    func testTheDefaultsAreAmongTheOptionsOffered() {
        XCTAssertTrue(LiftSettings.roundOptions.contains(LiftSettings.defaultRound))
        XCTAssertTrue(LiftSettings.unitOptions.contains(LiftSettings.defaultUnit))
        XCTAssertTrue(LiftSettings.restOptions.contains(LiftSettings.defaultRestSeconds))
    }

    func testNewSettingsHoldNothingPersonal() {
        let settings = LiftSettings()
        XCTAssertEqual(settings.variant, .full)
        XCTAssertEqual(settings.maxes, [:])
        XCTAssertEqual(settings.bodyweight, "")
        XCTAssertEqual(settings.names, [:])
        XCTAssertNil(settings.start)
        XCTAssertEqual(MaxLift.allCases.map(settings.max), ["", "", "", "", ""])
    }

    func testARestGoalIsInsideWhatARestCanBeHoweverItIsGiven() {
        let cases: [(Int, Int)] = [(99_999, 3600), (3601, 3600), (3600, 3600), (240, 240), (0, 0), (-1, 0), (.max, 3600), (.min, 0)]
        for (given, kept) in cases {
            XCTAssertEqual(LiftSettings(restSeconds: given).restSeconds, kept, "made with \(given)")
            var settings = LiftSettings()
            settings.restSeconds = given
            XCTAssertEqual(settings.restSeconds, kept, "set to \(given)")
        }
        XCTAssertEqual(LiftSettings(restSeconds: 99_999), LiftSettings(restSeconds: LiftLimits.longestRest))
    }

    func testLimitsMatchTheSourceProgram() throws {
        let limits = try Fixtures.rules.get()["limits"]
        XCTAssertEqual(LiftLimits.longestLoggedTimer, (limits["timerLogCapMinutes"].int ?? 0) * 60_000)
        XCTAssertEqual(LiftLimits.staleTimer, (limits["staleTimerHours"].int ?? 0) * 3_600_000)
        XCTAssertEqual(LiftLimits.addedExerciseDefaultSets, limits["addExerciseDefaultSets"].int)
        XCTAssertEqual(LiftLimits.addedExerciseMostSets, limits["addExerciseMaxSets"].int)
        XCTAssertEqual(LiftLimits.renameLength, limits["renameMaxLength"].int)
        XCTAssertEqual(limits.object.count, 5, "the source has a limit the app does not know")
    }

    func testSettingsAreStoredInTheLeanShapeWithVariantRenameListsAndStartDate() throws {
        let settings = LiftSettings(
            variant: .scaled, maxes: ["squat": "300"], bodyweight: "168", round: "2.5", unit: "kg", restSeconds: 90,
            names: ["squat": [RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "", fromWeek: 5)]], start: "2026-12-21"
        )
        let stored = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(stored, .object([
            "v": .number(1), "variant": .string("scaled"), "maxes": .object(["squat": .string("300")]), "bw": .string("168"),
            "round": .string("2.5"), "unit": .string("kg"), "rest": .number(90), "start": .string("2026-12-21"),
            "names": .object(["squat": .array([
                .object(["n": .string("Goblet Squats"), "from": .number(2)]), .object(["n": .string(""), "from": .number(5)]),
            ])]),
        ]))
        XCTAssertEqual(try stored.decoded(as: LiftSettings.self), settings)
    }

    func testStoredSettingsWithFieldsMissingTakeTheDefaults() throws {
        XCTAssertEqual(try JSON.object([:]).decoded(as: LiftSettings.self), LiftSettings())
        XCTAssertEqual(try JSON.object(["bw": .string("150")]).decoded(as: LiftSettings.self), LiftSettings(bodyweight: "150"))
    }

    func testStoredSettingsOfAnUnknownVariantAreNotRead() {
        XCTAssertThrowsError(try JSON.object(["variant": .string("huge")]).decoded(as: LiftSettings.self))
        XCTAssertThrowsError(try JSON.object(["rest": .string("90")]).decoded(as: LiftSettings.self))
    }
}
