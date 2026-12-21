import InstaDuckCore
import PondCore
import SwiftUI

/// A source's posts as a scrolling list, opened at the post that holds the tapped photo.
struct PostListView: View {
    let source: PostSource
    let start: PhotoKey
    @Environment(InstaDuckModel.self) private var model
    /// The posts as they were when the list opened. Unliking a post in Likes (or unsaving one in
    /// Saved) must not pull it out from under the reader, so the list stops following the model.
    @State private var opened: [Post]? = nil

    var body: some View {
        let posts = opened ?? currentPosts
        ScrollViewReader { proxy in
            ScrollView {
                if posts.isEmpty {
                    empty
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
                } else {
                    LazyVStack(spacing: 0) {
                        // No explicit `.id`: the reader finds rows that are not built yet
                        // through the identity `ForEach` gives them.
                        ForEach(posts) { post in
                            PostCell(post: post, opening: holdsStart(post) ? start : nil)
                        }
                    }
                }
            }
            .onAppear {
                // Coming back from a pushed screen appears again; only the first time jumps.
                guard opened == nil, !posts.isEmpty else { return }
                opened = posts
                guard let target = posts.first(where: { holdsStart($0) })?.id else { return }
                proxy.scrollTo(target, anchor: .top)
                // Nothing above the target has been measured yet, so the first jump can land on
                // an estimate. Asking again once the first layout is done settles on the post.
                Task { @MainActor in
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .navigationTitle("Posts")
        .navigationBarTitleDisplayMode(.inline)
        // A container of its own, as on the feed, so the cells keep their identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("postlist")
    }

    /// Each post once, in the order its first tile appears in the grid.
    private var currentPosts: [Post] {
        var seen = Set<Post.ID>()
        return source.tiles(in: model).compactMap { tile in
            seen.insert(tile.post.id).inserted ? tile.post : nil
        }
    }

    private func holdsStart(_ post: Post) -> Bool {
        post.photos.contains { $0.key == start }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.secondary)
            Text("Nothing here yet")
                .scaledFont(size: 19, weight: .semibold)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("postlist.empty")
    }
}
