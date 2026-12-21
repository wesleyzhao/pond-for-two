import Foundation

/// What the corner of a switcher tile shows for what waits in that mini app.
public enum TileBadge: Hashable, Sendable {
    case none
    /// One thing waits: "needs you".
    case dot
    /// Several wait, and how many.
    case count(Int)

    /// A mini app reports a number. One is a dot, because one thing waiting is "your turn"
    /// and a "1" in a capsule says no more than the dot does; more is the count.
    public init(_ waiting: Int) {
        switch waiting {
        case ..<1: self = .none
        case 1: self = .dot
        default: self = .count(waiting)
        }
    }
}

/// One tile of the switcher: a mini app that is on, with what its model says about itself.
public struct ShellTile: Identifiable, Hashable, Sendable {
    public let id: MiniAppID
    /// The mini app's name.
    public let title: String
    /// An SF Symbol name.
    public let symbol: String
    /// The mini app's news, when it has any. Never empty.
    public let line: String?
    public let badge: TileBadge
    /// True for the mini app the switcher was opened from.
    public let isCurrent: Bool

    public init(id: MiniAppID, title: String, symbol: String, line: String? = nil, badge: TileBadge = .none, isCurrent: Bool = false) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.line = line
        self.badge = badge
        self.isCurrent = isCurrent
    }
}

extension DayStamp {
    /// The number of this day counted from a fixed day long ago, so that two days can be
    /// subtracted. The Gregorian calendar, whatever calendar the phone is set to.
    var ordinal: Int {
        // Days from civil, with the year starting in March so the leap day comes last.
        let shifted = month <= 2 ? year - 1 : year
        let era = (shifted >= 0 ? shifted : shifted - 399) / 400
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra
    }

    /// How many days after this one `other` is. Negative when it is earlier.
    public func days(until other: DayStamp) -> Int {
        other.ordinal - ordinal
    }
}

extension Space {
    /// Whole days from the anniversary to `today`, for "1,650 days together". Nil when the
    /// space has no anniversary, and when the count would be zero or less: a line that says
    /// "0 days together" is not worth its place.
    public func daysTogether(on today: DayStamp) -> Int? {
        guard let anniversary else { return nil }
        let days = anniversary.days(until: today)
        return days > 0 ? days : nil
    }
}

extension ShellTile {
    /// What VoiceOver says for the tile, which is one button: the name, the line under it,
    /// then what the corner and the chip show. "Ripple. Miles posted. Your turn. Needs you."
    /// - Parameters:
    ///   - glance: the line the tile shows under the name.
    ///   - note: the words of a chip the tile carries besides "You were here", if any.
    public func spokenLabel(glance: String, note: String? = nil) -> String {
        var parts = [title, glance]
        if let note { parts.append(note) }
        switch badge {
        case .none: break
        case .dot: parts.append("Needs you")
        case .count(let count): parts.append("\(count) new")
        }
        if isCurrent { parts.append("You were here") }
        // Each part is a sentence of its own, so the voice pauses between them.
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.hasSuffix(".") || $0.hasSuffix("!") || $0.hasSuffix("?") ? $0 : $0 + "." }
            .joined(separator: " ")
    }
}

/// The words of the switcher's header.
public enum SwitcherWords {
    /// The couple's names as the header shows them, "Juno & Miles", or as it is read, "Juno
    /// and Miles". In the space's own order, so both phones say the same. The space's name
    /// when it has no members with a name.
    public static func names(of space: Space, spoken: Bool = false) -> String {
        let names = space.members
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !names.isEmpty else { return space.name }
        return names.joined(separator: spoken ? " and " : " & ")
    }

    /// "1,650 days together", with the locale's grouping; one day is "1 day together".
    public static func daysLine(_ days: Int, locale: Locale = .current) -> String {
        guard days != 1 else { return "1 day together" }
        return "\(days.formatted(.number.locale(locale))) days together"
    }
}
