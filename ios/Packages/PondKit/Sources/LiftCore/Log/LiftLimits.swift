/// Fixed limits of the log, the same as the web app's.
public enum LiftLimits {
    /// A timed set or rest longer than this is taken for a forgotten timer and is not logged. Milliseconds.
    public static let longestLoggedTimer = 30 * 60 * 1000
    /// A timer started longer ago than this is dropped when the app comes back. Milliseconds.
    public static let staleTimer = 3 * 60 * 60 * 1000
    /// The longest rest goal, in seconds.
    public static let longestRest = 60 * 60
    /// The most repeats a run counts up to.
    public static let mostRunCount = 999
    /// Sets an added exercise gets when none are given.
    public static let addedExerciseDefaultSets = 3
    /// The most sets an added exercise starts with.
    public static let addedExerciseMostSets = 20
    /// The longest name a rename keeps, in characters.
    public static let renameLength = 60
    /// How much of last time's notes is shown, in characters.
    public static let lastTimeNotesLength = 140
}
