import Foundation

extension LiftSession {
    /// Adds an exercise of the person's own to a day, logged as sets and reps.
    ///
    /// `sets` of nil or zero means the usual three, and no more than twenty are made. `reps`
    /// is the reps asked of each set, as typed, and may be empty. Refused with `emptyName` when
    /// the name is blank.
    @discardableResult
    public mutating func addExercise(named name: String, sets: Int?, reps: String, on day: DayKey, newID: () -> String) throws -> LiftEffect {
        let name = name.trimmed
        guard !name.isEmpty else { throw LiftRefusal.emptyName }
        let count = sets ?? 0
        return try add(name: name, sets: count == 0 ? LiftLimits.addedExerciseDefaultSets : count, reps: reps.trimmed, reason: "", on: day, newID: newID)
    }

    /// Adds one of the day's injury swaps to the day, by its position in the program's list.
    @discardableResult
    public mutating func addSwap(at index: Int, on day: DayKey, newID: () -> String) throws -> LiftEffect {
        guard let planned = book.program.day(day) else { throw LiftRefusal.unknownDay(day) }
        guard planned.swaps.indices.contains(index) else { throw LiftRefusal.outOfRange(index) }
        let swap = planned.swaps[index]
        return try add(name: swap.name, sets: swap.sets, reps: swap.reps, reason: swap.reason, on: day, newID: newID)
    }

    /// Removes an exercise the person added, with everything logged for it.
    @discardableResult
    public mutating func removeExercise(_ exercise: String, on day: DayKey) throws -> LiftEffect {
        guard let added = try item(exercise, on: day).added else { throw LiftRefusal.notAnAddedExercise(exercise) }
        change(day) { logged in
            logged.added.removeAll { $0.id == added.id }
            logged.exercises[added.key] = nil
        }
        return .day(day)
    }

    /// Marks a text exercise, such as the warm-up, done, or not done when it was.
    /// Marking it done fills in an empty session date with `today`.
    @discardableResult
    public mutating func toggleDone(_ exercise: String, on day: DayKey, today: String) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        guard item.exercise.kind == .text else { throw LiftRefusal.wrongKind(item.exercise.kind) }
        let done = change(day) { logged -> Bool in
            logged.exercises[item.key, default: ExerciseLog()].done.toggle()
            return logged.exercises[item.key]?.done ?? false
        }
        if done { _ = dateIfEmpty(day, today: today) }
        return .day(day)
    }

    /// Counts a run up or down by `step`, never below zero or above `LiftLimits.mostRunCount`.
    /// Fills in an empty session date with `today`.
    @discardableResult
    public mutating func countRun(_ exercise: String, by step: Int, on day: DayKey, today: String) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        guard item.exercise.kind == .run else { throw LiftRefusal.wrongKind(item.exercise.kind) }
        change(day) { logged in
            let count = logged.exercises[item.key]?.runCount ?? 0
            logged.exercises[item.key, default: ExerciseLog()].runCount = Swift.min(LiftLimits.mostRunCount, Swift.max(0, count.addingClamped(step)))
        }
        _ = dateIfEmpty(day, today: today)
        return .day(day)
    }

    /// Sets the session date, "2026-12-21", or clears it with an empty text.
    @discardableResult
    public mutating func setDate(_ date: String, on day: DayKey) throws -> LiftEffect {
        guard book.program.day(day) != nil else { throw LiftRefusal.unknownDay(day) }
        guard date.isEmpty || LiftCalendar.isDate(date) else { throw LiftRefusal.notADate(date) }
        change(day) { $0.date = date }
        return .day(day)
    }

    /// Sets the note for the day.
    @discardableResult
    public mutating func setNote(_ note: String, on day: DayKey) throws -> LiftEffect {
        guard book.program.day(day) != nil else { throw LiftRefusal.unknownDay(day) }
        change(day) { $0.note = note }
        return .day(day)
    }

    /// Sets the note on one exercise of a day.
    @discardableResult
    public mutating func setNote(_ note: String, onExercise exercise: String, on day: DayKey, newID: () -> String) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        store(item, on: day, newID: newID)
        change(day) { $0.exercises[item.key]?.note = note }
        return .day(day)
    }

    private mutating func add(name: String, sets: Int, reps: String, reason: String, on day: DayKey, newID: () -> String) throws -> LiftEffect {
        guard book.program.day(day) != nil else { throw LiftRefusal.unknownDay(day) }
        let count = Swift.max(0, Swift.min(sets, LiftLimits.addedExerciseMostSets))
        let added = AddedExercise(id: newID(), reason: reason, name: name, reps: Array(repeating: reps, count: count))
        change(day) { $0.added.append(added) }
        return .day(day)
    }
}

private extension String {
    /// The text without white space at either end.
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
