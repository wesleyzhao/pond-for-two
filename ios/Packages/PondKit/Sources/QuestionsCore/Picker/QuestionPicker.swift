import PondCore

/// Chooses the question a day gets.
///
/// Both phones run this and must arrive at the same question, so it reads nothing but its
/// arguments: no clock, no stored state, and no randomness except a generator seeded with
/// the space and the day.
///
/// The rules, in the order they apply:
///
/// 1. A day that already has a pinned question keeps it.
/// 2. Only questions of the enabled packs are drawn. A disabled pack is never drawn from.
/// 3. No question repeats while one that was never asked remains. When every question of
///    the enabled packs has been asked, the one asked longest ago comes round again, so a
///    second round follows the order of the first.
/// 4. In a couple's first 14 question days, questions of depth 3 are set aside.
/// 5. Questions from the pack of the previous question day are set aside, so two days in a
///    row never share a pack while another pack has something to offer.
/// 6. One of the questions left is drawn, the same one on both phones.
///
/// Rules 4 and 5 give way, 5 first, when keeping them would leave nothing to draw: a couple
/// gets a depth-3 question early, or the same pack twice, before it gets a repeat or no
/// question at all.
///
/// Rule 5 does not limit how long one pack can run. At the end of a round the last pack
/// with unasked questions runs alone until it is used up, and a pack that is switched on
/// after everything else was asked does the same. On the default packs that tail is short:
/// of 150 simulated couples, 125 never had one pack two days in a row and the longest run
/// was 5 days. Nothing bounds it in principle, and two packs of unequal size end their
/// round with a run about as long as the difference.
public enum QuestionPicker {
    /// How many of a couple's first question days draw only the lighter questions.
    public static let gentleDays = 14
    /// The deepest a question may be during those days.
    public static let gentleDepth = 2

    /// The question to pin for `day`, or nil if this build has no question in any enabled
    /// pack (the couple enabled only packs that a newer build added).
    ///
    /// - Parameters:
    ///   - day: The day being opened.
    ///   - space: The couple's space id. Two couples with the same history get different questions.
    ///   - library: The questions this build ships.
    ///   - enabledPacks: The ids of the packs the couple switched on. Ids the library does
    ///     not have are ignored.
    ///   - history: Every day that has a pinned question, whichever phone pinned it. A
    ///     question this build does not have still counts as a day and as asked. Rule 4
    ///     counts every day in here, also one later than `day`: a phone whose clock is days
    ///     behind its partner's opens a day with later days already pinned, and those count
    ///     toward the first 14. The previous question day of rule 5 is the latest one
    ///     before `day`.
    public static func question(
        for day: DayStamp,
        space: String,
        library: QuestionLibrary,
        enabledPacks: Set<String>,
        history: [DayStamp: QuestionOfDay]
    ) -> QuestionOfDay? {
        if let pinned = history[day] { return pinned }

        let enabled = library.packs
            .filter { enabledPacks.contains($0.id) }
            .flatMap { pack in pack.questions.map { Candidate(question: $0, pack: pack) } }
        let lastAsked = lastAskedDays(in: history)

        var candidates = enabled.filter { lastAsked[$0.question.id] == nil }
        if candidates.isEmpty {
            candidates = askedLongestAgo(enabled, lastAsked: lastAsked)
        }
        if history.count < gentleDays {
            candidates = narrowed(candidates) { $0.question.depth <= gentleDepth }
        }
        if let previousDay = history.keys.filter({ $0 < day }).max(), let previous = history[previousDay] {
            candidates = narrowed(candidates) { $0.pack.id != previous.pack }
        }
        return draw(from: candidates, space: space, day: day).map { QuestionOfDay($0.question, in: $0.pack) }
    }

    /// A question together with the pack it belongs to.
    private struct Candidate {
        var question: Question
        var pack: QuestionPack
    }

    /// For each question id in the history, the latest day it was asked.
    private static func lastAskedDays(in history: [DayStamp: QuestionOfDay]) -> [String: DayStamp] {
        var lastAsked: [String: DayStamp] = [:]
        for (day, pinned) in history {
            lastAsked[pinned.question] = max(lastAsked[pinned.question] ?? day, day)
        }
        return lastAsked
    }

    /// Of questions that have all been asked, the ones whose latest asking is the oldest.
    private static func askedLongestAgo(_ asked: [Candidate], lastAsked: [String: DayStamp]) -> [Candidate] {
        guard let oldest = asked.compactMap({ lastAsked[$0.question.id] }).min() else { return [] }
        return asked.filter { lastAsked[$0.question.id] == oldest }
    }

    /// The candidates that satisfy `rule`, or all of them if none does: a rule that would
    /// leave nothing to draw gives way.
    private static func narrowed(_ candidates: [Candidate], to rule: (Candidate) -> Bool) -> [Candidate] {
        let kept = candidates.filter(rule)
        return kept.isEmpty ? candidates : kept
    }

    /// One candidate, chosen evenly by a generator seeded with the space and the day. The
    /// candidates are put in id order first, so the choice does not depend on the order
    /// packs or questions have in the file. "v1" names this way of choosing: changing it
    /// would make two builds disagree, so a change needs a new name and a plan for that.
    private static func draw(from candidates: [Candidate], space: String, day: DayStamp) -> Candidate? {
        guard !candidates.isEmpty else { return nil }
        let ordered = candidates.sorted { $0.question.id < $1.question.id }
        var random = SeededRandom("questions.pick.v1", space, Questions.key(for: day))
        let index = min(Int(random.unit() * Double(ordered.count)), ordered.count - 1)
        return ordered[index]
    }
}
