import Foundation

/// Builds concrete rendition URLs for a photo.
///
/// Google's image server takes sizing options after `=`: `w`/`h` bound the size,
/// `-c` center-crops to exactly w x h and `-p` smart-crops (keeps faces in frame).
public enum ImageURL {
    public enum Rendition: Hashable, Sendable {
        /// Scaled to fit within `width` pixels wide, keeping aspect ratio.
        case fit(width: Int)
        /// Cropped to exactly `width` x `height` pixels, keeping faces in frame where possible.
        case crop(width: Int, height: Int)
    }

    public static func url(for photo: Photo, _ rendition: Rendition) -> URL? {
        url(base: photo.baseURL, rendition)
    }

    public static func url(base: String, _ rendition: Rendition) -> URL? {
        guard base.hasPrefix("https://lh3.googleusercontent.com/") else {
            // Demo / test content: pass the rendition through as a query the demo loader understands.
            guard var components = URLComponents(string: base) else { return nil }
            var items = components.queryItems ?? []
            switch rendition {
            case .fit(let width):
                items.append(URLQueryItem(name: "fit", value: String(bucket(width))))
            case .crop(let width, let height):
                items.append(URLQueryItem(name: "crop", value: "\(width)x\(height)"))
            }
            components.queryItems = items
            return components.url
        }
        switch rendition {
        case .fit(let width):
            return URL(string: "\(base)=w\(bucket(width))")
        case .crop(let width, let height):
            return URL(string: "\(base)=w\(width)-h\(height)-p")
        }
    }

    /// The whole photo for a frame `points` wide on a screen with `scale` pixels per point.
    /// Nil when that is not a length (see `pixels`).
    public static func fit(points: Double, scale: Double) -> Rendition? {
        pixels(points * scale).map { .fit(width: $0) }
    }

    /// The photo cropped to `aspect` (width / height) for a frame `points` wide on a screen with
    /// `scale` pixels per point. Nil when the frame has no area: there is nothing to load for it.
    public static func crop(points: Double, aspect: Double, scale: Double) -> Rendition? {
        guard let width = pixels((points * scale).rounded(.up)), width >= 1,
              let height = pixels((Double(width) / aspect).rounded()), height >= 1 else { return nil }
        return .crop(width: width, height: height)
    }

    /// Far more than any screen or photo, and small enough to always fit an `Int`.
    static let maxPixels: Double = 100_000

    /// A length in pixels as an `Int`. Converting a Double that is not finite or is out of range
    /// traps, and a view that has not been given its size yet hands out exactly those: a frame
    /// zero points wide has the aspect ratio 0, and dividing by it gives infinity or NaN.
    static func pixels(_ value: Double) -> Int? {
        guard value.isFinite, (0...maxPixels).contains(value) else { return nil }
        return Int(value)
    }

    /// Snap requested widths to a few buckets so the same rendition is reused across screens and cached once.
    static func bucket(_ width: Int) -> Int {
        for candidate in [160, 360, 540, 720, 1080, 1440, 2048] where width <= candidate {
            return candidate
        }
        return 2048
    }
}
