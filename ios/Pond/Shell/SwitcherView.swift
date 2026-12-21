import PondCore
import SwiftUI

/// Everything the switcher draws, as plain values. `ShellView` fills it from the shell; a
/// snapshot can fill it by hand and get the same picture from the same views.
struct SwitcherContent {
    struct Person: Identifiable {
        let id: MemberID
        let name: String
        /// The member's picture 32 points wide, from a mini app that has one.
        let picture: AnyView?
    }

    /// One tile: what the shell knows about a mini app and what its views say it looks like.
    struct Tile: Identifiable {
        let tile: ShellTile
        let tint: PondTint
        /// The line under the name: the mini app's news, or its line from PLAN's Names table.
        let glance: String
        /// True for a mini app that is still to come.
        var isComingSoon = false

        var id: MiniAppID { tile.id }
    }

    var people: [Person]
    /// "Juno & Miles"
    var names: String
    /// "Juno and Miles"
    var spokenNames: String
    /// Whole days since the anniversary. Nil: no days line, and nothing in its place.
    var days: Int?
    var tiles: [Tile]
    /// True when the server no longer takes what this build sends.
    var needsUpdate = false
}

/// The hallway between mini apps: who you are, and one tile per mini app that is on.
///
/// It draws the veil, the header and the tiles. The mini app scaled back behind it, and the
/// backdrop behind that, are `ShellView`'s.
struct SwitcherView: View {
    let content: SwitcherContent
    /// Opens the mini app of a tile. The ringed tile's mini app is the one already behind.
    let open: (MiniAppID) -> Void
    let close: () -> Void
    /// Opens Pond settings. Nil until there are any: then there is no gear.
    var openSettings: (() -> Void)?
    @Environment(\.switcherRise) private var rise
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Two columns, as drawn. One at the accessibility text sizes, where half the screen is
    /// too narrow for a name: "InstaDuck" would break in the middle.
    private var columns: Int {
        typeSize.isAccessibilitySize ? 1 : 2
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Below the tiles the mini app shows through, and a tap there goes back to it.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .gesture(swipeDown)
                .accessibilityHidden(true)
                .ignoresSafeArea()
            // With four tiles nothing scrolls. When the tiles do not fit (more of them, or a
            // large text size) they scroll under the header and the veil covers the screen.
            ViewThatFits(in: .vertical) {
                VStack(spacing: 0) {
                    header
                    tiles
                }
                .padding(.bottom, PondVeil.solidBelowTiles + PondVeil.fade)
                // The veil takes no touches, so a tap under the tiles, where it clears,
                // reaches the layer that closes. The header and the tiles keep theirs.
                .background { SwitcherVeil(fades: true).allowsHitTesting(false) }
                .simultaneousGesture(swipeDown)
                VStack(spacing: 0) {
                    // Only the header: over the tiles a drag down scrolls them back up.
                    header.simultaneousGesture(swipeDown)
                    ScrollView {
                        tiles.padding(.bottom, PondSpacing.xl)
                    }
                }
                .background { SwitcherVeil(fades: false) }
            }
        }
        .pondTint(.pond)
        .accessibilityAction(.escape, close)
    }

    /// A swipe down goes back.
    private var swipeDown: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { drag in
            if drag.translation.height > 80, drag.translation.height > abs(drag.translation.width) * 2 {
                close()
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                avatars
                Spacer(minLength: PondSpacing.s)
                if let openSettings {
                    BarAction(systemImage: "gearshape", label: "Pond settings", action: openSettings)
                        .accessibilityIdentifier("pond.settings")
                }
                PondMarkButton(state: .open, action: close)
            }
            .padding(.leading, PondSpacing.l)
            .padding(.trailing, PondMetrics.barTrailing)
            .frame(minHeight: PondMetrics.bar)
            // Read after the tiles: the names and what waits come first.
            .accessibilitySortPriority(1)
            VStack(alignment: .leading, spacing: PondSpacing.hair) {
                Text(content.names)
                    .font(.largeTitle.bold())
                    .foregroundStyle(PondColor.textPrimary)
                if let days = content.days {
                    Text(SwitcherWords.daysLine(days))
                        .font(.subheadline)
                        .foregroundStyle(PondColor.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PondSpacing.l)
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenHeader)
            .accessibilityAddTraits(.isHeader)
            .accessibilitySortPriority(3)
            if content.needsUpdate {
                UpdateCard()
                    .padding(.horizontal, PondSpacing.l)
                    .padding(.top, 18)
                    .accessibilitySortPriority(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A tap between the header's pieces is not a tap "below the tiles".
        .contentShape(Rectangle())
        .offset(y: rise)
    }

    private var spokenHeader: String {
        guard let days = content.days else { return content.spokenNames }
        return "\(content.spokenNames), \(SwitcherWords.daysLine(days))"
    }

    /// The two of you, the second over the first's edge with a ring of the canvas between.
    private var avatars: some View {
        HStack(spacing: -7) {
            ForEach(Array(content.people.enumerated()), id: \.element.id) { index, person in
                AvatarView(initials: Format.initials(person.name), size: 32, picture: person.picture)
                    .padding(index == 0 ? 0 : 2)
                    .background(PondColor.background, in: Circle())
                    // The ring is outside the 32 points, so the overlap is still 7.
                    .padding(index == 0 ? 0 : -2)
                    .zIndex(Double(index))
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Tiles

    private var tiles: some View {
        VStack(spacing: PondSpacing.m) {
            ForEach(rows, id: \.first?.id) { row in
                // Fixed to its own height: both tiles are as tall as the taller one.
                HStack(alignment: .top, spacing: PondSpacing.m) {
                    ForEach(row) { tile in
                        SwitcherTile(tile: tile) {
                            Haptics.soft()
                            open(tile.id)
                        }
                    }
                    if row.count < columns {
                        // A single tile keeps its column's width.
                        Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, PondSpacing.l)
        .padding(.top, 18)
        // Nor is a tap in the gap between two tiles.
        .contentShape(Rectangle())
        .accessibilitySortPriority(2)
        .offset(y: rise)
    }

    /// The tiles row by row, in the couple's order.
    private var rows: [[SwitcherContent.Tile]] {
        stride(from: 0, to: content.tiles.count, by: columns).map { start in
            Array(content.tiles[start..<min(start + columns, content.tiles.count)])
        }
    }
}

/// One mini app in the switcher: its colour, its name, its news, and what waits in it.
struct SwitcherTile: View {
    let tile: SwitcherContent.Tile
    let action: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: PondRadius.tile, style: .continuous)
    }

    /// The words of the chip above the name, if there is one.
    private var note: String? {
        if tile.tile.isCurrent { return "You were here" }
        return tile.isComingSoon ? "Coming soon" : nil
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    Image(systemName: tile.tile.symbol)
                        .font(.system(size: 22))
                        .foregroundStyle(tile.tint.onFill)
                        .frame(width: 40, height: 40)
                        .background(tile.tint.fill, in: Circle())
                    Spacer(minLength: PondSpacing.s)
                    badge
                }
                Spacer(minLength: PondSpacing.m)
                if let note {
                    Chip(note, kind: .onWash)
                        .padding(.bottom, 6)
                }
                Text(tile.tile.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tile.tint.onWash)
                Text(tile.glance)
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textPrimary)
                    .lineLimit(2)
                    .padding(.top, PondSpacing.hair)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 158, maxHeight: .infinity, alignment: .topLeading)
            .background(tile.tint.wash, in: shape)
            .tileShadow()
            .overlay {
                if tile.tile.isCurrent {
                    // A 2-point ring whose inner edge is 3 points outside the tile.
                    RoundedRectangle(cornerRadius: PondRadius.tile + 5, style: .continuous)
                        .strokeBorder(PondColor.textPrimary, lineWidth: 2)
                        .padding(-5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PlainPressStyle())
        // One button, read as one sentence per part.
        .accessibilityLabel(tile.tile.spokenLabel(glance: tile.glance, note: tile.isComingSoon ? "Coming soon" : nil))
        .accessibilityIdentifier("pond.tile.\(tile.id.rawValue)")
    }

    @ViewBuilder private var badge: some View {
        switch tile.tile.badge {
        case .none:
            EmptyView()
        case .dot:
            // Centred where a count's capsule would be, so the two sit in the same place.
            Circle()
                .fill(PondColor.attention)
                .frame(width: 12, height: 12)
                .frame(width: 24, height: 24)
        case .count(let count):
            Text(count, format: .number)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(PondColor.onAttention)
                .padding(.horizontal, 7)
                .frame(minWidth: 24, minHeight: 24)
                .background(PondColor.attention, in: Capsule())
        }
    }
}

/// What the switcher says when the server no longer takes what this build sends. The mini
/// apps still open and show what is on the phone.
struct UpdateCard: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        AskCard(
            systemImage: "arrow.down.circle", title: "Update Pond in TestFlight",
            detail: "This version can no longer send what you do.", kind: .tinted
        ) {
            Button("Open TestFlight") {
                // TestFlight's own address; the web page when the app is not on the phone.
                guard let app = URL(string: "itms-beta://"), let web = URL(string: "https://testflight.apple.com") else { return }
                openURL(app) { accepted in
                    if !accepted { openURL(web) }
                }
            }
        }
    }
}

/// What lies between the switcher and the mini app behind it: the canvas, nearly opaque,
/// over a blur. It runs up under the status bar.
private struct SwitcherVeil: View {
    /// True when the tiles end above the bottom of the screen: the veil stays solid a little
    /// way below them and then clears, so the lower part of the mini app shows through sharp.
    let fades: Bool

    var body: some View {
        if fades {
            // Two pieces and not one masked piece: a mask would have to reach under the
            // status bar with the fill, and a gradient that is stretched there fades too soon.
            VStack(spacing: 0) {
                fill.ignoresSafeArea(edges: [.top, .horizontal])
                fill
                    .frame(height: PondVeil.fade)
                    .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            }
        } else {
            fill.ignoresSafeArea()
        }
    }

    private var fill: some View {
        Rectangle()
            .fill(.regularMaterial)
            .overlay(PondColor.background.opacity(PondVeil.opacity))
    }
}

// MARK: Coming up and going away

private struct SwitcherRiseKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// How far below their place the switcher's header and tiles are drawn: 12 points while
    /// the switcher is coming up or going away, 0 once it is there.
    var switcherRise: CGFloat {
        get { self[SwitcherRiseKey.self] }
        set { self[SwitcherRiseKey.self] = newValue }
    }
}

/// One end of the switcher's transition: everything fades, and the header and the tiles,
/// which read `switcherRise`, also move. The veil does not move, so its top edge never shows.
private struct SwitcherPhase: ViewModifier {
    let isShown: Bool
    let rise: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .environment(\.switcherRise, isShown ? 0 : rise)
    }
}

extension AnyTransition {
    /// How the switcher comes and goes. With Reduce Motion it only fades.
    static func switcher(reduceMotion: Bool) -> AnyTransition {
        .modifier(
            active: SwitcherPhase(isShown: false, rise: reduceMotion ? 0 : PondMotion.switcherRise),
            identity: SwitcherPhase(isShown: true, rise: 0)
        )
    }
}
