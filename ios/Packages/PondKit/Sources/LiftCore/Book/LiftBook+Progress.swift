/// How far along a day or a week is.
///
/// Not named `Progress`: Foundation has a type of that name, and every file that imports both
/// would have to spell out which one it means.
public enum LiftProgress: Equatable, Sendable {
    /// Nothing ticked, counted or timed.
    case untouched
    /// Something logged, but work is left.
    case partly
    /// Everything the day asks for is done.
    case done
}

extension LiftBook {
    /// Whether a day counts as logged (see `LiftDay.isLogged`).
    public func isLogged(_ day: DayKey) -> Bool {
        days[day]?.isLogged ?? false
    }

    /// How far along a day is.
    ///
    /// Done means every exercise shown on the day is finished: the warm-up ticked, each run at its
    /// count, every row of a sets exercise ticked, each rep total reached. Exercises the person
    /// added count too. A sets exercise whose rows were all removed asks for nothing and is finished.
    /// A day outside the program is untouched whatever is stored for it.
    public func progress(on day: DayKey) -> LiftProgress {
        guard program.day(day) != nil, isLogged(day) else { return .untouched }
        return exercises(on: day).allSatisfy { isFinished($0, on: day) } ? .done : .partly
    }

    /// How far along a week is: done when all its days are, untouched when none is logged.
    public func progress(ofWeek week: Int) -> LiftProgress {
        let days = (0..<Program.daysPerWeek).map { progress(on: DayKey(week: week, day: $0)) }
        if days.allSatisfy({ $0 == .done }) { return .done }
        return days.allSatisfy { $0 == .untouched } ? .untouched : .partly
    }

    private func isFinished(_ item: DayExercise, on day: DayKey) -> Bool {
        let log = days[day]?.exercises[item.key]
        switch item.exercise.kind {
        case .text:
            return log?.done ?? false
        case .run:
            return (log?.runCount ?? 0) >= (item.exercise.count ?? 0)
        case .total:
            return repsDone(in: log?.sets ?? []) >= (item.exercise.target ?? 0)
        case .setsAndReps, .percent:
            return sets(of: item, on: day).allSatisfy(\.done)
        }
    }
}
