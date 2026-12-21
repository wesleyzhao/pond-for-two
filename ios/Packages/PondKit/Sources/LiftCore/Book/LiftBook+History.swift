/// The most recent earlier session of an exercise.
public struct LastTime: Equatable, Sendable {
    /// The day it was logged on.
    public let day: DayKey
    /// The exercise as it was on that day.
    public let item: DayExercise
    /// What was logged for it.
    public let log: ExerciseLog
    /// The calendar date of that session, or empty when none was set.
    public let date: String

    /// The row at a position, when it has a weight or reps to copy.
    public func previousSet(at index: Int) -> SetLog? {
        guard log.sets.indices.contains(index) else { return nil }
        let set = log.sets[index]
        return set.weight.isEmpty && set.reps.isEmpty ? nil : set
    }

    /// What was done, in one line: "150×8 · 180×5 lb" for sets, "12 of 15 done" for a run, "Done"
    /// for a text exercise. Empty when there is nothing to show.
    public func summary(unit: String) -> String {
        switch item.exercise.kind {
        case .run:
            return "\(log.runCount)" + (item.exercise.count.map { " of \($0)" } ?? "") + " done"
        case .text:
            return log.done ? "Done" : ""
        case .setsAndReps, .percent, .total:
            return setsSummary(unit: unit)
        }
    }

    /// The exercise note and the set notes, joined and cut to the length shown.
    public var notes: String {
        let all = ([log.note] + log.sets.map(\.note)).filter { !$0.isEmpty }
        return String(all.joined(separator: " · ").prefix(LiftLimits.lastTimeNotesLength))
    }

    /// Rows up to the last one with a weight or reps, each as "weight×reps", with the unit once at the end.
    private func setsSummary(unit: String) -> String {
        let filled = log.sets.lastIndex { !$0.weight.isEmpty || !$0.reps.isEmpty }.map { log.sets[...$0] } ?? []
        let body = filled.map { set -> String in
            if !set.weight.isEmpty && !set.reps.isEmpty { return "\(set.weight)×\(set.reps)" }
            if !set.weight.isEmpty { return "\(set.weight) \(unit)" }
            return set.reps.isEmpty ? "–" : "\(set.reps) reps"
        }.joined(separator: " · ")
        let needsUnit = filled.contains { !$0.weight.isEmpty } && !(unit.isEmpty || body.contains(unit))
        return needsUnit ? body + " " + unit : body
    }
}

extension LiftBook {
    /// The most recent session before `day` of the lift shown as `name`, or nil.
    ///
    /// Earlier weeks are searched nearest first; within a week the same day number comes first,
    /// then the others in order. An exercise matches when the name it was shown under on its own
    /// day is the same lift (see `LiftNames.historyKey`), so history follows the name shown: a
    /// renamed exercise is a different lift. A match with nothing logged is passed over.
    public func lastTime(before day: DayKey, named name: String) -> LastTime? {
        let wanted = LiftNames.historyKey(name)
        guard !wanted.isEmpty else { return nil }
        let dayOrder = [day.day] + (0..<Program.daysPerWeek).filter { $0 != day.day }
        // Only weeks of the program can hold a session, so a day far outside it is not counted down from.
        let weeksBefore = Swift.min(Swift.max(day.week, 0), program.weeks.count)
        for week in (0..<weeksBefore).reversed() {
            for dayIndex in dayOrder {
                let earlier = DayKey(week: week, day: dayIndex)
                guard let logged = days[earlier] else { continue }
                for item in exercises(on: earlier) where LiftNames.historyKey(displayName(of: item, on: earlier)) == wanted {
                    if let log = logged.exercises[item.key], log.hasData {
                        return LastTime(day: earlier, item: item, log: log, date: logged.date)
                    }
                }
            }
        }
        return nil
    }
}
