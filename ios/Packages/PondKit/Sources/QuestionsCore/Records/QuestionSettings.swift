/// Why a change to the settings was refused.
public enum QuestionSettingsProblem: Error, Equatable, Sendable {
    /// Switching this pack off would leave no pack to draw questions from.
    case lastEnabledPack
    /// The reminder time is not a minute of the day (0 to 1439).
    case reminderMinuteOutOfRange(Int)
}

/// What a couple chose for Deep End: which packs questions are drawn from, and when the
/// daily reminder comes.
///
/// Stored in `questions.settings`, shared by the space, under the key `prefs`; the newer
/// edit wins. Both phones read the same value, so a change on one applies to both.
public struct QuestionSettings: Codable, Equatable, Sendable {
    /// The value version this build reads and writes.
    public static let version = 1
    /// The key of the one settings record.
    public static let recordKey = "prefs"
    /// The packs a couple starts with. `forever` (for the engaged and newly married) and
    /// `spark` (flirtatious) are left for the couple to switch on.
    public static let defaultPacks = ["warmup", "memory", "dreams", "daily", "deep", "thanks", "play"]
    /// The reminder time a couple starts with: 08:00, in minutes after midnight.
    public static let defaultReminderMinute = 480

    /// The version of this value's shape. Always `version` for a value this build holds.
    public let v: Int
    /// The ids of the packs that are switched on, without repeats and never empty. The list
    /// may name packs this build does not have: a newer build's packs are kept, not erased.
    public private(set) var packs: [String]
    /// When the daily reminder comes, in minutes after midnight in the space's time zone.
    public private(set) var reminderMinute: Int

    /// The settings of a couple that has not changed anything.
    public init() {
        v = QuestionSettings.version
        packs = QuestionSettings.defaultPacks
        reminderMinute = QuestionSettings.defaultReminderMinute
    }

    /// The enabled pack ids as a set: the order of `packs` means nothing.
    public var enabledPacks: Set<String> { Set(packs) }

    /// These settings with one pack switched on or off. Switching off the last enabled pack
    /// is refused; switching to the state a pack already has changes nothing.
    public func settingPack(_ id: String, enabled: Bool) -> Result<QuestionSettings, QuestionSettingsProblem> {
        var changed = self
        if enabled {
            if !id.isBlank, !packs.contains(id) { changed.packs.append(id) }
        } else if packs.contains(id) {
            guard packs.count > 1 else { return .failure(.lastEnabledPack) }
            changed.packs.removeAll { $0 == id }
        }
        return .success(changed)
    }

    /// These settings with the reminder at another minute of the day.
    public func settingReminder(minute: Int) -> Result<QuestionSettings, QuestionSettingsProblem> {
        guard GregorianDay.minutesInADay.contains(minute) else { return .failure(.reminderMinuteOutOfRange(minute)) }
        var changed = self
        changed.reminderMinute = minute
        return .success(changed)
    }

    private enum CodingKeys: String, CodingKey {
        case v, packs, reminderMinute
    }

    /// Reads settings written by any phone. A value that cannot be used is repaired, because
    /// a couple must always have a usable setting: a missing or empty pack list becomes the
    /// default packs, repeated and blank ids are dropped, and a missing or impossible
    /// reminder time becomes 08:00. A value of the wrong type (a reminder time in words, a
    /// pack list that is not a list of strings) is refused like any other unreadable record.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try RecordVersion.require(QuestionSettings.version, in: container, forKey: .v)
        v = QuestionSettings.version
        var seen = Set<String>()
        let stored = try container.decodeIfPresent([String].self, forKey: .packs) ?? []
        let usable = stored.filter { !$0.isBlank && seen.insert($0).inserted }
        packs = usable.isEmpty ? QuestionSettings.defaultPacks : usable
        let minute = try container.decodeIfPresent(Int.self, forKey: .reminderMinute)
        reminderMinute = minute.flatMap { GregorianDay.minutesInADay.contains($0) ? $0 : nil }
            ?? QuestionSettings.defaultReminderMinute
    }
}
