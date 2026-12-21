import Foundation
import PondCore

/// One note record as the phone holds it, before anything about it is trusted.
public struct DailyNoteEntry: Equatable, Sendable {
    /// The record's key, which should be a UUID.
    public let key: String
    /// The member who owns the record, and so wrote the note.
    public let author: MemberID
    /// The note.
    public let note: DailyNote
    /// When it was last written.
    public let at: Date

    /// The note record under `key` owned by `author`.
    public init(key: String, author: MemberID, note: DailyNote, at: Date) {
        self.key = key
        self.author = author
        self.note = note
        self.at = at
    }
}

/// What sits under a revealed pair, a day on which both posts can be seen on this phone:
/// the notes in the order they were written, and who left a heart.
public struct DailyThread: Equatable, Sendable {
    /// One line of text in the thread.
    public struct Line: Equatable, Sendable, Identifiable {
        /// The record's key; with `author` it names the record to edit or delete.
        public let key: UUID
        /// Who wrote it.
        public let author: MemberID
        /// What it says.
        public let text: String
        /// When it was last written.
        public let at: Date
        /// Unique within a thread: two members may, by accident or on purpose, use one key.
        public var id: String { "\(author.rawValue)/\(key.uuidString)" }
    }

    /// One heart record.
    public struct Heart: Equatable, Sendable {
        /// The record's key; with `author` it names the record to delete.
        public let key: UUID
        /// Who left it, on their partner's post.
        public let author: MemberID
    }

    /// The day the thread is under.
    public let day: DayStamp
    /// The text notes, oldest first.
    public let lines: [Line]
    /// Every heart record for the day. A member who tapped on two phones has two; taking the
    /// heart back means deleting all of theirs.
    public let hearts: [Heart]

    /// The members who left a heart.
    public var heartedBy: Set<MemberID> {
        Set(hearts.map(\.author))
    }

    /// The thread under `day`, from every note record of both members.
    ///
    /// - Notes belong under a revealed pair. While either post is missing, or the partner's
    ///   is still sealed, the thread is empty whatever records exist.
    /// - A record is left out when its key is not a UUID, its note is for another day, or
    ///   its note fails `DailyNote.validate()`.
    /// - If one member has two records under one key, the one written last counts; of two
    ///   written at the same instant, the first given.
    /// - Lines are ordered by time, then by `id` so that equal times still give one order.
    public init(under day: DailyDay, from entries: [DailyNoteEntry]) {
        self.day = day.day
        guard day.mine.post != nil, day.theirs.post != nil else {
            lines = []
            hearts = []
            return
        }
        var newest: [String: (key: UUID, entry: DailyNoteEntry)] = [:]
        for entry in entries {
            guard let key = UUID(uuidString: entry.key), entry.note.day == day.day,
                  (try? entry.note.validate()) != nil else { continue }
            let id = "\(entry.author.rawValue)/\(key.uuidString)"
            if let held = newest[id], held.entry.at >= entry.at { continue }
            newest[id] = (key, entry)
        }
        var lines: [Line] = []
        var hearts: [Heart] = []
        for (key, entry) in newest.values {
            switch entry.note.body {
            case let .text(text): lines.append(Line(key: key, author: entry.author, text: text, at: entry.at))
            case .heart: hearts.append(Heart(key: key, author: entry.author))
            }
        }
        self.lines = lines.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        self.hearts = hearts.sorted { ($0.author, $0.key.uuidString) < ($1.author, $1.key.uuidString) }
    }
}
