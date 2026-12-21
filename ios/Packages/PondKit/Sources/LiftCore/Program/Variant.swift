/// Which version of the program a person trains: the original sheet or the lighter one.
///
/// Each partner picks one in Paddle's settings. A log is only meaningful against the variant it
/// was written under, because exercises are stored by their position in the day.
public enum Variant: String, Codable, Equatable, Sendable, CaseIterable {
    /// The program as written on the original sheet.
    case full
    /// The same weeks and days with lighter work and some lifts swapped.
    case scaled
}

/// A lift whose one-rep max the settings hold and percent-based exercises refer to.
public enum MaxLift: String, Codable, Equatable, Sendable, CaseIterable {
    /// The clean.
    case clean
    /// The clean pull.
    case cleanpull
    /// The back squat.
    case squat
    /// The bench press.
    case bench
    /// The deadlift.
    case deadlift

    /// The max used in its place while this one is empty: a clean pull falls back to the clean.
    public var fallback: MaxLift? {
        self == .cleanpull ? .clean : nil
    }
}
