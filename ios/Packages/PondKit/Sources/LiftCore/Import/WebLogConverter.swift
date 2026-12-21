/// Checks a web log against the program and rewrites it in Paddle's terms.
struct WebLogConverter {
    let program: Program
    /// The latest time anything in the log may carry, in milliseconds since 1970.
    let latestTime: Int

    /// `settings` are the settings as the web app stored them, with their change time. `newID`
    /// supplies ids for sets that are not the planned set of their position.
    func convert(settings: (stored: WebSettings, changedAt: Int)?, days: [String: Imported<LiftDay>], newID: () -> String) throws -> ImportedLog {
        var missing: [String] = []
        var converted: [DayKey: Imported<LiftDay>] = [:]
        for id in days.keys.sorted() {
            guard let key = DayKey(id), let planned = program.day(key), let imported = days[id] else {
                missing.append(id)
                continue
            }
            let day = try checked(imported.value, id: id, planned: planned, missing: &missing)
            try checkTime(imported.changedAt, "\(id): a change time")
            converted[key] = Imported(value: withPlanIDs(day, newID: newID), changedAt: imported.changedAt)
        }
        guard missing.isEmpty else {
            throw LiftImportError.positionsNotInProgram(first: Array(missing.prefix(LiftImport.positionsNamed)), count: missing.count)
        }
        return ImportedLog(settings: try settings.map { try checkedSettings($0.stored, changedAt: $0.changedAt) }, days: converted)
    }

    /// The settings with the program's variant, after checking the values the web page limits to a few choices.
    ///
    /// The rest goal is checked as it was stored: `LiftSettings` itself would quietly bring one
    /// that is out of range inside it, and a log the page could not have written is refused instead.
    private func checkedSettings(_ stored: WebSettings, changedAt: Int) throws -> Imported<LiftSettings> {
        var settings = stored.settings
        settings.variant = program.variant
        guard LiftSettings.roundOptions.contains(settings.round) else { throw LiftImportError.invalid("settings: round is not one of \(LiftSettings.roundOptions)") }
        guard LiftSettings.unitOptions.contains(settings.unit) else { throw LiftImportError.invalid("settings: unit is not one of \(LiftSettings.unitOptions)") }
        guard (0...LiftLimits.longestRest).contains(stored.storedRest) else {
            throw LiftImportError.invalid("settings: rest is not between 0 and \(LiftLimits.longestRest) seconds")
        }
        let typed = settings.maxes.values + [settings.bodyweight]
        guard typed.allSatisfy({ $0.count <= 32 }) else { throw LiftImportError.invalid("settings: a max or the bodyweight is longer than 32 characters") }
        try checkTime(changedAt, "settings: a change time")
        return Imported(value: settings, changedAt: changedAt)
    }

    /// Refuses a time the web app could not have stored. `what` names it: "w0d0: a change time".
    private func checkTime(_ time: Int, _ what: String) throws {
        guard time >= 0 else { throw LiftImportError.invalid("\(what) before 1970") }
        guard time <= latestTime else { throw LiftImportError.invalid("\(what) more than \(LiftImport.mostDaysAhead) days ahead") }
    }

    /// The day as stored, after checking that everything it refers to exists. Positions that do
    /// not exist are added to `missing`; values that cannot be right throw.
    private func checked(_ day: LiftDay, id: String, planned: Program.Day, missing: inout [String]) throws -> LiftDay {
        guard day.date.isEmpty || LiftCalendar.isDate(day.date) else { throw LiftImportError.invalid("\(id): the date is not a date") }
        let addedIDs = day.added.map(\.id)
        guard Set(addedIDs).count == addedIDs.count, !addedIDs.contains("") else {
            throw LiftImportError.invalid("\(id): two added exercises share an id, or one has none")
        }
        for (index, added) in day.added.enumerated() {
            guard !added.name.allSatisfy(\.isWhitespace) else { throw LiftImportError.invalid("\(id) add.[\(index)]: an added exercise with no name") }
            guard added.reps.count <= LiftLimits.addedExerciseMostSets else {
                throw LiftImportError.invalid("\(id) add.[\(index)]: an added exercise planned with more than \(LiftLimits.addedExerciseMostSets) sets")
            }
        }
        var exercises: [String: Exercise] = [:]
        for (index, exercise) in planned.exercises.enumerated() { exercises[DayExercise.programKey(index)] = exercise }
        for added in day.added { exercises[added.key] = added.exercise }
        for key in day.exercises.keys.sorted() {
            guard let exercise = exercises[key], let log = day.exercises[key] else {
                missing.append("\(id) \(key)")
                continue
            }
            try check(log, of: exercise, place: "\(id) \(key)", missing: &missing)
        }
        try checkTimerLog(day.timerLog, id: id, exercises: exercises, missing: &missing)
        return LiftDay(date: day.date, note: day.note, exercises: day.exercises, added: day.added, timerLog: day.timerLog)
    }

    /// Checks what was logged for one exercise: its run count, its name for the day and the plan
    /// positions of its sets.
    private func check(_ log: ExerciseLog, of exercise: Exercise, place: String, missing: inout [String]) throws {
        guard log.runCount >= 0 else { throw LiftImportError.invalid("\(place): a run count below zero") }
        guard log.runCount <= LiftLimits.mostRunCount else {
            throw LiftImportError.invalid("\(place): a run count above \(LiftLimits.mostRunCount)")
        }
        guard (log.dayName ?? "").count <= LiftLimits.renameLength else {
            throw LiftImportError.invalid("\(place): a name longer than \(LiftLimits.renameLength) characters")
        }
        for set in log.sets {
            if let planIndex = set.planIndex, exercise.plannedSet(at: planIndex) == nil {
                missing.append("\(place) plan index \(planIndex)")
            }
        }
    }

    /// Checks the times of each timed set and rest, and that it belongs to an exercise of the day.
    ///
    /// An entry for an added exercise ("a" and an id) is let through even when the exercise is no
    /// longer on the day: removing an added exercise leaves its entries behind. So is an entry that
    /// names no exercise, which points at no position.
    private func checkTimerLog(_ log: [TimerEntry], id: String, exercises: [String: Exercise], missing: inout [String]) throws {
        for (index, entry) in log.enumerated() {
            let place = "\(id) log.[\(index)]"
            try checkTime(entry.start, "\(place): a start time")
            try checkTime(entry.end, "\(place): an end time")
            guard entry.end >= entry.start else { throw LiftImportError.invalid("\(place): it ends before it starts") }
            let pointsNowhere = entry.exercise.isEmpty || entry.exercise.hasPrefix("a")
            if !pointsNowhere, exercises[entry.exercise] == nil { missing.append("\(place) \(entry.exercise)") }
        }
    }

    /// The day with Paddle's set ids. The first stored set of each plan index is the planned set
    /// and takes its id from the index; every other set was added and gets a new id. Timer
    /// entries follow their set to its new id.
    private func withPlanIDs(_ day: LiftDay, newID: () -> String) -> LiftDay {
        var day = day
        var renamed: [String: [String: String]] = [:]
        for key in day.exercises.keys.sorted() {
            var taken: Set<Int> = []
            for index in (day.exercises[key]?.sets ?? []).indices {
                guard let old = day.exercises[key]?.sets[index] else { continue }
                let isPlanned = old.planIndex.map { taken.insert($0).inserted } ?? false
                let id = old.planIndex.flatMap { isPlanned ? SetLog.plannedID(exercise: key, planIndex: $0) : nil } ?? newID()
                day.exercises[key]?.sets[index].id = id
                if renamed[key]?[old.id] == nil { renamed[key, default: [:]][old.id] = id }
            }
        }
        for index in day.timerLog.indices {
            let entry = day.timerLog[index]
            if let id = renamed[entry.exercise]?[entry.setID] { day.timerLog[index].setID = id }
        }
        return day
    }
}
