/// How exercise names are compared and tidied.
public enum LiftNames {
    /// Lifts the program writes in more than one way, by normalized name: both spellings share one history.
    static let historyAliases = [
        "backsquat": "squat",
        "benchpress": "bench",
        "curlsyourchoice": "curlsofchoice",
        "glutehamraise": "gluteham",
        "dbinclinebench": "dbincline",
    ]

    /// A name reduced to its lowercase letters and digits: "DB Incline-Bench" is "dbinclinebench".
    ///
    /// Letters of any script are kept, so a name written without Latin letters still compares.
    public static func normalized(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// The key two names share when they are the same lift for "last time": the normalized name,
    /// without a plural "s", with the program's alternative spellings folded together.
    ///
    /// The alias table is tried before and after the "s" is dropped, so "Bench Press" and
    /// "Glute Ham Raises" both find their alias.
    public static func historyKey(_ name: String) -> String {
        let whole = normalized(name)
        if let alias = historyAliases[whole] { return alias }
        let singular = droppingPluralS(whole)
        return historyAliases[singular] ?? singular
    }

    /// The key a rename from a week on is stored under: the program's name, normalized, without a
    /// plural "s". Exercises that share it are renamed together. Aliases play no part.
    public static func renameKey(_ programName: String) -> String {
        let key = droppingPluralS(normalized(programName))
        return key.isEmpty ? "=" + programName : key
    }

    /// A typed name made fit to store: runs of white space become one space, the ends are trimmed,
    /// and it is cut to the longest length a rename keeps. Empty when nothing was typed.
    public static func tidied(_ typed: String) -> String {
        let words = typed.split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").prefix(LiftLimits.renameLength))
    }

    private static func droppingPluralS(_ normalized: String) -> String {
        normalized.hasSuffix("s") ? String(normalized.dropLast()) : normalized
    }
}
