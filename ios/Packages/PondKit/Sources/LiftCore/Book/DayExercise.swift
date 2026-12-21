/// One exercise as it appears on a person's day: a program exercise or one they added.
public struct DayExercise: Equatable, Sendable {
    /// The key its log is stored under in the day: "p3" for the program's fourth exercise, "a" plus an id for an added one.
    public let key: String
    /// What to do and how it is logged.
    public let exercise: Exercise
    /// The stored entry behind an added exercise. Nil for a program exercise.
    public let added: AddedExercise?

    /// The key of the program exercise at a position in its day.
    public static func programKey(_ index: Int) -> String {
        "p\(index)"
    }

    /// The exercises this one is shown as supersetted with: positions in `exercises`, each once,
    /// the ones the sheet names first.
    public static func supersetPartners(of index: Int, in exercises: [DayExercise]) -> [Int] {
        guard exercises.indices.contains(index) else { return [] }
        let previous = index - 1, next = index + 1
        var partners: [Int] = []
        if exercises[index].exercise.supersetWithPrevious, previous >= 0 { partners.append(previous) }
        if exercises[index].exercise.supersetWithNext, next < exercises.count { partners.append(next) }
        if next < exercises.count, exercises[next].exercise.supersetWithPrevious { partners.append(next) }
        if previous >= 0, exercises[previous].exercise.supersetWithNext { partners.append(previous) }
        return partners.reduce(into: []) { unique, partner in
            if !unique.contains(partner) { unique.append(partner) }
        }
    }
}
