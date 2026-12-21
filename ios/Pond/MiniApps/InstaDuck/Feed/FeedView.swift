import InstaDuckCore
import PondCore
import SwiftUI

/// The home tab: stories on top, then the feed.
struct FeedView: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(Router.self) private var router
    @State private var headerHidden = false

    private static let headerHeight: CGFloat = 44
    private static let topID = "feed.top"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    // The tray draws nothing when there are no stories, and an id on nothing is
                    // no place to scroll to. The stack around it is always there.
                    VStack(spacing: 0) {
                        StoriesTray()
                    }
                    .id(Self.topID)
                    rows
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: Self.headerHeight)
            }
            .refreshable {
                await model.refresh()
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { old, new in
                updateHeader(from: old, to: new)
            }
            .onChange(of: model.feedGeneration) {
                headerHidden = false
                proxy.scrollTo(Self.topID, anchor: .top)
            }
            .onChange(of: router.scrollToTop[.home]) {
                headerHidden = false
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
            }
        }
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                FeedHeader()
                    .frame(height: Self.headerHeight)
                    .background(Color(.systemBackground))
                    .offset(y: headerHidden ? -Self.headerHeight : 0)
                    .opacity(headerHidden ? 0 : 1)
                    .allowsHitTesting(!headerHidden)
                    .accessibilityHidden(headerHidden)
                // The status bar keeps a solid backing: the header leaves behind it, and
                // posts never scroll through the clock.
                Color.clear
                    .frame(height: 0)
                    .background { Color(.systemBackground).ignoresSafeArea(edges: .top) }
            }
        }
        .overlay(alignment: .top) {
            if model.hasNewPhotos {
                newPhotosPill
                    .padding(.top, Self.headerHeight + 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: model.hasNewPhotos)
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed")
    }

    @ViewBuilder private var rows: some View {
        if model.feed.isEmpty {
            if model.needsAlbum {
                // The space has no album yet: nothing to wait for and nothing that failed.
                // Near the top, not centred as the other empty states are: its field has to
                // stay above the keyboard, and at large text sizes it is taller than the screen.
                LinkAlbumView()
                    .padding(.top, 40)
            } else if model.isLoadingLibrary {
                ForEach(0..<3, id: \.self) { _ in PostSkeleton() }
            } else {
                EmptyFeedView(message: model.libraryError)
                    .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
            }
        } else {
            let feed = model.feed
            ForEach(Array(feed.enumerated()), id: \.element.id) { index, entry in
                switch entry {
                case .post(let post):
                    PostCell(post: post)
                        .modifier(CountsAsSeen(post: post))
                        .modifier(WarmsWhatFollows { photosToWarm(from: index, in: feed) })
                case .caughtUp:
                    CaughtUpView()
                }
            }
        }
    }

    private var newPhotosPill: some View {
        Button {
            Haptics.tap()
            model.showNewPhotos()
        } label: {
            Label("New photos", systemImage: "arrow.up")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Theme.link, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .accessibilityIdentifier("feed.newPhotos")
    }

    /// Hides the header while reading down and brings it back on the way up, or near the top.
    private func updateHeader(from old: CGFloat, to new: CGFloat) {
        let delta = new - old
        let hide: Bool
        if new < 60 {
            hide = false
        } else if delta > 4 {
            hide = true
        } else if delta < -4 {
            hide = false
        } else {
            return
        }
        guard hide != headerHidden else { return }
        withAnimation(.easeOut(duration: 0.22)) { headerHidden = hide }
    }

    /// The lead photos of the post at `index` and of the few that follow it. The post's own are
    /// in the list so that its second photo stays wanted while it is on screen, after the post
    /// above has scrolled away and given it up.
    private func photosToWarm(from index: Int, in feed: [FeedEntry]) -> [(Photo, PhotoImage.Size)] {
        let entries = feed.dropFirst(index).prefix(4)
        return entries.flatMap { entry -> [(Photo, PhotoImage.Size)] in
            guard case .post(let post) = entry else { return [] }
            let aspect = MediaCarousel.frameAspect(for: post.photos[0])
            return post.photos.prefix(2).map { ($0, PhotoImage.size(for: $0, filling: aspect)) }
        }
    }
}

/// While a post is in the list's window, loads the photos the reader is about to reach; when it
/// leaves, stops the ones that have not arrived. A fling past a hundred posts then downloads
/// what is near where it stopped, not two photos for every post on the way.
private struct WarmsWhatFollows: ViewModifier {
    let photos: () -> [(Photo, PhotoImage.Size)]
    /// What was asked for on appearing. The feed can be dealt again in the meantime, so the
    /// list is kept rather than worked out a second time when it has to be handed back.
    @State private var asked: [(Photo, PhotoImage.Size)] = []

    func body(content: Content) -> some View {
        content
            .onAppear {
                let wanted = photos()
                PhotoPrefetcher.prefetch(wanted)
                // Appearing twice in a row must not leave the first request standing.
                PhotoPrefetcher.cancelPrefetch(asked)
                asked = wanted
            }
            .onDisappear {
                PhotoPrefetcher.cancelPrefetch(asked)
                asked = []
            }
    }
}

/// Counts a post as seen once it has stayed mostly on screen for a second. Flicking past a
/// post on the way to another one is not looking at it.
private struct CountsAsSeen: ViewModifier {
    let post: Post
    @Environment(InstaDuckModel.self) private var model
    @State private var dwell: Task<Void, Never>? = nil

    func body(content: Content) -> some View {
        content
            .onScrollVisibilityChange(threshold: 0.6) { visible in
                dwell?.cancel()
                dwell = nil
                guard visible else { return }
                let model = self.model
                let post = self.post
                dwell = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    model.recordImpression(of: post)
                }
            }
            .onDisappear {
                dwell?.cancel()
                dwell = nil
            }
    }
}

/// The wordmark, which doubles as the feed-order menu, and the way into Activity.
private struct FeedHeader: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                Picker("Feed order", selection: Binding(get: { model.feedMode }, set: { model.setFeedMode($0) })) {
                    Label("For you", systemImage: "sparkles").tag(FeedMode.forYou)
                    Label("Latest", systemImage: "arrow.down.to.line").tag(FeedMode.latest)
                    Label("From the start", systemImage: "arrow.up.to.line").tag(FeedMode.oldest)
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    title
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("feed.modeMenu")
            .accessibilityLabel("InstaDuck, feed order")
            Spacer()
            Button {
                router.push(.activity)
            } label: {
                Image(systemName: "heart")
                    .font(.system(size: 23))
                    .overlay(alignment: .topTrailing) {
                        if model.unreadActivityCount > 0 {
                            Circle()
                                .fill(Theme.like)
                                .frame(width: 9, height: 9)
                                .overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5) }
                                .offset(x: 3, y: -2)
                                .accessibilityIdentifier("feed.activityDot")
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainPressStyle())
            .accessibilityLabel("Activity")
            .accessibilityIdentifier("feed.activity")
            PondButton()
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
    }

    /// The bar keeps its height, so its titles grow only as far as still fits in it. The
    /// wordmark is a logo and stays as drawn.
    @ViewBuilder private var title: some View {
        switch model.feedMode {
        case .forYou: Text("InstaDuck").font(Theme.wordmark(33))
        case .latest: Text("Latest").scaledFont(size: 22, weight: .bold, upTo: .xxxLarge)
        case .oldest: Text("From the start").scaledFont(size: 22, weight: .bold, upTo: .xxxLarge)
        }
    }
}

/// The divider between today's picks and everything else.
private struct CaughtUpView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 56, weight: .ultraLight))
                .foregroundStyle(Theme.sunrise)
            Text("You're all caught up")
                .scaledFont(size: 19, weight: .semibold)
            Text("That's today's mix. Keep scrolling for more of your memories.")
                .scaledFont(size: 14)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) { Theme.hairline.frame(height: 0.5) }
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 0.5) }
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("feed.caughtUp")
    }
}

private struct EmptyFeedView: View {
    let message: String?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: message == nil ? "photo.on.rectangle.angled" : "wifi.exclamationmark")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.secondary)
            Text(message == nil ? "No photos yet" : "Couldn't load your photos")
                .scaledFont(size: 19, weight: .semibold)
            Text(message ?? "Add photos to your shared album and pull down to refresh.")
                .scaledFont(size: 14)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("feed.empty")
    }
}

/// Stands in for a post while the first manifest loads.
private struct PostSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(Theme.placeholder).frame(width: 32, height: 32)
                RoundedRectangle(cornerRadius: 4).fill(Theme.placeholder).frame(width: 120, height: 11)
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            Theme.placeholder.aspectRatio(4.0 / 5.0, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4).fill(Theme.placeholder).frame(width: 180, height: 11).padding(14)
        }
        .accessibilityHidden(true)
    }
}
