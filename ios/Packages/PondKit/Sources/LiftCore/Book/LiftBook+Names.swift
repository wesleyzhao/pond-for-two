extension LiftBook {
    /// The name the person gave an exercise for that day only, or nil.
    public func dayName(of item: DayExercise, on day: DayKey) -> String? {
        days[day]?.exercises[item.key]?.dayName
    }

    /// The name a rename from a week on gives an exercise in that day's week, or nil.
    ///
    /// Added exercises are never renamed this way: they exist on one day only.
    public func weekName(of item: DayExercise, on day: DayKey) -> String? {
        guard item.added == nil, let rules = settings.names[LiftNames.renameKey(item.exercise.name)] else { return nil }
        let name = RenameRule.name(in: rules, atWeek: day.week)
        return name.isEmpty ? nil : name
    }

    /// The name to show for an exercise on a day: the day's own name, else the week's, else the program's.
    public func displayName(of item: DayExercise, on day: DayKey) -> String {
        dayName(of: item, on: day) ?? weekName(of: item, on: day) ?? item.exercise.name
    }
}

extension RenameRule {
    /// The name a list of rules gives in a week: that of the rule with the latest week at or before
    /// it, the later entry winning a tie. Empty when no rule applies or the rule restores the original.
    static func name(in rules: [RenameRule], atWeek week: Int) -> String {
        var applying: RenameRule?
        for rule in rules where rule.fromWeek <= week && rule.fromWeek >= (applying?.fromWeek ?? Int.min) {
            applying = rule
        }
        return applying?.name ?? ""
    }
}
