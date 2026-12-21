import Foundation
import InstaDuckCore
import PondCore
import SwiftUI
@testable import Pond

/// One pond and one router for one picture, built on the demo couple the way the app builds
/// its own (`Registry`). Nothing here reaches the network: every answer comes from the demo
/// server in memory, or from `DemoVariant` standing in front of it.
@MainActor
final class SnapshotWorld {
    /// Where the app is when the picture's preparation begins.
    enum Start {
        /// Signed in as Juno with the demo library loaded. What most pictures want.
        case signedIn
        /// Before `start()` has been called: the launch screen.
        case launching
        /// The build's space cannot be looked up and nothing is on the phone yet.
        case unreachable
        /// No space on the phone and none built in.
        case welcome
        /// The invite the build came with is refused by the server.
        case inviteStoppedWorking
        /// "Who's holding this phone?"
        case choosingMember
        /// Signed in to a space whose album has no photos.
        case emptyLibrary
        /// Signed in to a space that has no album yet, as every new space is.
        case noAlbum
        /// Signed in, and the first photo list has not arrived yet.
        case loadingLibrary
        /// Signed in, and the first photo list could not be fetched.
        case libraryFailed
    }

    /// Which mini app is on screen, and the models of whoever holds the phone.
    let shell: ShellModel
    /// The space, who is signed in, and which of the shell's screens is up.
    let space: SpaceModel
    /// What `RootView` shows for each mini app.
    let miniApps: [MiniAppUI]
    /// Where the photo feed's screens are. The feed's root view is given this one.
    let router: Router
    /// The demo server the models talk to. Writing to it is what the other phone would do.
    let server: any APIClient
    /// Where the synced records are kept. Changing it is what the real server would do.
    let records: InMemoryRecordsServer
    private let feed: MiniAppDescriptor<InstaDuckModel>
    /// What `show()` puts on screen, and how. The case sets both before its closure runs.
    var screen = AnyView(EmptyView())
    var options = SnapshotOptions()
    /// Brings up the view a case presents over the screen. The case flips it once the screen
    /// is up.
    let curtain = PresentationSwitch()
    /// Carries `scroll(toRow:)` to the list on screen.
    let rows = RowRequest()
    /// The window the view is in, once it is on screen.
    private var stage: SnapshotStage?
    private var starting: Task<Void, Never>?
    /// Where this world's model keeps its files. Removed when the world closes.
    private let folder: URL

    init(_ start: Start) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-\(UUID().uuidString)", isDirectory: true)
        folder = directory
        let signedIn: Bool
        switch start {
        case .signedIn, .launching, .emptyLibrary, .noAlbum, .loadingLibrary, .libraryFailed: signedIn = true
        case .unreachable, .welcome, .inviteStoppedWorking, .choosingMember: signedIn = false
        }
        let demo = DemoAPIClient(now: Date())
        server = demo
        // What answers the space's and the feed's requests: the demo server, or a stand-in.
        let answering: any APIClient
        switch start {
        case .signedIn, .launching, .choosingMember, .welcome:
            answering = demo
        case .unreachable:
            answering = DemoVariant(server: demo, behaviour: .refuses(.transport("offline")))
        case .inviteStoppedWorking:
            answering = DemoVariant(server: demo, behaviour: .refuses(.unauthorized))
        case .emptyLibrary:
            answering = DemoVariant(server: demo, behaviour: .emptyLibrary)
        case .noAlbum:
            answering = DemoVariant(server: demo, behaviour: .noAlbum)
        case .loadingLibrary:
            answering = DemoVariant(server: demo, behaviour: .libraryNeverArrives)
        case .libraryFailed:
            answering = DemoVariant(server: demo, behaviour: .libraryFails)
        }
        let records = InMemoryRecordsServer(now: { Date() })
        self.records = records
        var pond = DemoPond(store: Store(directory: directory), signedIn: signedIn, server: answering, records: records)
        if case .welcome = start {
            pond.environment.builtInInvite = nil
        }
        let router = Router()
        let registry = Registry(demo: pond, router: router)
        let space = registry.shell.space
        self.router = router
        shell = registry.shell
        self.space = space
        miniApps = registry.miniApps
        feed = pond.instaDuck

        switch start {
        case .launching:
            break
        case .loadingLibrary:
            // `start()` returns when the photo list has arrived, which here is never.
            starting = Task { await space.start() }
            for _ in 0..<100 where space.phase != .ready {
                try await Task.sleep(for: .milliseconds(50))
            }
        default:
            await space.start()
        }
    }

    /// The photo feed's model for whoever holds the phone. Throws while nobody does: on the
    /// launch screen, the welcome screen and "who's holding this phone?".
    var model: InstaDuckModel {
        get throws {
            guard let model = shell.model(for: feed) else { throw SnapshotError.missing("signed-in member") }
            return model
        }
    }

    /// Takes the window down, lets go of what the world started and removes its files.
    func close() {
        starting?.cancel()
        starting = nil
        stage?.close()
        stage = nil
        // After the window, so that no view is left to make a model write again.
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Things from the demo that cases point at

    /// The post that holds the newest photo. The demo's partner has commented on it.
    func newestPost() throws -> Post {
        let model = try self.model
        guard let photo = model.library.photos.last, let post = model.post(containing: photo.key) else {
            throw SnapshotError.missing("photos")
        }
        return post
    }

    /// A post somebody wrote a caption for.
    func postWithWrittenCaption() throws -> Post {
        let model = try self.model
        let written = model.library.timeline.last { post in
            model.social.caption(for: post.photos.map(\.key)) != nil
        }
        guard let written else { throw SnapshotError.missing("post with a written caption") }
        return written
    }

    /// A post nobody wrote a caption for.
    func postWithoutWrittenCaption() throws -> Post {
        let model = try self.model
        let bare = model.library.timeline.last { post in
            model.social.caption(for: post.photos.map(\.key)) == nil
        }
        guard let bare else { throw SnapshotError.missing("post without a written caption") }
        return bare
    }

    /// A post nobody has commented on.
    func postWithoutComments() throws -> Post {
        let model = try self.model
        let quiet = model.library.timeline.last { post in
            model.social.comments(for: post.photos.map(\.key)).isEmpty
        }
        guard let quiet else { throw SnapshotError.missing("post without comments") }
        return quiet
    }

    /// The place with the most photos.
    func topPlace() throws -> PlaceSummary {
        guard let place = try model.library.places.first else { throw SnapshotError.missing("places") }
        return place
    }

    /// The latest trip.
    func latestTrip() throws -> Trip {
        guard let trip = try model.library.trips.last else { throw SnapshotError.missing("trips") }
        return trip
    }

    /// What the router shows when a post's comment button is tapped.
    func commentsTarget(for post: Post) throws -> CommentsTarget {
        router.openComments(for: post)
        defer { router.comments = nil }
        guard let target = router.comments else { throw SnapshotError.missing("comments target") }
        return target
    }

    /// What the router shows when a story circle is tapped.
    func storyPresentation(_ reel: StoryReel, among reels: [StoryReel]) throws -> StoryPresentation {
        router.play(reel, among: reels)
        defer { router.story = nil }
        guard let presentation = router.story else { throw SnapshotError.missing("story") }
        return presentation
    }

    // MARK: Moving around, as the app's own buttons do

    func open(_ tab: AppTab) {
        router.tab = tab
    }

    /// Opens `tab` and pushes `route` on its stack.
    func push(_ route: Route, on tab: AppTab) {
        router.tab = tab
        router.push(route)
    }

    // MARK: On screen

    /// Puts the view on screen and waits for it to settle. Until then nothing is drawn, so
    /// what a case sets before this is what the first frame shows. The steps below call it
    /// themselves; a case calls it when the app has to be on screen before something happens.
    @discardableResult
    func show() async throws -> SnapshotStage {
        if let stage { return stage }
        let stage = try await SnapshotRenderer.mount(screen, options: options)
        self.stage = stage
        return stage
    }

    /// A pause between two steps, for the screen to follow the first.
    func pause(_ duration: Duration = .milliseconds(600)) async throws {
        try await Task.sleep(for: duration)
    }

    /// Puts the cursor in the first text field on screen.
    func focusTextField() async throws {
        try await show().focusTextField()
        try await pause()
    }

    /// Types into the first text field on screen.
    func type(_ text: String) async throws {
        try await show().type(text)
        try await pause()
    }

    /// Scrolls the main list down by `points`.
    func scroll(by points: CGFloat) async throws {
        try await show().scroll(by: points)
        try await pause()
    }

    /// Scrolls the main list to its end.
    func scrollToBottom() async throws {
        try await show().scrollToBottom()
        try await pause()
    }

    /// Scrolls the list on screen until the row with this id is at `anchor`. The id is the one
    /// the app's `ForEach` gives the row. Throws when the list did not move: no row has the
    /// id, or the row was already there.
    func scroll(toRow id: String, anchor: UnitPoint = .center) async throws {
        let stage = try await show()
        let before = try stage.scrolledDistance()
        rows.ask(for: id, anchor: anchor)
        try await pause()
        guard try stage.scrolledDistance() != before else { throw SnapshotError.rowNotReached(id) }
    }
}

/// Whether the view a case presents over the screen is up.
@MainActor
@Observable
final class PresentationSwitch {
    var isUp = false
}

/// The row a case wants on screen. The harness's `ScrollViewReader` acts on each new request.
@MainActor
@Observable
final class RowRequest {
    private(set) var row: String?
    private(set) var anchor: UnitPoint = .center
    private(set) var count = 0

    func ask(for row: String, anchor: UnitPoint) {
        self.row = row
        self.anchor = anchor
        count += 1
    }
}

/// The demo server with one thing changed, for the states the demo couple never reaches.
struct DemoVariant: APIClient {
    enum Behaviour: Sendable {
        /// The album is there and has no photos in it.
        case emptyLibrary
        /// The space has no album: the photo list arrives and names none.
        case noAlbum
        /// The photo list is asked for and no answer comes.
        case libraryNeverArrives
        /// The photo list cannot be fetched; everything else answers.
        case libraryFails
        /// Every request fails with this error.
        case refuses(APIError)
    }

    let server: any APIClient
    let behaviour: Behaviour

    private func pass() throws {
        if case .refuses(let error) = behaviour { throw error }
    }

    func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch {
        switch behaviour {
        case .emptyLibrary:
            let empty = Manifest(
                version: "demo-empty", generatedAt: Date(),
                albums: [Manifest.Album(id: "demo-album", title: "Juno & Miles", count: 0)], photos: []
            )
            return .manifest(empty, etag: "\"demo-empty\"")
        case .noAlbum:
            let none = Manifest(version: "demo-no-album", generatedAt: Date(), albums: [], photos: [])
            return .manifest(none, etag: "\"demo-no-album\"")
        case .libraryNeverArrives:
            try await Task.sleep(for: .seconds(3600))
            throw APIError.transport("no answer")
        case .libraryFails:
            throw APIError.transport("offline")
        case .refuses(let error):
            throw error
        }
    }

    func refreshManifest() async throws -> String {
        try pass()
        return try await server.refreshManifest()
    }

    func social(since cursor: Int) async throws -> SocialDelta {
        try pass()
        return try await server.social(since: cursor)
    }

    func setLike(photo: PhotoKey, on: Bool) async throws {
        try pass()
        try await server.setLike(photo: photo, on: on)
    }

    func setSave(photo: PhotoKey, on: Bool) async throws {
        try pass()
        try await server.setSave(photo: photo, on: on)
    }

    func putComment(_ comment: Comment) async throws {
        try pass()
        try await server.putComment(comment)
    }

    func deleteComment(id: Comment.ID) async throws {
        try pass()
        try await server.deleteComment(id: id)
    }

    func setCommentLike(comment: Comment.ID, on: Bool) async throws {
        try pass()
        try await server.setCommentLike(comment: comment, on: on)
    }

    func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws {
        try pass()
        try await server.setCaption(photo: photo, text: text, age: age)
    }

    func addAlbum(url: String) async throws {
        try pass()
        try await server.addAlbum(url: url)
    }

    func removeAlbum(id: String) async throws {
        try pass()
        try await server.removeAlbum(id: id)
    }

    func space() async throws -> Space {
        try pass()
        return try await server.space()
    }

    func updateSpace(_ patch: SpacePatch) async throws {
        try pass()
        try await server.updateSpace(patch)
    }

    func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws {
        try pass()
        try await server.updateMember(id, patch)
    }

    func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace {
        try pass()
        return try await server.createSpace(draft)
    }
}
