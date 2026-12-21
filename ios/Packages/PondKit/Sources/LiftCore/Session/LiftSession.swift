/// One person's log together with the phone's timer, and every change a person can make to them.
///
/// A value with no clock, no randomness and no storage of its own: each change is given the
/// time, the calendar day and a source of new ids, and answers which records now need saving.
public struct LiftSession: Equatable, Sendable {
    /// The program, the person's settings and their days.
    public var book: LiftBook
    /// The set and rest timer of this phone.
    public var timer: LiftTimer

    /// A session over a book, with the timer idle unless given.
    public init(book: LiftBook, timer: LiftTimer = .idle(lastSet: nil)) {
        self.book = book
        self.timer = timer
    }
}

/// What a change touched, so the caller knows what to save.
public struct LiftEffect: Equatable, Sendable {
    /// Days whose record changed.
    public var changedDays: Set<DayKey> = []
    /// Whether the settings record changed.
    public var settingsChanged = false
    /// Whether the change filled in an empty session date with today, which the screen says in a toast.
    public var dateSetToToday = false

    static let none = LiftEffect()

    static func day(_ day: DayKey) -> LiftEffect {
        LiftEffect(changedDays: [day])
    }
}

/// Why a change was not made.
public enum LiftRefusal: Error, Equatable, Sendable {
    /// The day is not in the program.
    case unknownDay(DayKey)
    /// The day has no exercise under that key.
    case unknownExercise(String)
    /// The exercise has no such set.
    case unknownSet(SetRef)
    /// The exercise is not of the kind the change needs.
    case wrongKind(ExerciseKind)
    /// Only an exercise the person added can be removed.
    case notAnAddedExercise(String)
    /// An added exercise lives on one day and cannot be renamed from a week on.
    case addedExerciseHasNoWeeks(String)
    /// The name is empty.
    case emptyName
    /// The text is not a date written as "2026-12-21".
    case notADate(String)
    /// The day has no injury swap or timer entry at that position.
    case outOfRange(Int)
    /// The set is already ticked, so it cannot be timed.
    case setAlreadySaved
    /// Another set is being timed. `label` names it.
    case anotherSetIsBeingTimed(label: String)
    /// No set is being timed.
    case noSetIsBeingTimed
    /// Every set of the day is ticked.
    case nothingLeftToTime
}

extension LiftSession {
    /// The exercise under a key on a day of the program.
    func item(_ key: String, on day: DayKey) throws -> DayExercise {
        guard book.program.day(day) != nil else { throw LiftRefusal.unknownDay(day) }
        guard let item = book.exercise(key, on: day) else { throw LiftRefusal.unknownExercise(key) }
        return item
    }

    /// Changes a day's record, creating it when the day has none yet.
    mutating func change<Result>(_ day: DayKey, _ body: (inout LiftDay) throws -> Result) rethrows -> Result {
        try body(&book.days[day, default: LiftDay()])
    }

    /// Stores an exercise's first rows when nothing is stored for it yet.
    ///
    /// Planned rows take their ids from the plan. The open row of a rep total has no plan
    /// position, so it takes a new id.
    mutating func store(_ item: DayExercise, on day: DayKey, newID: () -> String) {
        change(day) { logged in
            guard logged.exercises[item.key] == nil else { return }
            var sets = SetLog.initial(for: item.exercise, key: item.key)
            for index in sets.indices where sets[index].id == SetLog.unsavedID { sets[index].id = newID() }
            logged.exercises[item.key] = ExerciseLog(sets: sets)
        }
    }

    /// Where a set is among its exercise's rows. The exercise is stored first when nothing was stored for it.
    ///
    /// A rep total's open row is addressed by `SetLog.unsavedID` until it has an id of its own.
    mutating func place(of ref: SetRef, newID: () -> String) throws -> (item: DayExercise, index: Int) {
        let item = try item(ref.exercise, on: ref.day)
        let rows = book.sets(of: item, on: ref.day)
        guard let index = rows.firstIndex(where: { $0.id == ref.set }) else { throw LiftRefusal.unknownSet(ref) }
        store(item, on: ref.day, newID: newID)
        return (item, index)
    }

    /// Fills in the session date with `today` when it is still empty. Answers whether it did.
    mutating func dateIfEmpty(_ day: DayKey, today: String) -> Bool {
        change(day) { logged in
            guard logged.date.isEmpty else { return false }
            logged.date = today
            return true
        }
    }

    /// How a set is named on the timer bar and in the timer log: "Squat · set 3".
    func label(for item: DayExercise, on day: DayKey, index: Int) -> String {
        "\(book.displayName(of: item, on: day)) · set \(index + 1)"
    }
}
