import Foundation

/// One member's post for one day: the two photos taken at the moment, back camera and front.
///
/// It is stored as the member's own record in `Daily.postsCollection` under the day as key
/// and gate, written once. The partner's copy stays sealed until you have posted for the
/// same day.
public struct DailyPost: Equatable, Sendable {
    /// Version of this value's shape. A breaking change raises it.
    public var v = 1
    /// Media id of the back-camera photo.
    public var back: UUID
    /// Media id of the front-camera photo.
    public var front: UUID
    /// When the photos were taken, by the phone that took them. Stored to the millisecond.
    public var takenAt: Date
    /// Seconds from the day's moment to the photo, or 0 when it was taken on time, which
    /// means within five minutes. `DailyRound.lateBy(takenAt:)` computes it.
    public var lateBy: Int
    /// A line the member added, or nil. At most `captionLimit` characters.
    public var caption: String?

    /// A post of two uploaded photos. Nothing is checked here; see `validate()`.
    public init(back: UUID, front: UUID, takenAt: Date, lateBy: Int, caption: String? = nil) {
        self.back = back
        self.front = front
        self.takenAt = takenAt
        self.lateBy = lateBy
        self.caption = caption
    }
}

/// The stored shape. It is written out, not left to the encoder's settings, because a post
/// is written once and must read the same on every build from then on:
/// `{"v":1,"back":"<lower-case uuid>","front":"<lower-case uuid>","takenAt":<ms since 1970>,"lateBy":0,"caption":"…"}`,
/// with `caption` left out when there is none.
extension DailyPost: Codable {
    private enum CodingKeys: String, CodingKey {
        case v, back, front, takenAt, lateBy, caption
    }

    /// Reads the stored shape above. Throws when a field is of the wrong type, when one
    /// other than `caption` is missing, and when `takenAt` is not a finite number of
    /// milliseconds. Whether the values make sense is not checked here; see `validate()`
    /// and `normalized`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let milliseconds = try container.decode(Double.self, forKey: .takenAt)
        guard milliseconds.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .takenAt, in: container, debugDescription: "not a time")
        }
        self.init(
            back: try container.decode(UUID.self, forKey: .back),
            front: try container.decode(UUID.self, forKey: .front),
            takenAt: Date(timeIntervalSince1970: milliseconds / 1000),
            lateBy: try container.decode(Int.self, forKey: .lateBy),
            caption: try container.decodeIfPresent(String.self, forKey: .caption)
        )
        v = try container.decode(Int.self, forKey: .v)
    }

    /// Writes the stored shape above. `takenAt` goes out as whole milliseconds since 1970,
    /// rounded to the nearest, and `caption` is left out when there is none.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        // Lower case: the records layer finds the photos a value names by their ids written
        // exactly as the uploads name them, and the contract writes them in lower case
        // (docs/RECORDS.md, section 3.4). Foundation would write them in upper case.
        try container.encode(back.uuidString.lowercased(), forKey: .back)
        try container.encode(front.uuidString.lowercased(), forKey: .front)
        try container.encode(Int(saturating: (takenAt.timeIntervalSince1970 * 1000).rounded()), forKey: .takenAt)
        try container.encode(lateBy, forKey: .lateBy)
        try container.encodeIfPresent(caption, forKey: .caption)
    }
}

extension DailyPost {
    /// The most characters a caption may have, counted as a person sees them.
    public static let captionLimit = 140

    /// Why a post breaks the rules.
    public enum Invalid: Error, Equatable, Sendable {
        /// The value was written by a build with a newer shape.
        case unsupportedVersion(Int)
        /// Both photos name the same media id.
        case samePhotoTwice
        /// `lateBy` is negative, is a late value inside the five minutes of grace, or is
        /// longer than any round lasts.
        case lateByOutOfRange
        /// The caption shows nothing: it is empty, or only spaces and invisible characters.
        /// A post without a caption stores none.
        case captionBlank
        /// The caption is over `captionLimit`.
        case captionTooLong
        /// The caption has spaces or line breaks around it.
        case captionNotTrimmed
    }

    /// Throws when this post breaks a rule. Call it before writing a post.
    public func validate() throws {
        guard v == 1 else { throw Invalid.unsupportedVersion(v) }
        guard back != front else { throw Invalid.samePhotoTwice }
        guard lateBy == 0 || (DailyRound.onTimeGrace + 1...DailyRound.longestDuration).contains(lateBy) else {
            throw Invalid.lateByOutOfRange
        }
        guard let caption else { return }
        switch DailyText.problem(in: caption, limit: Self.captionLimit) {
        case .blank: throw Invalid.captionBlank
        case .tooLong: throw Invalid.captionTooLong
        case .notTrimmed: throw Invalid.captionNotTrimmed
        case nil: return
        }
    }

    /// The post for two photos taken at `takenAt` in `round`, ready to write: the time is
    /// rounded to the millisecond it is stored with, `lateBy` is worked out against the
    /// round's moment, and the caption is cleaned as `caption(from:)` cleans it.
    public init(back: UUID, front: UUID, takenAt: Date, in round: DailyRound, typedCaption: String?) {
        let milliseconds = (takenAt.timeIntervalSince1970 * 1000).rounded()
        self.init(
            back: back,
            front: front,
            takenAt: Date(timeIntervalSince1970: milliseconds / 1000),
            lateBy: round.lateBy(takenAt: takenAt),
            caption: Self.caption(from: typedCaption)
        )
    }

    /// What the member typed as a caption, made storable: trimmed, cut to `captionLimit`,
    /// and nil when nothing is left.
    public static func caption(from typed: String?) -> String? {
        typed.flatMap { DailyText.cleaned($0, limit: captionLimit) }
    }

    /// This post with every field a screen words brought inside the rules: `lateBy` between
    /// on time and the longest round, the caption cleaned as `caption(from:)` cleans it.
    ///
    /// A partner's post arrives from the network and is shown whatever it holds, because the
    /// day still has a photo; this is the copy to show. The media ids, the time and the
    /// version are left as they are.
    public var normalized: DailyPost {
        var post = self
        post.lateBy = lateBy <= DailyRound.onTimeGrace ? 0 : min(lateBy, DailyRound.longestDuration)
        post.caption = Self.caption(from: caption)
        return post
    }

    /// Whether the post was on time, or how late it was.
    public var lateness: DailyLateness {
        DailyLateness(lateBy: lateBy)
    }
}
