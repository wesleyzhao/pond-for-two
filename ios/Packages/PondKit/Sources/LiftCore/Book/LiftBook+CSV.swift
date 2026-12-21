extension LiftBook {
    /// The whole log as CSV, one row per logged set, in the web app's columns.
    ///
    /// Days come in program order. A run or the warm-up is one row; an exercise with only a note
    /// is one row; a day's note is a row named "Day note". Names are the ones shown. "Week of" is
    /// the week's first date when the settings hold a start date, and empty otherwise.
    public func csv() -> String {
        var rows = [LiftCSV.header]
        for day in days.keys.sorted() where program.day(day) != nil {
            guard let logged = days[day] else { continue }
            let weekOf = settings.start.flatMap { LiftCalendar.dates(ofWeek: day.week, start: $0) }?.first ?? ""
            let lead = ["\(day.week + 1)", weekOf, "\(day.day + 1)", logged.date]
            for item in exercises(on: day) {
                guard let log = logged.exercises[item.key] else { continue }
                let name = displayName(of: item, on: day)
                rows += rowsFor(item, log: log, in: logged).map { lead + [name] + $0 }
            }
            if !logged.note.isEmpty { rows.append(lead + ["Day note"] + LiftCSV.blank(9) + [logged.note]) }
        }
        return rows.map { $0.map(LiftCSV.quoted).joined(separator: ",") }.joined(separator: "\n")
    }

    /// The rows of one exercise, without the leading day and name columns.
    private func rowsFor(_ item: DayExercise, log: ExerciseLog, in day: LiftDay) -> [[String]] {
        let exercise = item.exercise
        if !exercise.kind.hasSets {
            guard log.runCount != 0 || log.done || !log.note.isEmpty else { return [] }
            let target = exercise.count.map { "\($0) reps" } ?? ""
            let reps = exercise.kind == .run ? "\(log.runCount)" : ""
            let saved = log.done || log.runCount != 0 ? "yes" : ""
            return [["", target, "", "", reps, saved, "", "", "", log.note]]
        }
        var rows: [[String]] = []
        for (index, set) in log.sets.enumerated() where set.hasData {
            let target = settings.target(for: exercise, set: exercise.plannedSet(at: set.planIndex))
            let timed = day.timerLog.filter { $0.setID == set.id }
            let setTime = timed.first { $0.kind == .set }.map { LiftCSV.duration($0.duration) } ?? ""
            let rest = timed.first { $0.kind == .rest }.map { LiftCSV.duration($0.duration) } ?? ""
            rows.append(["\(index + 1)", target.text, target.weightText, set.weight, set.reps, set.done ? "yes" : "", setTime, rest, set.note, rows.isEmpty ? log.note : ""])
        }
        if rows.isEmpty, !log.note.isEmpty { rows.append(LiftCSV.blank(9) + [log.note]) }
        return rows
    }
}

/// The text rules of the CSV export.
public enum LiftCSV {
    static let header = ["Week", "Week of", "Day", "Date", "Exercise", "Set", "Target", "Target weight", "Weight", "Reps", "Saved",
                         "Set time", "Rest after", "Set note", "Exercise note"]

    static func blank(_ count: Int) -> [String] {
        Array(repeating: "", count: count)
    }

    /// A length of time as shown in the log: "0:45", "2:05", "1:02:05". Rounded to the second; never negative.
    public static func duration(_ milliseconds: Int) -> String {
        let seconds = Swift.max(0, Int(JSNumber.round(Double(milliseconds) / 1000)))
        let hours = seconds / 3600, minutes = seconds % 3600 / 60
        let pair = { (value: Int) in value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(pair(minutes)):\(pair(seconds % 60))" : "\(minutes):\(pair(seconds % 60))"
    }

    /// A field in quotes when it holds a comma, a quote, a line feed or a carriage return, with quotes doubled.
    ///
    /// The text is read code point by code point: a quote followed by a combining mark is one
    /// character to Swift and would be missed otherwise. (The web page leaves a field with a
    /// lone carriage return bare, which splits the row in most readers.)
    static func quoted(_ field: String) -> String {
        let quote: Unicode.Scalar = "\""
        guard field.unicodeScalars.contains(where: { $0 == "," || $0 == quote || $0 == "\n" || $0 == "\r" }) else { return field }
        var quoted = String.UnicodeScalarView([quote])
        for scalar in field.unicodeScalars {
            if scalar == quote { quoted.append(quote) }
            quoted.append(scalar)
        }
        quoted.append(quote)
        return String(quoted)
    }
}
