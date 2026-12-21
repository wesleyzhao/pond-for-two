import Foundation
import PondCore

/// The camera's steps (docs/design/visual.md, 35 to 39): the back photo, then the front
/// photo, then review with "Retake" and "Post".
///
/// It is kept on the phone after every step, so closing the camera, or the app being killed,
/// returns to the same step: a pair already taken comes back in review. The photos are the
/// encoded bytes that will be uploaded (`DailyPhotoSizing` decides their size).
public struct DailyCapture: Codable, Equatable, Sendable {
    /// Where the camera is.
    public enum Step: String, Codable, Sendable {
        /// The viewfinder on the back camera.
        case back
        /// "Now you": the front camera, which takes its photo by itself.
        case front
        /// Both taken: the pair, the caption, "Retake" and "Post".
        case review
    }

    /// Version of this value's shape.
    public var v = 1
    public private(set) var step: Step = .back
    /// The back photo's bytes, once taken.
    public private(set) var back: Data?
    /// The selfie's bytes, once taken.
    public private(set) var front: Data?
    /// When the back photo was taken: the post's time, which decides its round and lateness.
    public private(set) var takenAt: Date?
    /// The content type of both photos: `image/jpeg` or `image/heic`.
    public private(set) var contentType = "image/jpeg"
    /// The id of the back photo, named here and in the photo's own file, so the two can be
    /// matched when they are read back.
    public private(set) var backID: UUID?
    /// The id of the front photo.
    public private(set) var frontID: UUID?
    /// What the member has typed as a caption so far.
    public var caption = ""
    /// How many times "Retake" was used.
    public private(set) var retakes = 0

    /// A camera at its first step.
    public init() {}

    /// One photo as it is kept beside the capture: its bytes under the id the capture names.
    public struct Photo: Codable, Equatable, Sendable {
        public var id: UUID
        public var data: Data

        public init(id: UUID, data: Data) {
            self.id = id
            self.data = data
        }
    }

    /// A photo was taken at `at`: the back one first, then the front one. Ignored in review.
    public mutating func captured(_ photo: Data, id: UUID = UUID(), contentType: String = "image/jpeg", at: Date) {
        switch step {
        case .back:
            back = photo
            backID = id
            takenAt = at
            self.contentType = contentType
            step = .front
        case .front:
            front = photo
            frontID = id
            step = .review
        case .review:
            return
        }
    }

    /// Drops both photos and goes back to the back camera. The caption stays.
    public mutating func retake() {
        back = nil
        front = nil
        backID = nil
        frontID = nil
        takenAt = nil
        step = .back
        retakes += 1
    }

    /// Whether there is a pair to post.
    public var isReady: Bool {
        step == .review && back != nil && front != nil && takenAt != nil
    }

    /// Whether nothing has been taken or typed.
    public var isEmpty: Bool {
        back == nil && front == nil && caption.isEmpty
    }

    /// The step, the time and the caption without the photos: what is written again on every
    /// keystroke. The photos are written once each, beside it.
    public var withoutPhotos: DailyCapture {
        var copy = self
        copy.back = nil
        copy.front = nil
        return copy
    }

    /// This capture, read without its photos, with the photos read beside it. A photo counts
    /// only under the id the capture names; a step whose photo is missing, or is another
    /// take's, goes back to the back camera. The caption stays.
    public func restoring(back: Photo?, front: Photo?) -> DailyCapture {
        var copy = self
        let back = back.flatMap { $0.id == backID ? $0.data : nil }
        let front = front.flatMap { $0.id == frontID ? $0.data : nil }
        switch step {
        case .back:
            copy.back = nil
            copy.front = nil
        case .front:
            copy.back = back
            copy.front = nil
        case .review:
            copy.back = back
            copy.front = front
        }
        if (copy.step != .back && copy.back == nil) || (copy.step == .review && copy.front == nil) || (copy.step != .back && copy.takenAt == nil) {
            copy.back = nil
            copy.front = nil
            copy.backID = nil
            copy.frontID = nil
            copy.takenAt = nil
            copy.step = .back
        }
        return copy
    }
}

/// A post on its way, with its photos, kept on the phone until the server has the record.
///
/// While a post is in the outbox the records layer keeps the photos too, but a post the server
/// refused loses them there. This copy is what "Try again" sends and what the not-sent half
/// shows.
public struct DailyOutgoing: Codable, Equatable, Sendable {
    public var v = 1
    /// The day the post is for.
    public var day: String
    public var post: DailyPost
    public var back: Data
    public var front: Data
    public var contentType: String
    /// True while the post waits to be placed: its day is worked out from its time against
    /// the moments as the phone knows them after a sync, not as it guessed them offline
    /// (`DailyModel`). Absent once placed, and in what earlier builds wrote.
    public var isHeld: Bool?

    public init(day: DayStamp, post: DailyPost, back: Data, front: Data, contentType: String, isHeld: Bool = false) {
        self.day = Daily.key(for: day)
        self.post = post
        self.back = back
        self.front = front
        self.contentType = contentType
        self.isHeld = isHeld ? true : nil
    }

    /// The two uploads, under the ids the post names.
    public var attachments: [Attachment] {
        [
            Attachment(id: post.back.uuidString.lowercased(), data: back, contentType: contentType),
            Attachment(id: post.front.uuidString.lowercased(), data: front, contentType: contentType),
        ]
    }
}
