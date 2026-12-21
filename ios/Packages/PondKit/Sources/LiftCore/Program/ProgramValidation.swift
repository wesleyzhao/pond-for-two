/// Why a program file was not accepted.
public enum ProgramError: Error, Equatable, Sendable {
    /// The app bundle has no file for the variant.
    case missingResource(String)
    /// The file is not the JSON this build reads.
    case unreadable(String)
    /// The file reads, but is not the program: a wrong count, an exercise missing what its kind needs.
    case invalid(String)
}

extension Program {
    /// Checks that a decoded file is the whole program, in the shape the rest of LiftCore relies on.
    ///
    /// Logs address exercises by position, so a program with a day or an exercise missing would
    /// attach people's sets to the wrong lifts. Better to refuse the file.
    public func validate(expecting expected: Variant) throws {
        guard schemaVersion == Program.schemaVersion else {
            throw ProgramError.invalid("schema version \(schemaVersion), this build reads \(Program.schemaVersion)")
        }
        guard variant == expected else {
            throw ProgramError.invalid("the file holds the \(variant.rawValue) variant, expected \(expected.rawValue)")
        }
        guard !title.isEmpty else { throw ProgramError.invalid("the variant has no title") }
        guard weeks.count == Program.weekCount else {
            throw ProgramError.invalid("\(weeks.count) weeks, expected \(Program.weekCount)")
        }
        for (weekIndex, week) in weeks.enumerated() {
            guard week.days.count == Program.daysPerWeek else {
                throw ProgramError.invalid("week \(weekIndex + 1) has \(week.days.count) days, expected \(Program.daysPerWeek)")
            }
            for (dayIndex, day) in week.days.enumerated() {
                try day.validate(named: "week \(weekIndex + 1) day \(dayIndex + 1)")
            }
        }
        let count = weeks.reduce(0) { $0 + $1.days.reduce(0) { $0 + $1.exercises.count } }
        guard count == Program.exerciseCount else {
            throw ProgramError.invalid("\(count) exercises, expected \(Program.exerciseCount)")
        }
    }
}

private extension Program.Day {
    func validate(named place: String) throws {
        guard !exercises.isEmpty else { throw ProgramError.invalid("\(place) has no exercises") }
        for (index, exercise) in exercises.enumerated() {
            if let problem = exercise.problem {
                throw ProgramError.invalid("\(place) exercise \(index + 1) (\(exercise.name)): \(problem)")
            }
        }
        for (index, swap) in swaps.enumerated() where swap.name.isEmpty || swap.sets < 1 {
            throw ProgramError.invalid("\(place) injury swap \(index + 1) has no name or no sets")
        }
    }
}

private extension Exercise {
    /// What is wrong with the exercise for its kind, or nil when it is sound.
    var problem: String? {
        if name.isEmpty { return "no name" }
        if !(maxFactor.isFinite && maxFactor > 0) { return "max factor \(maxFactor)" }
        if let bodyweightPercent, !(bodyweightPercent.isFinite && bodyweightPercent > 0) { return "bodyweight percent \(bodyweightPercent)" }
        switch kind {
        case .text:
            return sets.isEmpty ? nil : "a text exercise with sets"
        case .run:
            guard let count, count > 0 else { return "a run with no count" }
            return sets.isEmpty ? nil : "a run with sets"
        case .total:
            guard let target, target > 0 else { return "a rep total with no target" }
            return sets.isEmpty ? nil : "a rep total with planned sets"
        case .setsAndReps:
            return sets.isEmpty ? "no planned sets" : sets.lazy.compactMap(\.fixedWeightProblem).first
        case .percent:
            if max == nil { return "a percent exercise with no max" }
            if sets.isEmpty { return "no planned sets" }
            return sets.lazy.compactMap { $0.percentProblem ?? $0.fixedWeightProblem }.first
        }
    }
}

private extension PlannedSet {
    var percentProblem: String? {
        guard let percent, percent.isFinite, percent > 0 else { return "a set with no percent" }
        if let percentHigh, !(percentHigh.isFinite && percentHigh > percent) { return "a percent range that does not rise" }
        return nil
    }

    var fixedWeightProblem: String? {
        guard let fixedWeight else { return nil }
        return Double(fixedWeight).map { $0.isFinite && $0 > 0 } == true ? nil : "a fixed weight that is not a number"
    }
}
