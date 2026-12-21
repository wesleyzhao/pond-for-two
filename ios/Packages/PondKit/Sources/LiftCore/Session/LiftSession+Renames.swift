extension LiftSession {
    /// Shows an exercise under another name on one day only.
    ///
    /// Typing the name it would have anyway clears the day's name instead. Typing the program's
    /// own name while a rename from a week on applies keeps the original for this day.
    /// Refused with `emptyName` when nothing was typed.
    @discardableResult
    public mutating func rename(_ exercise: String, on day: DayKey, forThisDayTo typed: String, newID: () -> String) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        let name = LiftNames.tidied(typed)
        guard !name.isEmpty else { throw LiftRefusal.emptyName }
        let usual = book.weekName(of: item, on: day) ?? item.exercise.name
        store(item, on: day, newID: newID)
        change(day) { $0.exercises[item.key]?.dayName = name == usual ? nil : name }
        return .day(day)
    }

    /// Shows a program exercise under another name from this day's week on, on every day it appears.
    ///
    /// Earlier weeks keep what they show, later renames are replaced, and the name set for this
    /// one day, if any, is cleared. Typing the program's own name means the original from this
    /// week on. Every exercise that shares the rename key is renamed with it
    /// (see `LiftNames.renameKey`).
    @discardableResult
    public mutating func rename(_ exercise: String, on day: DayKey, fromThisWeekOnTo typed: String) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        guard item.added == nil else { throw LiftRefusal.addedExerciseHasNoWeeks(exercise) }
        let name = LiftNames.tidied(typed)
        guard !name.isEmpty else { throw LiftRefusal.emptyName }
        showFromWeekOn(name == item.exercise.name ? "" : name, for: item, from: day.week)
        var effect = LiftEffect(settingsChanged: true)
        if book.dayName(of: item, on: day) != nil {
            change(day) { $0.exercises[item.key]?.dayName = nil }
            effect.changedDays = [day]
        }
        return effect
    }

    /// Takes back a rename: the day's own name when there is one, else the rename from a week on,
    /// from this day's week on. Earlier weeks keep the name they show. Nothing changes when the
    /// exercise already shows the program's name.
    @discardableResult
    public mutating func useOriginalName(of exercise: String, on day: DayKey) throws -> LiftEffect {
        let item = try item(exercise, on: day)
        if book.dayName(of: item, on: day) != nil {
            change(day) { $0.exercises[item.key]?.dayName = nil }
            return .day(day)
        }
        guard book.weekName(of: item, on: day) != nil else { return .none }
        showFromWeekOn("", for: item, from: day.week)
        return LiftEffect(settingsChanged: true)
    }

    /// Makes `name` (empty for the program's own) the name from `week` on: rules for that week and
    /// later go, and a rule is added unless the weeks before already show that name.
    private mutating func showFromWeekOn(_ name: String, for item: DayExercise, from week: Int) {
        let key = LiftNames.renameKey(item.exercise.name)
        var rules = (book.settings.names[key] ?? []).filter { $0.fromWeek < week }.sorted { $0.fromWeek < $1.fromWeek }
        if name != RenameRule.name(in: rules, atWeek: week) {
            rules.append(RenameRule(name: name, fromWeek: week))
        }
        book.settings.names[key] = rules.isEmpty ? nil : rules
    }
}
