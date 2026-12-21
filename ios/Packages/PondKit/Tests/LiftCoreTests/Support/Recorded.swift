import Foundation
@testable import LiftCore

/// A log with its ids replaced by positions, the way tools/lift/parity.mjs records the page's.
///
/// The page gives sets and added exercises random ids and Paddle gives them ids of its own, so
/// two logs are compared by where things are: set "p3#1" is the second row of exercise "p3",
/// added exercise "#0" is the first one added, and its key is "a#0".
enum Recorded {
    static func day(_ day: LiftDay) -> LiftDay {
        let keys = exerciseKeys(day)
        var places: [String: [String: String]] = [:]
        var exercises: [String: ExerciseLog] = [:]
        for (key, log) in day.exercises {
            let recordedKey = keys[key] ?? key
            var log = log
            for index in log.sets.indices {
                let place = "\(recordedKey)#\(index)"
                places[key, default: [:]][log.sets[index].id] = place
                log.sets[index].id = place
            }
            exercises[recordedKey] = log
        }
        let added = day.added.enumerated().map { AddedExercise(id: "#\($0.offset)", reason: $0.element.reason, name: $0.element.name, reps: $0.element.reps) }
        let timerLog = day.timerLog.map { entry in
            TimerEntry(kind: entry.kind, start: entry.start, end: entry.end, exercise: keys[entry.exercise] ?? entry.exercise,
                       setID: places[entry.exercise]?[entry.setID] ?? "?", label: entry.label, note: entry.note)
        }
        return LiftDay(date: day.date, note: day.note, exercises: exercises, added: added, timerLog: timerLog)
    }

    static func days(_ days: [DayKey: LiftDay]) -> [String: LiftDay] {
        Dictionary(uniqueKeysWithValues: days.map { ($0.key.text, day($0.value)) })
    }

    /// "p3#1" for a set, or "?" when its day no longer has it.
    static func place(of ref: SetRef, in book: LiftBook) -> String {
        guard let item = book.exercise(ref.exercise, on: ref.day),
              let index = book.sets(of: item, on: ref.day).firstIndex(where: { $0.id == ref.set }) else { return "?" }
        let keys = book.days[ref.day].map(exerciseKeys) ?? [:]
        return "\(keys[ref.exercise] ?? ref.exercise)#\(index)"
    }

    /// The timer as the fixtures record the page's.
    static func timer(_ session: LiftSession) -> JSON {
        let book = session.book
        switch session.timer {
        case .idle(let lastSet):
            guard let lastSet else { return .object(["mode": .string("idle")]) }
            return .object(["mode": .string("idle"), "k": .string(lastSet.day.text), "set": .string(place(of: lastSet, in: book))])
        case .set(let timed):
            return running("set", timed, book)
        case .rest(let timed):
            return running("break", timed, book)
        }
    }

    private static func running(_ mode: String, _ timed: TimedSet, _ book: LiftBook) -> JSON {
        .object([
            "mode": .string(mode), "a": .number(Double(timed.start)), "k": .string(timed.set.day.text),
            "set": .string(place(of: timed.set, in: book)), "lab": .string(timed.label),
        ])
    }

    /// The recorded key of each added exercise: "a#0" for the first.
    private static func exerciseKeys(_ day: LiftDay) -> [String: String] {
        Dictionary(day.added.enumerated().map { ($0.element.key, "a#\($0.offset)") }, uniquingKeysWith: { first, _ in first })
    }
}
