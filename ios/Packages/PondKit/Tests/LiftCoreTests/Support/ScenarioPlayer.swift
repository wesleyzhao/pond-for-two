import Foundation
import XCTest
@testable import LiftCore

/// Plays the steps of a fixture scenario on a `LiftSession`, the way tools/lift/parity.mjs
/// plays them on the web page: each step is one thing a person does on the day in view.
struct ScenarioPlayer {
    var session: LiftSession
    /// The day on screen.
    var view: DayKey
    private let ids = IDs()

    /// What one step led to.
    struct Outcome {
        var effect = LiftEffect.none
        var refusal: LiftRefusal?
    }

    init(_ fixture: JSON) throws {
        session = LiftSession(book: try Fixtures.book(fixture))
        view = DayKey(week: fixture["view"][0].int ?? 0, day: fixture["view"][1].int ?? 0)
    }

    mutating func play(_ step: JSON, now: Date, today: String) throws -> Outcome {
        do {
            return Outcome(effect: try act(step, now: now, today: today))
        } catch let refusal as LiftRefusal {
            return Outcome(refusal: refusal)
        }
    }

    private mutating func act(_ step: JSON, now: Date, today: String) throws -> LiftEffect {
        let (kind, argument) = try XCTUnwrap(step.object.first)
        let newID = ids.next
        switch kind {
        case "view":
            view = DayKey(week: try XCTUnwrap(argument[0].int), day: try XCTUnwrap(argument[1].int))
            return .none
        case "tick":
            let (ref, row) = try set(argument)
            return row.done ? try session.untick(ref, newID: newID) : try session.tick(ref, now: now, today: today, newID: newID)
        case "start":
            return try session.startSet(try set(argument).ref, now: now, today: today, newID: newID)
        case "edit":
            let fields: [String: SetField] = ["w": .weight, "r": .reps, "note": .note]
            return try session.edit(try XCTUnwrap(fields[argument[2].string ?? ""]), of: try set(argument).ref, to: try XCTUnwrap(argument[3].string), newID: newID)
        case "removeSet":
            return try session.removeSet(try set(argument).ref, newID: newID)
        case "addSet":
            return try session.addSet(to: try key(argument), on: view, newID: newID)
        case "bar":
            return try bar(try XCTUnwrap(argument.string), now: now, today: today)
        case "rest":
            return session.setRestGoal(seconds: try XCTUnwrap(argument.int))
        case "toggleDone":
            return try session.toggleDone(try key(argument), on: view, today: today)
        case "count":
            return try session.countRun(try key(argument[0]), by: try XCTUnwrap(argument[1].int), on: view, today: today)
        case "addExercise":
            // The page's "Sets" field is free text; the screen hands LiftCore a number or nothing.
            let sets = Int(argument["sets"].string ?? "")
            return try session.addExercise(named: try XCTUnwrap(argument["name"].string), sets: sets, reps: try XCTUnwrap(argument["reps"].string), on: view, newID: newID)
        case "addSwap":
            return try session.addSwap(at: try XCTUnwrap(argument.int), on: view, newID: newID)
        case "removeExercise":
            return try session.removeExercise(try key(argument), on: view)
        case "removeLog":
            return try session.removeTimerEntry(at: try XCTUnwrap(argument.int), on: view)
        case "date":
            return try session.setDate(try XCTUnwrap(argument.string), on: view)
        case "today":
            return try session.setDate(today, on: view)
        case "dayNote":
            return try session.setNote(try XCTUnwrap(argument.string), on: view)
        case "exNote":
            return try session.setNote(try XCTUnwrap(argument[1].string), onExercise: try key(argument[0]), on: view, newID: newID)
        case "renameDay":
            return try session.rename(try key(argument[0]), on: view, forThisDayTo: try XCTUnwrap(argument[1].string), newID: newID)
        case "renameWeekOn":
            return try session.rename(try key(argument[0]), on: view, fromThisWeekOnTo: try XCTUnwrap(argument[1].string))
        case "renameUndo":
            return try session.useOriginalName(of: try key(argument), on: view)
        case "stale":
            session.dropStaleTimer(now: now)
            return .none
        default:
            throw XCTSkip("the player does not know the step \"\(kind)\"")
        }
    }

    /// A button of the timer bar.
    private mutating func bar(_ button: String, now: Date, today: String) throws -> LiftEffect {
        switch button {
        case "tStart", "tNext": return try session.startNextSet(on: view, now: now, today: today, newID: ids.next)
        case "tSave":
            // The page turns to the day of the set being timed before it saves it. Which day is
            // on screen is the screen's business, so the player does that part.
            if case .set(let timed) = session.timer { view = timed.set.day }
            return try session.finishTimedSet(now: now, today: today, newID: ids.next)
        case "tEnd": return session.endRest(now: now)
        case "tCancel":
            session.cancelTimer()
            return .none
        default: throw XCTSkip("the player does not know the button \"\(button)\"")
        }
    }

    /// The key of an exercise the fixture names by place: "p3", or "a#1" for the second added one.
    private func key(_ place: JSON) throws -> String {
        let text = try XCTUnwrap(place.string)
        guard text.hasPrefix("a#") else { return text }
        let added = try XCTUnwrap(session.book.days[view]?.added)
        return added[try XCTUnwrap(Int(text.dropFirst(2)))].key
    }

    /// The row the fixture names as [exercise, position].
    private func set(_ place: JSON) throws -> (ref: SetRef, row: SetLog) {
        let item = try XCTUnwrap(session.book.exercise(try key(place[0]), on: view))
        let row = session.book.sets(of: item, on: view)[try XCTUnwrap(place[1].int)]
        return (SetRef(day: view, exercise: item.key, set: row.id), row)
    }
}
