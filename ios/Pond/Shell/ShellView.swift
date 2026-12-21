import PondCore
import SwiftUI

/// What is on screen once somebody holds the phone: the mini app that is chosen, the others
/// that were opened kept alive behind it, and the switcher over them when it is up.
struct ShellView: View {
    /// What the shell shows for each mini app this build has.
    let miniApps: [MiniAppUI]
    /// A member's picture at a size, from a mini app that has one.
    let picture: @MainActor (Member, CGFloat) -> AnyView?
    /// Pond settings, for the switcher's gear to show in a sheet. Nil until that screen
    /// exists: the gear is not drawn then, because a gear that opens nothing is a broken
    /// promise. The sheet's content is given the shell and the space.
    var settings: (@MainActor () -> AnyView)?

    @Environment(ShellModel.self) private var shell
    @State private var showsSettings = false

    var body: some View {
        let isOpen = shell.isSwitcherShown
        ShellStage(
            isOpen: isOpen,
            content: { content },
            open: { shell.show($0) },
            close: { shell.closeSwitcher() },
            openSettings: settings == nil ? nil : { showsSettings = true }
        ) {
            roots
        }
        .sheet(isPresented: $showsSettings) {
            if let settings {
                // Handed over here and not left to come from the screen underneath: a sheet's
                // content is first evaluated without its presenter's environment.
                settings()
                    .environment(shell)
                    .environment(shell.space)
                    .pondTint(.pond)
            }
        }
        .onChange(of: isOpen) { _, isOpen in
            if !isOpen { showsSettings = false }
        }
    }

    /// The root of every mini app opened since the session began. Only the chosen one is
    /// seen, touched or read; the others keep their place for when they are chosen again.
    private var roots: some View {
        ZStack {
            ForEach(miniApps.filter { shell.opened.contains($0.id) }) { ui in
                if let model = shell.model(for: ui.id) {
                    ui.root(model)
                        .environment(\.memberPicture, MemberPictures(draw: picture))
                        .pondTint(ui.tint)
                        .opacity(ui.id == shell.current ? 1 : 0)
                        .allowsHitTesting(ui.id == shell.current)
                        .accessibilityHidden(ui.id != shell.current)
                }
            }
        }
        .animation(PondMotion.crossFade, value: shell.current)
    }

    private var content: SwitcherContent {
        let space = shell.space.space
        let looks = Dictionary(miniApps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return SwitcherContent(
            people: (space?.members ?? []).map { member in
                SwitcherContent.Person(id: member.id, name: member.name, picture: picture(member, 32))
            },
            names: space.map { SwitcherWords.names(of: $0) } ?? "",
            spokenNames: space.map { SwitcherWords.names(of: $0, spoken: true) } ?? "",
            days: shell.daysTogether,
            tiles: shell.tiles.compactMap { tile in
                guard let ui = looks[tile.id] else { return nil }
                return SwitcherContent.Tile(tile: tile, tint: ui.tint, glance: tile.line ?? ui.tagline, isComingSoon: ui.isComingSoon)
            },
            needsUpdate: shell.needsUpdate
        )
    }
}

/// The layers of the shell, back to front: the backdrop, the mini apps (scaled back with round
/// corners while the switcher is up), and the switcher. It knows nothing of the shell's
/// model, so a picture of the switcher can be drawn from values written by hand.
struct ShellStage<Roots: View>: View {
    let isOpen: Bool
    /// What the switcher shows. Asked for only while it is up.
    let content: () -> SwitcherContent
    let open: (MiniAppID) -> Void
    let close: () -> Void
    var openSettings: (() -> Void)?
    @ViewBuilder var roots: () -> Roots
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isScaled = isOpen && !reduceMotion
        ZStack {
            // Seen around the mini app once it is scaled back.
            PondColor.switcherBackdrop.ignoresSafeArea()
            roots()
                .background { PondColor.background.ignoresSafeArea() }
                // The scaled mini app's round corners are painted over it in the backdrop's
                // colour. Clipping it would cost every frame of every mini app, also while
                // the switcher is away; these four corners draw nothing then.
                .overlay {
                    CornerCaps(radius: isScaled ? PondRadius.app : 0)
                        .fill(PondColor.switcherBackdrop, style: FillStyle(eoFill: true))
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .scaleEffect(isScaled ? PondMotion.switcherScale : 1)
                .allowsHitTesting(!isOpen)
                .accessibilityHidden(isOpen)
            if isOpen {
                SwitcherView(content: content(), open: open, close: close, openSettings: openSettings)
                    .transition(.switcher(reduceMotion: reduceMotion))
                    .zIndex(1)
            }
        }
        .animation(PondMotion.switcher(reduceMotion: reduceMotion), value: isOpen)
    }
}

/// The four corners a rounded rectangle leaves of its own bounds, to be filled with the
/// even-odd rule. With a radius of 0 nothing is left and nothing is drawn.
///
/// The outer edge lies a few points outside the bounds, over the backdrop it is painted in.
/// Laid exactly on the mini app's edge, its smoothing drew a square one-pixel frame around
/// the scaled mini app, down past the round corners and under it.
private struct CornerCaps: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    private static let overhang: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        guard radius > 0 else { return Path() }
        var path = Path(rect.insetBy(dx: -Self.overhang, dy: -Self.overhang))
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}
