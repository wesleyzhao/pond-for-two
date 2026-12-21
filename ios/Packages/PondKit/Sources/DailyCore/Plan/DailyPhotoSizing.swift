import Foundation

/// How large a photo is made before it is uploaded: the pixel sizes and JPEG qualities to
/// try, in order, until the result fits what the media endpoint accepts.
///
/// Numbers only. The capture screen does the resizing and encoding and asks here what to try.
public enum DailyPhotoSizing {
    /// Which of a post's two photos.
    public enum Camera: Equatable, Sendable {
        /// The main photo.
        case back
        /// The selfie.
        case front
    }

    /// One way to encode a photo.
    public struct Attempt: Equatable, Sendable {
        /// Which photo this is for.
        public let camera: Camera
        /// Its place on the ladder, 0 for the first attempt.
        public let step: Int
        /// The length in pixels to scale the photo's longer side down to.
        public let longEdge: Int
        /// The JPEG quality, from 0 to 1.
        public let quality: Double
    }

    /// A width and height in pixels.
    public struct PixelSize: Equatable, Sendable {
        /// Pixels across.
        public let width: Int
        /// Pixels down.
        public let height: Int

        /// A size of `width` by `height` pixels.
        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    /// What to do with an encoded result.
    public enum Next: Equatable, Sendable {
        /// The result fits: upload it.
        case done
        /// The result is too large: encode again like this.
        case retry(Attempt)
        /// Nothing smaller is left to try, or the encoder produced nothing. Tell the member
        /// the photo could not be prepared; do not upload.
        case giveUp
    }

    /// The most bytes one back photo may take. With the front photo's cap a post is at most
    /// 360 KB, so a day of both members' posts is at most 720 KB. A space holds 200 MB of
    /// media: 277 days at the caps (about nine months), or about 590 days (nineteen months)
    /// at the 170 KB a post experience 7.1 expects.
    public static let maximumBytes = 240_000

    /// The most bytes a front photo may take.
    public static let maximumFrontBytes = 120_000

    /// The most bytes a photo from `camera` may take.
    public static func maximumBytes(for camera: Camera) -> Int {
        camera == .back ? maximumBytes : maximumFrontBytes
    }

    /// The longer side of the back photo, in pixels (experience 7.1).
    public static let backLongEdge = 1280

    /// The longer side of the selfie, in pixels.
    public static let frontLongEdge = 720

    /// The JPEG qualities tried at full size, best first.
    public static let qualities = [0.8, 0.7, 0.6, 0.5]

    /// How many times the photo is made smaller, by a quarter each time, once the lowest
    /// quality at full size is still too large.
    public static let smallerSizes = 2

    /// Every attempt for `camera`, in the order they are tried: each quality at full size,
    /// then the lowest quality at three quarters of the size, and at three quarters again.
    /// Each attempt gives a smaller file than the one before it.
    public static func ladder(for camera: Camera) -> [Attempt] {
        let fullSize = camera == .back ? backLongEdge : frontLongEdge
        var settings = qualities.map { (longEdge: fullSize, quality: $0) }
        var longEdge = fullSize
        for _ in 0..<smallerSizes {
            longEdge = longEdge * 3 / 4
            settings.append((longEdge, qualities[qualities.count - 1]))
        }
        return settings.enumerated().map { step, setting in
            Attempt(camera: camera, step: step, longEdge: setting.longEdge, quality: setting.quality)
        }
    }

    /// The first attempt for `camera`: full size at the best quality.
    public static func firstAttempt(for camera: Camera) -> Attempt {
        ladder(for: camera)[0]
    }

    /// What to do after `attempt` produced `bytes` bytes.
    ///
    /// A result of at most `limit` bytes is done. A larger one moves one step down the
    /// ladder, and gives up at the bottom. A result of no bytes means the encoder failed,
    /// and a lower quality will not fix that.
    ///
    /// `limit` lets a caller aim below the camera's maximum (`maximumBytes(for:)`); a value
    /// above it counts as that maximum.
    public static func next(after attempt: Attempt, bytes: Int, limit: Int = .max) -> Next {
        guard bytes > 0 else { return .giveUp }
        if bytes <= min(limit, maximumBytes(for: attempt.camera)) { return .done }
        let ladder = ladder(for: attempt.camera)
        let following = attempt.step + 1
        return ladder.indices.contains(following) ? .retry(ladder[following]) : .giveUp
    }

    /// The size to scale a `width` by `height` photo to so that its longer side is
    /// `longEdge`, keeping its shape. A photo that is already small enough keeps its size:
    /// nothing is scaled up. Nil when a number is not positive.
    public static func pixelSize(width: Int, height: Int, longEdge: Int) -> PixelSize? {
        guard width > 0, height > 0, longEdge > 0 else { return nil }
        let longer = max(width, height)
        guard longer > longEdge else { return PixelSize(width: width, height: height) }
        let scale = Double(longEdge) / Double(longer)
        func scaled(_ side: Int) -> Int {
            min(longEdge, max(1, Int(saturating: (Double(side) * scale).rounded())))
        }
        return PixelSize(width: scaled(width), height: scaled(height))
    }
}
