import InstaDuckCore
import Nuke
import NukeUI
import PondCore
import SwiftUI

/// Renders one photo, filling whatever frame it is given (the caller sets the frame and clips).
struct PhotoImage: View {
    enum Size: Hashable {
        /// The whole photo at screen width, for frames that match its aspect ratio.
        case full
        /// Cropped to an aspect ratio (width / height) with faces kept in frame, `points` wide.
        case cropped(points: CGFloat, aspect: CGFloat)
    }

    let photo: Photo
    var size: Size = .full
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let demo = DemoPhoto(photo: photo) {
            DemoPhotoView(demo: demo)
        } else {
            LazyImage(
                request: PhotoImage.request(for: photo, size: size, scale: displayScale),
                transaction: Transaction(animation: .easeOut(duration: 0.18))
            ) { state in
                if let image = state.image {
                    image.resizable().scaledToFill()
                } else {
                    Theme.placeholder
                }
            }
        }
    }

    /// The request for a photo at a size. The cache is keyed by the photo rather than its URL,
    /// so a re-scrape that hands out new URLs does not throw away what is already on disk.
    static func request(for photo: Photo, size: Size, scale: CGFloat) -> ImageRequest? {
        // A view that has not been given its size yet can be zero points wide, which makes its
        // aspect ratio zero or NaN. Converting such a number to Int traps, so the sizes are
        // worked out by the core, which answers "no rendition" for them: nothing is loaded.
        let rendition: ImageURL.Rendition?
        switch size {
        case .full:
            rendition = ImageURL.fit(points: Double(screenWidth), scale: Double(scale))
        case .cropped(let points, let aspect):
            rendition = ImageURL.crop(points: Double(points), aspect: Double(aspect), scale: Double(scale))
        }
        guard let rendition, let url = ImageURL.url(for: photo, rendition) else { return nil }
        let variant = url.absoluteString.split(separator: "=").last.map(String.init) ?? ""
        return ImageRequest(url: url, userInfo: [.imageIdKey: "\(photo.key.rawValue)|\(variant)"])
    }

    /// The size that fills a frame of `aspect` with this photo: the plain photo when the shapes
    /// already agree, a face-aware crop when they do not.
    static func size(for photo: Photo, filling aspect: CGFloat, points: CGFloat = screenWidth) -> Size {
        abs(CGFloat(photo.aspectRatio) - aspect) < 0.02 ? .full : .cropped(points: points, aspect: aspect)
    }

    static var screenWidth: CGFloat { UIScreen.main.bounds.width }

    static func configurePipeline() {
        ImagePipeline.shared = ImagePipeline(configuration: .withDataCache(
            name: "com.wesleyzhao.pond.images",
            sizeLimit: 1024 * 1024 * 1024
        ))
    }
}

/// Warms the cache for photos that are about to be shown.
@MainActor
enum PhotoPrefetcher {
    private static let prefetcher = ImagePrefetcher()
    /// How many `prefetch` calls still want each rendition, by its name in the cache.
    /// Neighbouring feed cells ask for overlapping photos, and one of them scrolling away must
    /// not cancel what the others are still waiting for.
    private static var wanted: [String: Int] = [:]

    /// Starts loading these renditions in the background. Whoever stops needing them before they
    /// are shown hands the same list to `cancelPrefetch`.
    static func prefetch(_ photos: [(Photo, PhotoImage.Size)]) {
        let queued = imageRequests(for: photos)
        for request in queued {
            wanted[cacheName(of: request), default: 0] += 1
        }
        prefetcher.startPrefetching(with: queued)
    }

    /// Takes back one `prefetch` of the same list. A rendition nobody else has asked for stops
    /// loading if it has not finished, so a fast scroll does not download every photo it passed.
    /// A photo that is on screen keeps loading: that load belongs to its view.
    static func cancelPrefetch(_ photos: [(Photo, PhotoImage.Size)]) {
        var dropped: [ImageRequest] = []
        for request in imageRequests(for: photos) {
            let name = cacheName(of: request)
            let remaining = (wanted[name] ?? 1) - 1
            if remaining > 0 {
                wanted[name] = remaining
            } else {
                wanted[name] = nil
                dropped.append(request)
            }
        }
        prefetcher.stopPrefetching(with: dropped)
    }

    /// Waits until these renditions are loaded or have failed; false when any could not be
    /// fetched. It asks for exactly what `PhotoImage` shows, so the two share one download.
    static func load(_ photos: [(Photo, PhotoImage.Size)]) async -> Bool {
        let scale = UIScreen.main.scale
        var complete = true
        for (photo, size) in photos where DemoPhoto(photo: photo) == nil {
            guard let request = PhotoImage.request(for: photo, size: size, scale: scale) else {
                complete = false
                continue
            }
            do {
                _ = try await ImagePipeline.shared.image(for: request)
            } catch {
                complete = false
            }
        }
        return complete
    }

    /// Demo photos are drawn, not downloaded, so they have no request.
    private static func imageRequests(for photos: [(Photo, PhotoImage.Size)]) -> [ImageRequest] {
        let scale = UIScreen.main.scale
        return photos.compactMap { photo, size in
            DemoPhoto(photo: photo) == nil ? PhotoImage.request(for: photo, size: size, scale: scale) : nil
        }
    }

    /// The name `PhotoImage.request` files a rendition under.
    private static func cacheName(of request: ImageRequest) -> String {
        request.userInfo[.imageIdKey] as? String ?? request.url?.absoluteString ?? ""
    }
}

/// A frame with a fixed aspect ratio whose content is aspect-filled and clipped.
/// Using an overlay keeps the image from pushing the layout wider than its container.
struct AspectFill<Content: View>: View {
    let aspect: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { content }
            .clipped()
            .contentShape(Rectangle())
    }
}
