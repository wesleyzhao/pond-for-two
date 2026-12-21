import Combine
import InstaDuckCore
import PondCore
import SwiftUI

/// The four tabs under a custom tab bar, plus the sheets that sit above all of them.
struct MainTabView: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @Environment(Router.self) private var router
    /// Tabs are built the first time they are opened and then kept, so each keeps its scroll position.
    @State private var loaded: Set<AppTab> = [.home]
    @State private var keyboardVisible = false

    var body: some View {
        @Bindable var router = router
        ZStack {
            ForEach(AppTab.allCases, id: \.self) { tab in
                if loaded.contains(tab) {
                    TabRoot(tab: tab)
                        .opacity(router.tab == tab ? 1 : 0)
                        .allowsHitTesting(router.tab == tab)
                        .accessibilityHidden(router.tab != tab)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !keyboardVisible {
                TabBar()
            }
        }
        .onChange(of: router.tab, initial: true) { _, tab in
            loaded.insert(tab)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .sheet(item: $router.comments) { target in
            CommentsSheet(target: target)
                .feedModels(model, spaceModel, router)
        }
        .fullScreenCover(item: $router.story) { presentation in
            StoryViewer(presentation: presentation)
                .feedModels(model, spaceModel, router)
        }
    }
}

/// One tab's navigation stack.
private struct TabRoot: View {
    let tab: AppTab
    @Environment(Router.self) private var router

    var body: some View {
        NavigationStack(path: router.path(for: tab)) {
            root.navigationDestination(for: Route.self) { route in
                switch route {
                case .collection(let source): CollectionView(source: source)
                case .posts(let source, let start): PostListView(source: source, start: start)
                case .activity: ActivityView()
                case .settings: SettingsView()
                }
            }
        }
    }

    @ViewBuilder private var root: some View {
        switch tab {
        case .home: FeedView()
        case .search: SearchView()
        case .places: PlacesView()
        case .profile: ProfileView()
        }
    }
}

private struct TabBar: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 0) {
            item(.home, "Home") { selected in
                Image(systemName: selected ? "house.fill" : "house")
            }
            item(.search, "Search") { selected in
                Image(systemName: "magnifyingglass").fontWeight(selected ? .heavy : .regular)
            }
            item(.places, "Places") { selected in
                Image(systemName: selected ? "map.fill" : "map")
            }
            item(.profile, "Profile") { selected in
                AvatarView(
                    photo: spaceModel.space?.avatarKey.flatMap(model.library.photo(for:)),
                    initials: Format.initials(spaceModel.space?.name ?? ""), size: 26
                )
                .padding(2)
                .overlay { Circle().strokeBorder(.primary, lineWidth: selected ? 1.5 : 0) }
            }
        }
        .font(.system(size: 22))
        .frame(height: 49)
        .background(alignment: .top) {
            Color(.systemBackground).ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Theme.hairline.frame(height: 0.5)
        }
    }

    private func item<Icon: View>(_ tab: AppTab, _ name: String, @ViewBuilder icon: (Bool) -> Icon) -> some View {
        Button {
            Haptics.soft()
            router.select(tab)
        } label: {
            icon(router.tab == tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel(name)
        .accessibilityIdentifier("tab.\(name.lowercased())")
        .accessibilityAddTraits(router.tab == tab ? .isSelected : [])
    }
}
