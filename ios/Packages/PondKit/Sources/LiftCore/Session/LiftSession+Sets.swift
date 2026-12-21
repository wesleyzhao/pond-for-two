import Foundation

/// A field of a set a person types into.
public enum SetField: Equatable, Sendable {
    /// The weight lifted.
    case weight
    /// The reps done.
    case reps
    /// A note on the set.
    case note
}

extension LiftSession {
    /// Ticks a set as finished and starts the rest after it.
    ///
    /// An empty weight takes the suggestion. Empty reps take the plan's number, or last time's
    /// reps at that position when the plan gives none (a rep total, an added exercise without
    /// reps); "as many as possible" and "to failure" stay empty for the person to fill in.
    /// A set being timed is logged, a running rest is ended and logged, and an empty session date
    /// becomes `today`.
    @discardableResult
    public mutating func tick(_ ref: SetRef, now: Date, today: String, newID: () -> String) throws -> LiftEffect {
        let (item, index) = try place(of: ref, newID: newID)
        let day = ref.day
        let name = book.displayName(of: item, on: day)
        let lastTime = book.lastTime(before: day, named: name)
        let sets = book.sets(of: item, on: day)
        var set = sets[index]
        let planned = item.exercise.plannedSet(at: set.planIndex)
        if set.weight.isEmpty, let suggestion = book.weightSuggestion(for: item.exercise, sets: sets, index: index, lastTime: lastTime) {
            set.weight = suggestion.text
        }
        if set.reps.isEmpty {
            let planHasReps = !(planned?.reps ?? "").isEmpty
            set.reps = planned?.repsToLog ?? (planHasReps ? "" : lastTime?.previousSet(at: index)?.reps ?? "")
        }
        set.done = true
        let ticked = set
        change(day) { $0.exercises[item.key]?.sets[index] = ticked }

        var effect = LiftEffect.day(day)
        effect.dateSetToToday = dateIfEmpty(day, today: today)
        let saved = TimedSet(start: LiftClock.milliseconds(now), set: SetRef(day: day, exercise: item.key, set: ticked.id), label: label(for: item, on: day, index: index))
        effect.changedDays.formUnion(logTimer(endingWith: saved))
        timer = .rest(saved)
        return effect
    }

    /// Takes the tick off a set. What was typed stays, and so do the timer and its log.
    @discardableResult
    public mutating func untick(_ ref: SetRef, newID: () -> String) throws -> LiftEffect {
        let (item, index) = try place(of: ref, newID: newID)
        change(ref.day) { $0.exercises[item.key]?.sets[index].done = false }
        return .day(ref.day)
    }

    /// Stores what a person typed into a set's weight, reps or note, exactly as typed.
    @discardableResult
    public mutating func edit(_ field: SetField, of ref: SetRef, to text: String, newID: () -> String) throws -> LiftEffect {
        let (item, index) = try place(of: ref, newID: newID)
        change(ref.day) { logged in
            switch field {
            case .weight: logged.exercises[item.key]?.sets[index].weight = text
            case .reps: logged.exercises[item.key]?.sets[index].reps = text
            case .note: logged.exercises[item.key]?.sets[index].note = text
            }
        }
        return .day(ref.day)
    }

    /// Adds a row to a sets exercise. It follows the same planned set as the row before it and has a new id.
    @discardableResult
    public mutating func addSet(to exercise: String, on day: DayKey, newID: () -> String) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        guard item.exercise.kind.hasSets else { throw LiftRefusal.wrongKind(item.exercise.kind) }
        store(item, on: day, newID: newID)
        let id = newID()
        change(day) { logged in
            let sets = logged.exercises[item.key]?.sets ?? []
            let lastPlanned = item.exercise.sets.isEmpty ? nil : item.exercise.sets.count - 1
            let planIndex = sets.isEmpty ? lastPlanned : sets.last?.planIndex
            logged.exercises[item.key]?.sets.append(SetLog(id: id, planIndex: planIndex))
        }
        return .day(day)
    }

    /// Removes a row, planned or added. A timer running on that set is stopped without logging.
    @discardableResult
    public mutating func removeSet(_ ref: SetRef, newID: () -> String) throws -> LiftEffect {
        let (item, index) = try place(of: ref, newID: newID)
        let removed = change(ref.day) { $0.exercises[item.key]?.sets.remove(at: index) }
        if case .set(let timed) = timer, timed.set.day == ref.day, timed.set.set == removed?.id {
            timer = .idle(lastSet: nil)
        }
        return .day(ref.day)
    }

    /// Writes the timer log entries that saving a set brings: the set being timed, or the rest
    /// that was running. Anything longer than the cap is taken for a forgotten timer and dropped.
    /// Answers the days whose log grew.
    mutating func logTimer(endingWith saved: TimedSet) -> Set<DayKey> {
        switch timer {
        case .idle:
            return []
        case .rest:
            return endRunningRest(at: saved.start)
        case .set(let timed):
            guard saved.start.subtractingClamped(timed.start) <= LiftLimits.longestLoggedTimer else { return [] }
            let sameSet = timed.set.day == saved.set.day && timed.set.set == saved.set.set
            let entry = TimerEntry(
                kind: .set, start: timed.start, end: saved.start, exercise: timed.set.exercise, setID: timed.set.set,
                label: sameSet ? saved.label : timed.label,
                note: sameSet ? nil : "ended when \(saved.label) was saved"
            )
            return append(entry, to: timed.set.day)
        }
    }

    /// Ends a running rest: logs it unless it ran past the cap, and leaves the timer idle after its set.
    mutating func endRunningRest(at end: Int) -> Set<DayKey> {
        guard case .rest(let timed) = timer else { return [] }
        timer = .idle(lastSet: timed.set)
        guard end.subtractingClamped(timed.start) <= LiftLimits.longestLoggedTimer else { return [] }
        let entry = TimerEntry(kind: .rest, start: timed.start, end: end, exercise: timed.set.exercise, setID: timed.set.set, label: timed.label)
        return append(entry, to: timed.set.day)
    }

    /// Adds an entry to a day's timer log. A day outside the program gets none.
    private mutating func append(_ entry: TimerEntry, to day: DayKey) -> Set<DayKey> {
        guard book.program.day(day) != nil else { return [] }
        change(day) { $0.timerLog.append(entry) }
        return [day]
    }
}
