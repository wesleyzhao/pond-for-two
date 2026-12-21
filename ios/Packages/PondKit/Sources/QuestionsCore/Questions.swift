/// Deep End, the daily question mini app: one question a day for both partners, answered
/// apart and revealed once both have answered.
///
/// This target holds the pure logic: the bundled packs, which question a day gets, what an
/// answer may be, which phase a day is in, and when the reminder fires.
public enum Questions {
    /// The id code and data use for this mini app. Ids never change; the display name
    /// ("Deep End") is a separate string.
    public static let miniAppID = "questions"
}
