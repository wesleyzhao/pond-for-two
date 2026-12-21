import Foundation
import PondCore

/// Result of asking for the manifest with the ETag of the copy already on disk.
public enum ManifestFetch: Hashable, Sendable {
    /// The cached copy is still current.
    case notModified
    /// A new manifest, with the ETag to send next time.
    case manifest(Manifest, etag: String)
}

/// The backend as the photo feed uses it, one method per endpoint in docs/ARCHITECTURE.md, on
/// top of the space's own endpoints in `SpaceAPI`. Every write is idempotent, so repeating a
/// call whose outcome is unknown is always safe. Implementations never retry.
public protocol APIClient: SpaceAPI {
    func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch
    /// Forces a re-scrape of the albums and returns the new manifest version.
    func refreshManifest() async throws -> String

    func social(since cursor: Int) async throws -> SocialDelta
    func setLike(photo: PhotoKey, on: Bool) async throws
    func setSave(photo: PhotoKey, on: Bool) async throws
    func putComment(_ comment: Comment) async throws
    func deleteComment(id: Comment.ID) async throws
    func setCommentLike(comment: Comment.ID, on: Bool) async throws
    /// `age` is how long ago the member wrote the caption, in seconds. The server refuses one
    /// that is older than the caption the other member has put there since.
    func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws

    func addAlbum(url: String) async throws
    /// Takes an album out of the space. Likes and comments stay: they belong to the photos.
    func removeAlbum(id: String) async throws
}

extension APIClient {
    /// A caption written just now.
    public func setCaption(photo: PhotoKey, text: String) async throws {
        try await setCaption(photo: photo, text: text, age: 0)
    }

    /// Sends one outbox action to the endpoint that implements it. `age` is how long ago the
    /// member did it, in seconds.
    public func send(_ action: PendingMutation.Action, age: TimeInterval = 0) async throws {
        switch action {
        case .setLike(let photo, let on): try await setLike(photo: photo, on: on)
        case .setSave(let photo, let on): try await setSave(photo: photo, on: on)
        case .putComment(let comment): try await putComment(comment)
        case .deleteComment(let id): try await deleteComment(id: id)
        case .setCommentLike(let comment, let on): try await setCommentLike(comment: comment, on: on)
        case .setCaption(let photo, let text): try await setCaption(photo: photo, text: text, age: age)
        }
    }
}
