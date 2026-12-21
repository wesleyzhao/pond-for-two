import XCTest
@testable import LiftCore

/// Importing the web app's own sample log, in both forms it can arrive in (PLAN P10).
final class LiftImportTests: XCTestCase {
    private func rows(_ ids: IDs = IDs()) throws -> ImportedLog {
        try LiftImport.rows(Fixtures.data("web-rows.json"), against: Fixtures.program(.full), now: Fixtures.importTime, newID: ids.next)
    }

    private func backup(_ ids: IDs = IDs()) throws -> ImportedLog {
        try LiftImport.backup(Fixtures.data("web-backup.json"), against: Fixtures.program(.full), now: Fixtures.importTime, newID: ids.next)
    }

    func testTheCallerSaysWhoseLogItIs() {
        XCTAssertEqual(LiftImport.variant(ofWebPerson: "w"), .full)
        XCTAssertEqual(LiftImport.variant(ofWebPerson: "e"), .scaled)
        XCTAssertNil(LiftImport.variant(ofWebPerson: ""))
        XCTAssertNil(LiftImport.variant(ofWebPerson: "W"))
    }

    func testTheBackupAndTheRowsGiveTheSameLog() throws {
        XCTAssertEqual(try rows(), try backup())
    }

    func testChangeTimesAreKept() throws {
        let log = try rows()
        XCTAssertEqual(log.settings?.changedAt, 1_797_557_747_472)
        XCTAssertEqual(log.days[DayKey(week: 0, day: 0)]?.changedAt, 1_797_559_851_909)
        XCTAssertEqual(log.days.count, 1)
    }

    func testSettingsComeOverWithTheVariantOfTheProgram() throws {
        let settings = try XCTUnwrap(rows().settings?.value)
        XCTAssertEqual(settings, LiftSettings(variant: .full, restSeconds: 60))
        let scaled = try LiftImport.rows(Data(#"{"docs":[{"id":"settings","j":"{\"rest\":90,\"unit\":\"kg\"}","u":5}]}"#.utf8), against: Fixtures.program(.scaled), now: Fixtures.importTime, newID: IDs().next)
        XCTAssertEqual(scaled.settings?.value, LiftSettings(variant: .scaled, unit: "kg", restSeconds: 90))
        XCTAssertEqual(scaled.days, [:])
    }

    func testTheFirstSetOfEachPlanIndexBecomesThePlannedSet() throws {
        let day = try XCTUnwrap(rows().days[DayKey(week: 0, day: 0)]?.value)
        XCTAssertEqual(day.exercises["p2"]?.sets.map(\.id), (0..<9).map { "p2.s\($0)" })
        XCTAssertEqual(day.exercises["p4"]?.sets.map(\.id), (0..<5).map { "p4.s\($0)" })
        for (key, log) in day.exercises {
            for set in log.sets where set.planIndex != nil {
                XCTAssertEqual(set.id, SetLog.plannedID(exercise: key, planIndex: set.planIndex ?? -1))
            }
        }
    }

    func testSetsWithNoPlanIndexGetNewIdsFromTheSourceGiven() throws {
        let day = try XCTUnwrap(rows().days[DayKey(week: 0, day: 0)]?.value)
        // The rep total at p7 has five rows and none follows a planned set.
        XCTAssertEqual(day.exercises["p7"]?.sets.map(\.id), ["n1", "n2", "n3", "n4", "n5"])
        XCTAssertEqual(day.exercises["p7"]?.sets.map(\.planIndex), [nil, nil, nil, nil, nil])
    }

    func testEverySetIdIsUniqueWithinTheDay() throws {
        let day = try XCTUnwrap(rows().days[DayKey(week: 0, day: 0)]?.value)
        let ids = day.exercises.values.flatMap { $0.sets.map(\.id) }
        XCTAssertEqual(ids.count, 38)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testWeightsRepsAndNotesComeOverAsTyped() throws {
        let original = try Fixtures.json("web-backup.json")["sessions"]["w0d0"].decoded(as: LiftDay.self)
        let imported = try XCTUnwrap(backup().days[DayKey(week: 0, day: 0)]?.value)
        XCTAssertEqual(imported.date, "2026-01-05")
        XCTAssertEqual(imported.exercises.keys.sorted(), original.exercises.keys.sorted())
        for (key, log) in original.exercises {
            let got = try XCTUnwrap(imported.exercises[key])
            XCTAssertEqual(got.sets.map { [$0.weight, $0.reps, $0.note] }, log.sets.map { [$0.weight, $0.reps, $0.note] }, key)
            XCTAssertEqual(got.sets.map(\.done), log.sets.map(\.done), key)
            XCTAssertEqual([got.note, "\(got.runCount)", "\(got.done)"], [log.note, "\(log.runCount)", "\(log.done)"], key)
        }
    }

    func testTimerEntriesFollowTheirSetToItsNewId() throws {
        let original = try Fixtures.json("web-backup.json")["sessions"]["w0d0"].decoded(as: LiftDay.self)
        let imported = try XCTUnwrap(backup().days[DayKey(week: 0, day: 0)]?.value)
        XCTAssertEqual(imported.timerLog.count, 58)
        for (before, after) in zip(original.timerLog, imported.timerLog) {
            XCTAssertEqual([after.start, after.end], [before.start, before.end])
            XCTAssertEqual([after.exercise, after.label, after.kind.rawValue], [before.exercise, before.label, before.kind.rawValue])
            let position = try XCTUnwrap(original.exercises[before.exercise]?.sets.firstIndex { $0.id == before.setID })
            XCTAssertEqual(after.setID, imported.exercises[after.exercise]?.sets[position].id)
        }
    }

    func testTheTimerAndTheDayOnScreenAreNotImported() throws {
        var withState = try Fixtures.json("web-backup.json")
        withState["timer"] = .object(["mode": .string("set"), "a": .number(1), "k": .string("w0d0"), "sid": .string("x")])
        withState["view"] = .object(["w": .number(3), "d": .number(1)])
        let log = try LiftImport.backup(JSONEncoder().encode(withState), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
        XCTAssertEqual(log, try backup())
    }

    func testABackupWithNoSettingsImportsTheDaysAlone() throws {
        var backup = try Fixtures.json("web-backup.json")
        backup["settings"] = .null
        let log = try LiftImport.backup(JSONEncoder().encode(backup), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
        XCTAssertNil(log.settings)
        XCTAssertEqual(log.days.count, 1)
    }

    func testAnEmptyLogImportsAsEmpty() throws {
        let program = try Fixtures.program(.full)
        XCTAssertEqual(try LiftImport.rows(Data(#"{"docs":[]}"#.utf8), against: program, now: Fixtures.importTime, newID: IDs().next), ImportedLog(settings: nil, days: [:]))
        XCTAssertEqual(try LiftImport.backup(Data(#"{"app":"sfs","v":1,"sessions":{}}"#.utf8), against: program, now: Fixtures.importTime, newID: IDs().next), ImportedLog(settings: nil, days: [:]))
    }

    func testRenamesInEveryShapeThePageStoredBecomeRules() throws {
        let settings = #"{"names":{"squat":"Goblet Squat","dbrow":{"n":" Cable   Row ","from":2},"curl":{"n":"Hammer Curls","from":"3"},"ab":{"n":"","from":0},"lunge":{"from":1},"press":{"n":"Push Press"},"dip":{"n":"Ring Dips","from":-4}}}"#
        let rows = try JSONEncoder().encode(JSON.object(["docs": .array([.object(["id": .string("settings"), "j": .string(settings), "u": .number(7)])])]))
        let names = try XCTUnwrap(LiftImport.rows(rows, against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next).settings?.value.names)
        XCTAssertEqual(names, [
            "squat": [RenameRule(name: "Goblet Squat", fromWeek: 0)],
            "dbrow": [RenameRule(name: "Cable Row", fromWeek: 2)],
            "curl": [RenameRule(name: "Hammer Curls", fromWeek: 3)],
            "press": [RenameRule(name: "Push Press", fromWeek: 0)],
            "dip": [RenameRule(name: "Ring Dips", fromWeek: 0)],
        ])
    }
}
