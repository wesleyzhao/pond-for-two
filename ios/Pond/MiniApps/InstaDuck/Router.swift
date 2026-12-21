import InstaDuckCore
import PondCore
import SwiftUI

enum AppTab: Hashable, CaseIterable {
    case home, search, places, profile
}

/// A set of posts that a grid or a scrolling list can show.
enum PostSource: Hashable {
    case everything
    case place(String)
    case searchResult(SearchResult)
    case trip(Trip)
    case saved
    case liked
}

/// Where a pushed screen goes. Every tab's stack understands every route.
enum Route: Hashable {
    /// A titled grid of a source's posts.
    case collection(PostSource)
    /// A source's posts as a scrolling list, opened at the post holding `start`.
    case posts(PostSource, start: PhotoKey)
    case activity
    case settings
}

/// Which comment thread a sheet shows.
struct CommentsTarget: Identifiable, Hashable {
    /// The post's photos; comments on any of them are listed.
    let photos: [PhotoKey]
    /// The photo a new comment attaches to.
    let photo: PhotoKey
    var focusInput = false
    var id: PhotoKey { photo }
}

/// Which reels the story viewer plays, and where it starts.
struct StoryPresentation: Identifiable, Hashable {
    let reels: [StoryReel]
    let start: StoryReel.ID
    var id: String { start }
}

/// Navigation state shared by every screen: the selected tab, each tab's stack, and the
/// sheets that sit above the tabs.
@MainActor
@Observable
final class Router {
    var tab: AppTab = .home
    var paths: [AppTab: [Route]] = [:]
    var comments: CommentsTarget?
    var story: StoryPresentation?
    /// Bumped when the selected tab is tapped again while at its root: scroll to the top.
    private(set) var scrollToTop: [AppTab: Int] = [:]

    /// Back to a fresh Home tab, for when the member switches or the space is left. The shell
    /// asks for it through the feed's `MiniAppUI`.
    func reset() {
        tab = .home
        paths = [:]
        comments = nil
        story = nil
    }

    func select(_ tab: AppTab) {
        if self.tab != tab {
            self.tab = tab
        } else if !(paths[tab] ?? []).isEmpty {
            paths[tab] = []
        } else {
            scrollToTop[tab, default: 0] += 1
        }
    }

    func push(_ route: Route) {
        paths[tab, default: []].append(route)
    }

    func path(for tab: AppTab) -> Binding<[Route]> {
        Binding(
            get: { self.paths[tab] ?? [] },
            set: { self.paths[tab] = $0 }
        )
    }

    func openComments(for post: Post, on photo: PhotoKey? = nil, focusInput: Bool = false) {
        comments = CommentsTarget(
            photos: post.photos.map(\.key), photo: photo ?? post.photos[0].key, focusInput: focusInput
        )
    }

    func play(_ reel: StoryReel, among reels: [StoryReel]) {
        story = StoryPresentation(reels: reels, start: reel.id)
    }
}
