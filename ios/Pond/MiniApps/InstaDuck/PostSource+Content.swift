import InstaDuckCore
import PondCore

/// One square in a grid: the photo it shows and the post it opens.
struct PostTile: Identifiable, Hashable {
    let photo: Photo
    let post: Post
    var id: PhotoKey { photo.key }
    var isCarousel: Bool { post.photos.count > 1 }
}

extension PostSource {
    /// `space` is the couple's shared profile, whose handle names the grid of everything.
    func title(in space: Space?) -> String {
        switch self {
        case .everything: return space?.handle ?? "Posts"
        case .place(let name): return name
        case .searchResult(let result): return result.title
        case .trip(let trip): return trip.name
        case .saved: return "Saved"
        case .liked: return "Likes"
        }
    }

    /// The source's own photos. Oldest first, except saved and liked, which keep their own order.
    /// A post shown for a place or a month can also hold photos from outside it; these are not here.
    @MainActor
    func photos(in model: InstaDuckModel) -> [Photo] {
        switch self {
        case .everything: return model.library.photos
        case .place(let name): return model.library.photos(inPlace: name)
        case .searchResult(let result): return model.search.photos(for: result)
        case .trip(let trip): return trip.photos
        case .saved: return model.savedPhotos
        case .liked: return model.likedPhotos
        }
    }

    /// The source's tiles in display order.
    @MainActor
    func tiles(in model: InstaDuckModel) -> [PostTile] {
        let library = model.library
        func covers(_ posts: [Post]) -> [PostTile] {
            posts.map { PostTile(photo: $0.photos[0], post: $0) }
        }
        // One tile per post that holds any of `photos`, oldest first. A post can open with a
        // neighbouring photo from another place or month, so the tile shows the first photo
        // that is one of `photos`, and tapping it opens the post there.
        func posts(holding photos: [Photo]) -> [PostTile] {
            let wanted = Set(photos.map(\.key))
            return library.timelinePosts(containing: photos).map { post in
                let shown = post.photos.first(where: { wanted.contains($0.key) }) ?? post.photos[0]
                return PostTile(photo: shown, post: post)
            }
        }
        func each(_ photos: [Photo]) -> [PostTile] {
            photos.compactMap { photo in
                library.timelinePost(containing: photo.key).map { PostTile(photo: photo, post: $0) }
            }
        }
        switch self {
        case .everything: return covers(model.gridPosts)
        case .place(let name): return posts(holding: library.photos(inPlace: name)).reversed()
        case .searchResult(let result): return posts(holding: model.search.photos(for: result)).reversed()
        case .trip(let trip): return posts(holding: trip.photos)
        case .saved: return each(model.savedPhotos)
        case .liked: return each(model.likedPhotos)
        }
    }
}
