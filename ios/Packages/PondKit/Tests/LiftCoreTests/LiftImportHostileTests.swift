import XCTest
@testable import LiftCore

/// An import is all or nothing, and nothing in the text is trusted.
final class LiftImportHostileTests: XCTestCase {
    private func importBackup(_ text: String, variant: Variant = .full) throws -> ImportedLog {
        try LiftImport.backup(Data(text.utf8), against: Fixtures.program(variant), now: Fixtures.importTime, newID: IDs().next)
    }

    /// A backup holding one day, given as the JSON text of the day.
    private func importDay(_ day: String, key: String = "w0d0", variant: Variant = .full) throws -> ImportedLog {
        try importBackup(#"{"app":"sfs","v":1,"sessions":{"\#(key)":\#(day)}}"#, variant: variant)
    }

    private func importRows(_ documents: [(id: String, j: String, u: JSON)]) throws -> ImportedLog {
        let docs = documents.map { JSON.object(["id": .string($0.id), "j": .string($0.j), "u": $0.u]) }
        return try LiftImport.rows(JSONEncoder().encode(JSON.object(["docs": .array(docs)])), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
    }

    private func assertRefused(_ expected: LiftImportError, _ message: String = "", line: UInt = #line, _ run: () throws -> ImportedLog) {
        XCTAssertThrowsError(try run(), message, line: line) { XCTAssertEqual($0 as? LiftImportError, expected, message, line: line) }
    }

    private func assertUnreadable(_ place: String, line: UInt = #line, _ run: () throws -> ImportedLog) {
        assertRefused(.unreadable(place), line: line, run)
    }

    // MARK: Not a backup

    func testTextThatIsNotJSONIsUnreadable() {
        for text in ["", "sfs", "{", "[1,2", "\u{0}"] {
            assertRefused(.unreadable("not JSON"), text) { try self.importBackup(text) }
        }
    }

    func testVeryDeeplyNestedJSONIsRefusedWithoutBeingFollowed() {
        let deep = String(repeating: "[", count: 200_000)
        for text in [deep, #"{"app":"sfs","v":1,"sessions":{"w0d0":{"ex":\#(deep)}}}"#, #"{"app":"sfs","v":1,"sessions":\#(String(repeating: #"{"a":"#, count: 100_000))"#] {
            XCTAssertThrowsError(try importBackup(text)) { error in
                guard case .unreadable = error as? LiftImportError else { return XCTFail("\(error)") }
            }
        }
    }

    func testJSONThatIsNotAnObjectIsUnreadable() {
        for text in ["null", "[]", "3", "\"sfs\""] {
            XCTAssertThrowsError(try importBackup(text), text) { error in
                guard case .unreadable = error as? LiftImportError else { return XCTFail("\(text): \(error)") }
            }
        }
    }

    func testABackupOfAnotherAppIsRefused() {
        assertRefused(.notABackup) { try self.importBackup(#"{"app":"notes","v":1,"sessions":{}}"#) }
        assertRefused(.notABackup) { try self.importBackup(#"{"v":1,"sessions":{}}"#) }
        assertRefused(.notABackup) { try self.importBackup(#"{"app":7,"v":1,"sessions":{}}"#) }
        assertRefused(.notABackup, "a backup has sessions, even if empty") { try self.importBackup(#"{"app":"sfs","v":1}"#) }
    }

    func testABackupOfAnotherVersionIsRefused() {
        assertRefused(.unsupportedVersion(2)) { try self.importBackup(#"{"app":"sfs","v":2,"sessions":{}}"#) }
        assertRefused(.unsupportedVersion(0)) { try self.importBackup(#"{"app":"sfs","v":0,"sessions":{}}"#) }
        assertRefused(.unsupportedVersion(nil)) { try self.importBackup(#"{"app":"sfs","sessions":{}}"#) }
        assertRefused(.unsupportedVersion(nil), "a version written as text is not version 1") { try self.importBackup(#"{"app":"sfs","v":"1","sessions":{}}"#) }
    }

    // MARK: Size

    func testATenMegabyteStringIsRefusedBeforeItIsRead() {
        let huge = String(repeating: "a", count: 10_000_000)
        let text = #"{"app":"sfs","v":1,"sessions":{"w0d0":{"note":"\#(huge)"}}}"#
        assertRefused(.tooLarge(size: text.utf8.count, limit: LiftImport.mostBytes)) { try self.importBackup(text) }
        // Not JSON at all, and still refused for its size alone.
        assertRefused(.tooLarge(size: 10_000_000, limit: LiftImport.mostBytes)) { try self.importBackup(huge) }
        assertRefused(.tooLarge(size: 10_000_000, limit: LiftImport.mostBytes)) {
            try LiftImport.rows(Data(huge.utf8), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
        }
    }

    func testTextOfExactlyTheLimitIsReadAndOneByteMoreIsNot() throws {
        let frame = #"{"app":"sfs","v":1,"sessions":{"w0d0":{"note":""}}}"#
        let filler = String(repeating: "a", count: LiftImport.mostBytes - frame.utf8.count)
        let atLimit = frame.replacingOccurrences(of: #""note":"""#, with: #""note":"\#(filler)""#)
        XCTAssertEqual(atLimit.utf8.count, LiftImport.mostBytes)
        XCTAssertEqual(try importBackup(atLimit).days[DayKey(week: 0, day: 0)]?.value.note.count, filler.count)
        let over = atLimit.replacingOccurrences(of: #""note":"a"#, with: #""note":"aa"#)
        assertRefused(.tooLarge(size: LiftImport.mostBytes + 1, limit: LiftImport.mostBytes)) { try self.importBackup(over) }
    }

    func testARowOfExactlyTheWebAppsLimitIsReadAndOneUnitMoreIsNot() throws {
        // The web API counts a document in UTF-16 units, so "é" is one, though it is two bytes.
        let frame = #"{"note":""}"#
        let note = String(repeating: "é", count: LiftImport.mostDocumentLength - frame.utf16.count)
        let atLimit = #"{"note":"\#(note)"}"#
        XCTAssertEqual(atLimit.utf16.count, LiftImport.mostDocumentLength)
        XCTAssertGreaterThan(atLimit.utf8.count, LiftImport.mostDocumentLength)
        XCTAssertEqual(try importRows([("w0d0", atLimit, .number(1))]).days[DayKey(week: 0, day: 0)]?.value.note, note)
        let over = #"{"note":"\#(note)é"}"#
        assertRefused(.tooLarge(size: LiftImport.mostDocumentLength + 1, limit: LiftImport.mostDocumentLength), "both numbers are in UTF-16 units") {
            try self.importRows([("w0d0", over, .number(1))])
        }
    }

    // MARK: Positions

    func testDaysOutsideTheProgramAreRefusedAndTheFirstFewNamed() {
        let keys = ["w16d0", "w0d3", "w-1d0", "notaday", "settings2", "w1", "W0D0", "w00d0", "w0d0 "]
        let sessions = keys.map { #""\#($0)":{}"# }.joined(separator: ",")
        assertRefused(.positionsNotInProgram(first: ["W0D0", "notaday", "settings2", "w-1d0", "w00d0"], count: 9)) {
            try self.importBackup(#"{"app":"sfs","v":1,"sessions":{\#(sessions)}}"#)
        }
    }

    func testAnExerciseOutsideTheDayIsRefused() {
        assertRefused(.positionsNotInProgram(first: ["w0d0 p8", "w0d0 p99", "w0d0 q1"], count: 3)) {
            try self.importDay(#"{"ex":{"p8":{},"p99":{"sets":[]},"q1":{},"p7":{}}}"#)
        }
    }

    func testAPlanIndexOutsideTheExerciseIsRefused() {
        // Exercise p1 of the first day has four planned sets.
        assertRefused(.positionsNotInProgram(first: ["w0d0 p1 plan index 4", "w0d0 p1 plan index -1"], count: 2)) {
            try self.importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":3},{"id":"b","pi":4},{"id":"c","pi":-1}]}}}"#)
        }
    }

    func testAPlanIndexOnAnExerciseWithNoPlannedSetsIsRefused() {
        assertRefused(.positionsNotInProgram(first: ["w0d0 p7 plan index 0", "w0d0 p0 plan index 0"].sorted(), count: 2)) {
            try self.importDay(#"{"ex":{"p7":{"sets":[{"id":"a","pi":0}]},"p0":{"sets":[{"id":"b","pi":0}]}}}"#)
        }
    }

    func testALogForAnAddedExerciseThatIsNotOnTheDayIsRefused() {
        assertRefused(.positionsNotInProgram(first: ["w0d0 agone"], count: 1)) {
            try self.importDay(#"{"add":[{"id":"here","e":{"k":"sr","n":"Face Pulls","sets":[{"r":"12"}]}}],"ex":{"ahere":{"sets":[{"id":"x","pi":0}]},"agone":{}}}"#)
        }
    }

    func testALogOfTheOtherVariantIsRefusedWhenItsPositionsDoNotExist() throws {
        let full = try Fixtures.program(.full), scaled = try Fixtures.program(.scaled)
        // The first exercise that has more planned sets in the full program than in the scaled one.
        var found: (key: DayKey, index: Int, planIndex: Int)?
        for key in full.dayKeys where found == nil {
            let pairs = zip(full.day(key)?.exercises ?? [], scaled.day(key)?.exercises ?? [])
            if let index = pairs.enumerated().first(where: { $0.element.0.sets.count > $0.element.1.sets.count })?.offset {
                found = (key, index, (full.day(key)?.exercises[index].sets.count ?? 0) - 1)
            }
        }
        let place = try XCTUnwrap(found)
        let day = #"{"ex":{"p\#(place.index)":{"sets":[{"id":"a","pi":\#(place.planIndex),"w":"100","r":"5","done":true}]}}}"#
        XCTAssertNoThrow(try importDay(day, key: place.key.text, variant: .full))
        assertRefused(.positionsNotInProgram(first: ["\(place.key.text) p\(place.index) plan index \(place.planIndex)"], count: 1)) {
            try self.importDay(day, key: place.key.text, variant: .scaled)
        }
    }

    func testNothingIsImportedWhenOnlyOneDayOfManyIsWrong() {
        assertRefused(.positionsNotInProgram(first: ["w3d1 p40"], count: 1)) {
            try self.importBackup(#"{"app":"sfs","v":1,"sessions":{"w0d0":{},"w1d0":{},"w3d1":{"ex":{"p40":{}}}}}"#)
        }
    }

    // MARK: Plan indexes

    func testTwoSetsOnOnePlanIndexKeepTheFirstAsThePlannedSet() throws {
        let day = #"{"ex":{"p1":{"sets":[{"id":"x","pi":0,"w":"95"},{"id":"y","pi":0,"w":"100"},{"id":"z","pi":1},{"id":"x2","pi":0}]}},"log":[{"t":"set","a":1,"b":2,"ex":"p1","sid":"y","lab":"second"},{"t":"break","a":2,"b":3,"ex":"p1","sid":"x","lab":"first"},{"t":"set","a":4,"b":5,"ex":"p1","sid":"gone","lab":"removed set"}]}"#
        let imported = try XCTUnwrap(importDay(day).days[DayKey(week: 0, day: 0)]?.value)
        XCTAssertEqual(imported.exercises["p1"]?.sets.map(\.id), ["p1.s0", "n1", "p1.s1", "n2"])
        XCTAssertEqual(imported.exercises["p1"]?.sets.map(\.weight), ["95", "100", "", ""])
        XCTAssertEqual(imported.timerLog.map(\.setID), ["n1", "p1.s0", "gone"], "an entry whose set is gone keeps the id it had")
    }

    func testTwoSetsThatSharedAnIdBothComeOver() throws {
        let day = #"{"ex":{"p1":{"sets":[{"id":"same","pi":0},{"id":"same","pi":1},{"id":"same"}]}},"log":[{"t":"set","a":1,"b":2,"ex":"p1","sid":"same"}]}"#
        let imported = try XCTUnwrap(importDay(day).days[DayKey(week: 0, day: 0)]?.value)
        XCTAssertEqual(imported.exercises["p1"]?.sets.map(\.id), ["p1.s0", "p1.s1", "n1"])
        XCTAssertEqual(imported.timerLog.first?.setID, "p1.s0", "the timer entry goes to the first set that had the id")
    }

    // MARK: Types

    func testTextWhereANumberIsExpectedIsRefusedAndThePlaceNamed() {
        assertUnreadable("sessions.w0d0.ex.p1.sets.[0].pi has the wrong type") { try self.importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":"0"}]}}}"#) }
        assertUnreadable("sessions.w0d0.ex.p8.c has the wrong type") { try self.importDay(#"{"ex":{"p8":{"c":"three"}}}"#) }
        assertUnreadable("sessions.w0d0.log.[0].a has the wrong type") { try self.importDay(#"{"log":[{"t":"set","a":"noon","b":2}]}"#) }
        assertUnreadable("sessions.w0d0.u has the wrong type") { try self.importDay(#"{"u":"yesterday"}"#) }
        assertUnreadable("settings.rest has the wrong type") { try self.importBackup(#"{"app":"sfs","v":1,"settings":{"rest":"long"},"sessions":{}}"#) }
    }

    func testAPlanIndexThatIsNotAWholeNumberIsRefused() {
        // How the decoder words this differs between platforms, so only the refusal is checked.
        for index in ["0.5", "1e40", "true", "[0]", "{}"] {
            XCTAssertThrowsError(try importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":\#(index)}]}}}"#), index) { error in
                guard case .unreadable = error as? LiftImportError else { return XCTFail("\(index): \(error)") }
            }
        }
    }

    func testANumberThatIsNotWholeIsRefusedAndThePlaceNamed() {
        // Valid JSON, so "not JSON" would send the reader looking in the wrong place. The wording
        // after the place differs between platforms, so only the place is checked.
        func assertNamed(_ place: String, line: UInt = #line, _ run: () throws -> ImportedLog) {
            XCTAssertThrowsError(try run(), line: line) { error in
                guard case .unreadable(let message) = error as? LiftImportError else { return XCTFail("\(error)", line: line) }
                XCTAssertTrue(message.hasPrefix(place + " "), message, line: line)
            }
        }
        assertNamed("sessions.w0d0.ex.p1.sets.[0].pi") { try self.importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":2.5}]}}}"#) }
        assertNamed("sessions.w0d0.ex.p1.sets.[1].pi") { try self.importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":3.0},{"id":"b","pi":1e40}]}}}"#) }
        assertNamed("sessions.w0d0.log.[0].b") { try self.importDay(#"{"log":[{"t":"set","a":1,"b":9223372036854775808}]}"#) }
        assertNamed("sessions.w0d0.u") { try self.importDay(#"{"u":1.5}"#) }
        assertNamed("settings.rest") { try self.importBackup(#"{"app":"sfs","v":1,"settings":{"rest":90.5},"sessions":{}}"#) }
        assertNamed("w0d0.ex.p8.c") { try self.importRows([("w0d0", #"{"ex":{"p8":{"c":0.1}}}"#, .number(1))]) }
        assertNamed("docs.[0].u") { try self.importRows([("w0d0", "{}", .number(1.5))]) }
    }

    func testANumberWhereTextIsExpectedIsRefused() {
        assertUnreadable("sessions.w0d0.ex.p1.sets.[0].w has the wrong type") { try self.importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":0,"w":135}]}}}"#) }
        assertUnreadable("sessions.w0d0.ex.p1.sets.[0].r has the wrong type") { try self.importDay(#"{"ex":{"p1":{"sets":[{"id":"a","pi":0,"r":5}]}}}"#) }
        assertUnreadable("sessions.w0d0.ex.p1.sets.[0].id is missing") { try self.importDay(#"{"ex":{"p1":{"sets":[{"pi":0}]}}}"#) }
        assertUnreadable("sessions.w0d0.date has the wrong type") { try self.importDay(#"{"date":20260105}"#) }
        assertUnreadable("sessions.w0d0.ex has the wrong type") { try self.importDay(#"{"ex":[]}"#) }
        assertUnreadable("sessions has the wrong type") { try self.importBackup(#"{"app":"sfs","v":1,"sessions":[]}"#) }
    }

    func testWeightsAndRepsStayExactlyAsTyped() throws {
        let day = #"{"ex":{"p1":{"sets":[{"id":"a","pi":0,"w":" 135 lb","r":"5 + 2"},{"id":"b","pi":1,"w":"1e3","r":"０５"},{"id":"c","pi":2,"w":"NaN","r":"-3"}]}}}"#
        let sets = try XCTUnwrap(importDay(day).days[DayKey(week: 0, day: 0)]?.value.exercises["p1"]?.sets)
        XCTAssertEqual(sets.map(\.weight), [" 135 lb", "1e3", "NaN"])
        XCTAssertEqual(sets.map(\.reps), ["5 + 2", "０５", "-3"])
    }

    // MARK: Values

    func testValuesThatCannotBeRightAreRefused() {
        assertRefused(.invalid("w0d0: the date is not a date")) { try self.importDay(#"{"date":"2026-02-30"}"#) }
        assertRefused(.invalid("w0d0: the date is not a date")) { try self.importDay(#"{"date":"yesterday"}"#) }
        assertRefused(.invalid("w0d2 p9: a run count below zero")) { try self.importDay(#"{"ex":{"p9":{"c":-1}}}"#, key: "w0d2") }
        assertRefused(.invalid("w0d0: a change time before 1970")) { try self.importDay(#"{"u":-1}"#) }
        assertRefused(.invalid("w0d0: two added exercises share an id, or one has none")) {
            try self.importDay(#"{"add":[{"id":"x","e":{"k":"sr","n":"A","sets":[]}},{"id":"x","e":{"k":"sr","n":"B","sets":[]}}]}"#)
        }
        assertRefused(.invalid("w0d0: two added exercises share an id, or one has none")) {
            try self.importDay(#"{"add":[{"id":"","e":{"k":"sr","n":"A","sets":[]}}]}"#)
        }
    }

    func testAnAddedExerciseOfAKindThePageNeverAddsIsRefused() {
        assertUnreadable("sessions.w0d0.add.[0].e is not readable") { try self.importDay(#"{"add":[{"id":"x","e":{"k":"pct","n":"A","sets":[]}}]}"#) }
    }

    func testSettingsThePageCouldNotHaveWrittenAreRefused() {
        func settings(_ fields: String) -> String { #"{"app":"sfs","v":1,"settings":{\#(fields)},"sessions":{}}"# }
        assertRefused(.invalid(#"settings: unit is not one of ["lb", "kg"]"#)) { try self.importBackup(settings(#""unit":"stone""#)) }
        assertRefused(.invalid(#"settings: round is not one of ["1", "2.5", "5", "10"]"#)) { try self.importBackup(settings(#""round":"0""#)) }
        assertRefused(.invalid("settings: rest is not between 0 and 3600 seconds")) { try self.importBackup(settings(#""rest":-60"#)) }
        assertRefused(.invalid("settings: rest is not between 0 and 3600 seconds")) { try self.importBackup(settings(#""rest":86400"#)) }
        assertRefused(.invalid("settings: a max or the bodyweight is longer than 32 characters")) {
            try self.importBackup(settings(#""maxes":{"squat":"\#(String(repeating: "9", count: 33))"}"#))
        }
        assertRefused(.invalid("settings: a change time before 1970")) { try self.importBackup(settings(#""u":-5"#)) }
    }

    func testMaxesOfLiftsTheProgramDoesNotKnowAreLeftBehind() throws {
        let log = try importBackup(#"{"app":"sfs","v":1,"settings":{"maxes":{"squat":"300","snatch":"155","":"1"}},"sessions":{}}"#)
        XCTAssertEqual(log.settings?.value.maxes, ["squat": "300"])
    }

    // MARK: Rows

    func testRowsThatAreNotRowsAreUnreadable() {
        for text in ["{}", #"{"docs":{}}"#, #"{"docs":[{"id":"w0d0","u":1}]}"#, #"{"docs":[{"id":"w0d0","j":{},"u":1}]}"#, #"{"docs":[{"id":7,"j":"{}","u":1}]}"#] {
            XCTAssertThrowsError(try LiftImport.rows(Data(text.utf8), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next), text) { error in
                guard case .unreadable = error as? LiftImportError else { return XCTFail("\(text): \(error)") }
            }
        }
    }

    func testARowWhoseDocumentIsNotJSONNamesTheRow() {
        assertUnreadable("w0d0: not JSON") { try self.importRows([("w0d0", "{", .number(1))]) }
        assertUnreadable("settings: not JSON") { try self.importRows([("settings", "", .number(1))]) }
        assertUnreadable("w0d0.ex.p1.sets.[0].pi has the wrong type") { try self.importRows([("w0d0", #"{"ex":{"p1":{"sets":[{"id":"a","pi":"0"}]}}}"#, .number(1))]) }
    }

    func testARowWithAChangeTimeThatIsNotAWholeNumberOfMillisecondsIsRefused() {
        XCTAssertThrowsError(try importRows([("w0d0", "{}", .string("1797559851909"))])) { error in
            XCTAssertEqual(error as? LiftImportError, .unreadable("docs.[0].u has the wrong type"))
        }
        assertRefused(.invalid("w0d0: a change time before 1970")) { try self.importRows([("w0d0", "{}", .number(-1))]) }
    }

    func testTheSameRowTwiceIsRefused() {
        assertRefused(.invalid("w0d0 appears twice")) { try self.importRows([("w0d0", "{}", .number(1)), ("w0d0", "{}", .number(2))]) }
        assertRefused(.invalid("settings appears twice")) { try self.importRows([("settings", "{}", .number(1)), ("settings", "{}", .number(2))]) }
    }

    func testARowForADayOutsideTheProgramIsRefused() {
        assertRefused(.positionsNotInProgram(first: ["w16d0"], count: 1)) { try self.importRows([("w0d0", "{}", .number(1)), ("w16d0", "{}", .number(1))]) }
    }

    func testTheRowsChangeTimeWinsOverTheOneInsideTheDocument() throws {
        let log = try importRows([("w0d0", #"{"u":5}"#, .number(9)), ("settings", #"{"u":5}"#, .number(11))])
        XCTAssertEqual(log.days[DayKey(week: 0, day: 0)]?.changedAt, 9)
        XCTAssertEqual(log.settings?.changedAt, 11)
    }
}
