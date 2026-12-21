import XCTest
@testable import LiftCore

/// A whole log in which every stored number is the largest or the smallest there is, and some
/// typed reps are longer than any number can hold.
///
/// StoredNumbersTests checks each calculation on its own. This asks every question and makes
/// every change a screen can, so a calculation added later is covered too. Nothing is asserted
/// about the answers: the test passes when the app is still running at the end.
final class ExtremeRecordTests: XCTestCase {
    private let today = "2026-12-21"
    private let now = Date(timeIntervalSince1970: 1_797_872_400)
    private let day = DayKey(week: 0, day: 2)

    /// A stored day with `number` in every place a number is stored.
    private func storedDay(_ number: Int) throws -> LiftDay {
        let endless = String(repeating: "9", count: 400)
        let text = """
        {"v":\(number),"date":"2026-12-20","ex":{
          "p0":{"done":true,"c":\(number)},
          "p1":{"sets":[{"id":"p1.s0","pi":\(number),"w":"225","r":"5","done":true},{"id":"p1.s1","pi":1},{"id":"x","pi":0,"w":"1e308","r":"99999999999999999999","done":true},
            {"id":"z1","w":"\(endless)","r":"\(endless)","done":true},{"id":"z2","w":"-\(endless)","r":"-\(endless)","done":true}]},
          "p9":{"c":\(number)},
          "aone":{"sets":[{"id":"y","pi":\(number),"done":true}]}},
         "add":[{"id":"one","e":{"k":"sr","n":"Face Pulls","sets":[{"r":"12"}]}}],
         "log":[{"t":"set","a":\(number),"b":0,"ex":"p1","sid":"p1.s0"},{"t":"break","a":0,"b":\(number),"ex":"p1","sid":"p1.s0"},{"t":"set","a":\(number),"b":\(number),"ex":"p1","sid":"x"}]}
        """
        return try JSONDecoder().decode(LiftDay.self, from: Data(text.utf8))
    }

    private func storedSettings(_ number: Int) throws -> LiftSettings {
        let text = #"{"v":\#(number),"rest":\#(number),"maxes":{"deadlift":"1e308","squat":"-1e308"},"bw":"1e308","round":"1e-320","names":{"deadlift":[{"n":"Pull","from":\#(number)}]}}"#
        return try JSONDecoder().decode(LiftSettings.self, from: Data(text.utf8))
    }

    private func timer(startedAt start: Int, resting: Bool) -> LiftTimer {
        let timed = TimedSet(start: start, set: SetRef(day: day, exercise: "p1", set: "p1.s1"), label: "")
        return resting ? .rest(timed) : .set(timed)
    }

    func testEveryQuestionCanBeAskedOfALogFullOfExtremeNumbers() throws {
        let numbers = [Int.min, Int.min + 1, -1, Int.max - 1, Int.max]
        for number in numbers {
            let book = LiftBook(program: try Fixtures.program(.full), settings: try storedSettings(number), days: [day: try storedDay(number), DayKey(week: 1, day: 2): try storedDay(number)])
            XCTAssertFalse(book.csv().isEmpty)
            _ = book.progress(on: day)
            _ = book.isLogged(day)
            for week in numbers + [0, 1] {
                _ = book.progress(ofWeek: week)
                _ = LiftCalendar.dates(ofWeek: week, start: "2026-12-21")
                _ = RenameRule.name(in: book.settings.names["deadlift"] ?? [], atWeek: week)
            }
            let later = [DayKey(week: 1, day: 2), DayKey(week: 2, day: 0), DayKey(week: number, day: number)]
            for key in [day] + later {
                _ = book.lastTime(before: key, named: "Deadlift")
                let items = book.exercises(on: key)
                for (position, item) in items.enumerated() {
                    let sets = book.sets(of: item, on: key)
                    let lastTime = book.lastTime(before: key, named: book.displayName(of: item, on: key))
                    _ = lastTime?.summary(unit: book.settings.unit)
                    _ = lastTime?.notes
                    _ = book.repsDone(in: sets)
                    for index in numbers + Array(sets.indices) {
                        _ = book.weightSuggestion(for: item.exercise, sets: sets, index: index, lastTime: lastTime)
                        _ = book.repsPlaceholder(for: item.exercise, sets: sets, index: index, lastTime: lastTime)
                        _ = lastTime?.previousSet(at: index)
                        _ = DayExercise.supersetPartners(of: index, in: items)
                    }
                    for set in sets { _ = book.target(for: item, set: set) }
                    _ = DayExercise.supersetPartners(of: position, in: items)
                }
            }
        }
    }

    func testEveryChangeCanBeMadeToALogFullOfExtremeNumbers() throws {
        let numbers = [Int.min, Int.min + 1, -1, Int.max - 1, Int.max]
        let ids = IDs()
        for number in numbers {
            for resting in [true, false] {
                let book = LiftBook(program: try Fixtures.program(.full), settings: try storedSettings(number), days: [day: try storedDay(number)])
                let start = LiftSession(book: book, timer: timer(startedAt: number, resting: resting))
                let sets = ["p1.s0", "p1.s1", "x"].map { SetRef(day: day, exercise: "p1", set: $0) }
                var changes: [(inout LiftSession) throws -> Void] = [
                    { _ = $0.nextSet(on: self.day) },
                    { _ = $0.endRest(now: self.now) },
                    { _ = $0.dropStaleTimer(now: self.now) },
                    { $0.cancelTimer() },
                    { _ = $0.setRestGoal(seconds: number) },
                    { _ = $0.timer.restGoal(restSeconds: $0.book.settings.restSeconds) },
                    { _ = $0.timer.restGoal(restSeconds: number) },
                    { _ = try $0.startNextSet(on: self.day, now: self.now, today: self.today, newID: ids.next) },
                    { _ = try $0.finishTimedSet(now: self.now, today: self.today, newID: ids.next) },
                    { _ = try $0.removeTimerEntry(at: number, on: self.day) },
                    { _ = try $0.removeTimerEntry(at: 0, on: self.day) },
                    { _ = try $0.addExercise(named: "Curls", sets: number, reps: "10", on: self.day, newID: ids.next) },
                    { _ = try $0.addSwap(at: number, on: self.day, newID: ids.next) },
                    { _ = try $0.removeExercise("aone", on: self.day) },
                    { _ = try $0.toggleDone("p0", on: self.day, today: self.today) },
                    { _ = try $0.countRun("p9", by: number, on: self.day, today: self.today) },
                    { _ = try $0.countRun("p9", by: 1, on: self.day, today: self.today) },
                    { _ = try $0.addSet(to: "p1", on: self.day, newID: ids.next) },
                    { _ = try $0.rename("p1", on: self.day, fromThisWeekOnTo: "Pull") },
                    { _ = try $0.useOriginalName(of: "p1", on: self.day) },
                    { _ = try $0.rename("p1", on: DayKey(week: number, day: number), fromThisWeekOnTo: "Pull") },
                ]
                for set in sets {
                    changes.append { _ = try $0.tick(set, now: self.now, today: self.today, newID: ids.next) }
                    changes.append { _ = try $0.untick(set, newID: ids.next) }
                    changes.append { _ = try $0.startSet(set, now: self.now, today: self.today, newID: ids.next) }
                    changes.append { _ = try $0.removeSet(set, newID: ids.next) }
                    changes.append { _ = try $0.edit(.weight, of: set, to: "\(number)", newID: ids.next) }
                }
                for instant in [Date(timeIntervalSince1970: -1e300), Date(timeIntervalSince1970: 1e300)] {
                    changes.append { _ = try $0.tick(sets[1], now: instant, today: self.today, newID: ids.next) }
                    changes.append { _ = $0.endRest(now: instant) }
                    changes.append { _ = $0.dropStaleTimer(now: instant) }
                }
                // Each change on its own, then all of them one after another. A refusal is an answer; a crash is not.
                var running = start
                for change in changes {
                    var alone = start
                    do { try change(&alone) } catch is LiftRefusal {}
                    do { try change(&running) } catch is LiftRefusal {}
                    XCTAssertFalse(running.book.csv().isEmpty)
                }
            }
        }
    }
}
