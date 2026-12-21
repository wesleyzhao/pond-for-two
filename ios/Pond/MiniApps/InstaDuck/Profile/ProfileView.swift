import InstaDuckCore
import PondCore
import SwiftUI

/// The profile tab: the couple's shared profile, their trips as highlights, and grids of
/// everything, what was saved and what was liked.
struct ProfileView: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @Environment(Router.self) private var router
    @State private var tab: ProfileTab = .grid
    @State private var editing = false

    private static let headerHeight: CGFloat = 44
    private static let topID = "profile.top"
    private static let maxHighlights = 15

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    summary
                        .id(Self.topID)
                    Section {
                        grid
                    } header: {
                        tabStrip
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                header
            }
            .refreshable {
                // A pull here is about photos, so the albums are read again. The Home feed is
                // left as it was dealt; new photos reach it through its own "New photos" pill.
                await model.fetchUpdates(scanningAlbums: true)
            }
            .onChange(of: router.scrollToTop[.profile]) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(Self.topID, anchor: .top)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $editing) {
            EditProfileView()
                .feedModels(model, spaceModel, router)
        }
        // A container of its own, as on the feed, so the controls keep their identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 0) {
            // The bar keeps its height, so its title grows only as far as still fits in it.
            Text(spaceModel.space?.handle ?? "instaduck")
                .scaledFont(size: 22, weight: .bold, upTo: .xxxLarge)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("profile.handle")
            Spacer(minLength: 8)
            Button {
                router.push(.settings)
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 23))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainPressStyle())
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("profile.settings")
            PondButton()
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: Self.headerHeight)
        .background { Color(.systemBackground).ignoresSafeArea(edges: .top) }
    }

    // MARK: Avatar, numbers, name and buttons

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                AvatarView(
                    photo: spaceModel.space?.avatarKey.flatMap(model.library.photo(for:)),
                    initials: Format.initials(spaceModel.space?.name ?? ""), size: 86
                )
                HStack(spacing: 0) {
                    stat(model.library.stats.postCount, "post")
                    stat(model.library.stats.placeCount, "place")
                    stat(model.library.stats.dayCount, "day")
                }
                .padding(.leading, 12)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            about
                .padding(.horizontal, 16)
                .padding(.top, 10)

            buttons
                .padding(.horizontal, 16)
                .padding(.top, 14)

            highlights
                .padding(.top, 6)
        }
        .padding(.bottom, 6)
    }

    private func stat(_ value: Int, _ noun: String) -> some View {
        VStack(spacing: 2) {
            Text(Format.count(value))
                .scaledFont(size: 17, weight: .semibold)
            Text(value == 1 ? noun : noun + "s")
                .scaledFont(size: 13)
        }
        .lineLimit(1)
        // Three columns share the row: at the larger text sizes a count shrinks to fit
        // before it loses digits to an ellipsis.
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile.stat.\(noun)s")
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(spaceModel.space?.name ?? "")
                .scaledFont(size: 14, weight: .semibold)
            if let bio = spaceModel.space?.bio, !bio.isEmpty {
                Text(bio)
                    .scaledFont(size: 14)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("profile.bio")
            }
            if let anniversary = spaceModel.space?.anniversary {
                Text(together(since: anniversary))
                    .scaledFont(size: 14)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("profile.anniversary")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Together since March 9, 2021 · 2,112 days", counting whole days up to today.
    private func together(since day: DayStamp) -> String {
        let line = "Together since \(day.title)"
        // The anniversary is a Gregorian date, whatever calendar the phone is set to.
        let calendar = Calendar(identifier: .gregorian)
        guard
            let start = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)),
            let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: Date())).day,
            days >= 0
        else { return line }
        return "\(line) · \(Format.count(days)) \(days == 1 ? "day" : "days")"
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button("Edit profile") {
                editing = true
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityIdentifier("profile.edit")

            if let code = spaceModel.inviteCode {
                let invite: String = SpaceModel.inviteMessage(code: code)
                ShareLink(item: invite) {
                    Text("Share invite")
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("profile.share")
            }
        }
    }

    // MARK: Highlights

    @ViewBuilder private var highlights: some View {
        // Trips are stored oldest first; the row leads with the latest.
        let trips = Array(model.library.trips.suffix(Self.maxHighlights).reversed())
        if !trips.isEmpty {
            let dates = Self.startDates(of: trips)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(trips.enumerated()), id: \.element.id) { index, trip in
                        Button {
                            // The viewer swipes on to the neighbouring trips, so it gets them all.
                            let reels = trips.map { StoriesEngine.highlight(for: $0, in: model.library) }
                            router.play(reels[index], among: reels)
                        } label: {
                            VStack(spacing: 2) {
                                AvatarView(photo: trip.cover, size: 64)
                                    .padding(3)
                                    .overlay { Circle().strokeBorder(Color(.separator), lineWidth: 1) }
                                    .padding(.bottom, 3)
                                // The circles keep their width, so these two lines stop
                                // growing while a short name still fits under one.
                                Text(trip.name)
                                    .scaledFont(size: 11.5, upTo: .xxxLarge)
                                    .lineLimit(1)
                                    .frame(width: 72)
                                // Trips are named after where they went, and people go back.
                                Text(dates[index].shown)
                                    .scaledFont(size: 10, upTo: .xxxLarge)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(PlainPressStyle())
                        .accessibilityLabel("\(trip.name), \(dates[index].spoken), highlight")
                        .accessibilityIdentifier("profile.highlight")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
        }
    }

    /// When each trip began, as briefly as still tells the row's trips apart: "Sep 2026", or
    /// "Sep 10, 2026" when another trip of the same name began that month. `spoken` is the same
    /// date written out for VoiceOver.
    private static func startDates(of trips: [Trip]) -> [(shown: String, spoken: String)] {
        let days = trips.map { $0.photos[0].localDay }
        return trips.indices.map { index -> (shown: String, spoken: String) in
            let day = days[index]
            let month = day.monthTitle.prefix(3)
            let sameNameAndMonth = trips.indices.filter { other in
                trips[other].name == trips[index].name
                    && days[other].year == day.year && days[other].month == day.month
            }
            if sameNameAndMonth.count > 1 {
                return (shown: "\(month) \(day.day), \(day.year)", spoken: day.title)
            }
            return (shown: "\(month) \(day.year)", spoken: day.monthTitle)
        }
    }

    // MARK: Tabs and grid

    private var tabStrip: some View {
        HStack(spacing: 0) {
            ForEach(ProfileTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 22))
                        .foregroundStyle(tab == item ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .overlay(alignment: .bottom) {
                            Color.primary
                                .frame(height: 1)
                                .opacity(tab == item ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("profile.tab.\(item.rawValue)")
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .background(alignment: .bottom) { Theme.hairline.frame(height: 0.5) }
        // Opaque, because the grid scrolls underneath while the strip is pinned.
        .background(Color(.systemBackground))
    }

    @ViewBuilder private var grid: some View {
        let source = tab.source
        let tiles = source.tiles(in: model)
        if !tiles.isEmpty {
            PostGrid(tiles: tiles) { tile in
                router.push(.posts(source, start: tile.photo.key))
            }
        } else if tab == .grid, model.isLoadingLibrary {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 72)
        } else {
            VStack(spacing: 14) {
                Image(systemName: tab.emptyIcon)
                    .font(.system(size: 30, weight: .light))
                    .frame(width: 76, height: 76)
                    .overlay { Circle().strokeBorder(Color.primary, lineWidth: 1.5) }
                Text(tab.emptyMessage)
                    .scaledFont(size: 15, weight: .medium)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 56)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("profile.empty")
        }
    }
}

/// The three grids under the profile header.
private enum ProfileTab: String, CaseIterable {
    case grid, saved, liked

    var source: PostSource {
        switch self {
        case .grid: return .everything
        case .saved: return .saved
        case .liked: return .liked
        }
    }

    var icon: String {
        switch self {
        case .grid: return "squareshape.split.3x3"
        case .saved: return "bookmark"
        case .liked: return "heart"
        }
    }

    var label: String {
        switch self {
        case .grid: return "Posts"
        case .saved: return "Saved"
        case .liked: return "Liked"
        }
    }

    var emptyIcon: String {
        switch self {
        case .grid: return "camera"
        case .saved: return "bookmark"
        case .liked: return "heart"
        }
    }

    var emptyMessage: String {
        switch self {
        case .grid: return "No photos yet"
        case .saved: return "Save photos you want to find again"
        case .liked: return "Photos you like will show up here"
        }
    }
}
