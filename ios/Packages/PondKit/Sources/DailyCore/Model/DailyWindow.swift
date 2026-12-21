import Foundation
import PondCore

/// The part of the day in which the couple's daily moment may fall, as minutes after
/// midnight on a clock in the space's time zone: from `start` up to, not including, `end`.
///
/// One shared record holds it (`Daily.settingsCollection`, key `Daily.windowKey`), so a change
/// on one phone moves the moment on both. The default is 10:00 to 21:00. It decides only the
/// days whose moment is not fixed yet: a day's moment is written down once, when its round
/// opens or is about to (`DailyFixedMoment`), and a later window never moves it.
public struct DailyWindow: Codable, Equatable, Sendable {
    /// The shape this build writes and the newest it reads. Version 2 is the same three fields
    /// as version 1; it was raised when fixed moments came in, so that a build that does not
    /// know them reads the window as "update to see this" and never writes one.
    public static let version = 2

    /// Version of this value's shape. A breaking change raises it.
    public var v = DailyWindow.version
    /// The first minute the moment may fall on.
    public var start = 600
    /// The minute the window ends; the moment falls before it.
    public var end = 1260

    /// The default window, 10:00 to 21:00.
    public init() {}

    /// A window from `start` to `end`, in minutes after midnight. Nothing is checked here;
    /// see `validate()`.
    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

extension DailyWindow {
    /// The shortest window allowed, in minutes. Below this the moment stops being a surprise.
    public static let minimumLength = 60

    /// Minutes in a day, the largest value `end` may have.
    public static let minutesInDay = 1440

    /// Why a window cannot be used.
    public enum Invalid: Error, Equatable, Sendable {
        /// The value was written by a build with a newer shape.
        case unsupportedVersion(Int)
        /// `start` or `end` is not a minute of one day (`start` 0 to 1439, `end` 1 to 1440).
        case outsideTheDay
        /// `end` is at or before `start`, or less than `minimumLength` after it.
        case tooShort
    }

    /// Throws when this window cannot be used. Call it before writing a window the user chose.
    public func validate() throws {
        guard (1...Self.version).contains(v) else { throw Invalid.unsupportedVersion(v) }
        guard (0..<Self.minutesInDay).contains(start), (1...Self.minutesInDay).contains(end) else {
            throw Invalid.outsideTheDay
        }
        guard end - start >= Self.minimumLength else { throw Invalid.tooShort }
    }

    /// Whether `validate()` passes.
    public var isValid: Bool {
        (try? validate()) != nil
    }

    /// This window when it is valid, otherwise the default window.
    ///
    /// A stored window is read from the network and may be anything. Both phones apply this
    /// same rule to the same record, so they still agree on the moment. Nothing is repaired
    /// piece by piece: a window that is wrong in any way is replaced as a whole.
    public var normalized: DailyWindow {
        isValid ? self : DailyWindow()
    }

    /// Whether the two windows open at the same minutes, whatever version wrote them.
    public func hasSameTimes(as other: DailyWindow) -> Bool {
        start == other.start && end == other.end
    }
}
