import PondCore

extension Questions {
    /// The record key of a day: `2026-12-20`. A day's pinned question and both answers are
    /// stored under it, and a note names its day with it.
    ///
    /// Nothing is checked here. Only a day that exists, in the years 1 to 9999, gets a key
    /// that `day(fromKey:)` reads back; for any other stamp the text returned names no day.
    public static func key(for day: DayStamp) -> String {
        day.description
    }

    /// Whether `day` has a key that reads back as it: the day exists and its year has at
    /// most four digits. A value that names any other day could be written and never read.
    static func hasKey(_ day: DayStamp) -> Bool {
        Questions.day(fromKey: key(for: day)) == day
    }

    /// The day a record key names, or nil if the key is not exactly `YYYY-MM-DD` for a day
    /// that exists. Keys arrive from the server, so nothing about them is assumed.
    public static func day(fromKey key: String) -> DayStamp? {
        let bytes = Array(key.utf8)
        guard bytes.count == 10, bytes[4] == dash, bytes[7] == dash,
              let year = number(bytes[0..<4]), let month = number(bytes[5..<7]), let dayOfMonth = number(bytes[8..<10])
        else { return nil }
        let day = DayStamp(year: year, month: month, day: dayOfMonth)
        return GregorianDay.exists(day) ? day : nil
    }

    private static let dash = UInt8(ascii: "-")

    /// The value of a run of ASCII digits, or nil if any byte is something else.
    private static func number(_ digits: ArraySlice<UInt8>) -> Int? {
        var value = 0
        for digit in digits {
            guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(digit) else { return nil }
            value = value * 10 + Int(digit - UInt8(ascii: "0"))
        }
        return value
    }
}
