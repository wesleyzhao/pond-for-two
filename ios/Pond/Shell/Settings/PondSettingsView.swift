import PondCore
import SwiftUI

/// Pond settings, the sheet the switcher's gear opens: who is on this phone, which mini apps
/// the couple has and in what order, the invite, each mini app's own settings, the space's
/// time zone, and the way out (docs/design/visual.md, 14 and 41).
///
/// The shell and the look of each mini app are handed in and not read from the environment:
/// a sheet's content is first evaluated without its presenter's environment.
struct PondSettingsView: View {
    /// What this sheet pushes.
    enum Route: Hashable {
        case timeZone
        case diagnostics
        case miniApp(MiniAppID)
    }

    let shell: ShellModel
    let miniApps: [MiniAppUI]
    /// A member's picture at a size, from a mini app that has one.
    let picture: @MainActor (Member, CGFloat) -> AnyView?

    /// What the time zone list is searched for when it is first shown, for a picture of it.
    private let searching: String

    @Environment(\.dismiss) private var dismiss
    /// With Reduce Motion a row that moves, and the arrows coming and going, change at once.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var path: [Route]
    /// True only while the couple is changing the order of "Mini apps". The sheet's own flag,
    /// written only from a tap, and not the list's edit mode: an edit mode handed to a list is
    /// a binding the list itself may set while it draws, and with one the picture of this
    /// sheet while reordering never finished ("setting value during update"). Nothing here
    /// reads or writes `\.editMode`, and the list has no `onMove`.
    @State private var isReordering: Bool
    /// How a mini app's row moves one place, and how the arrows come and go: the system's
    /// default, or nothing with Reduce Motion (section 7).
    private var reorderMotion: Animation? { reduceMotion ? nil : .default }
    @State private var confirmingSwitch = false
    @State private var confirmingLeave = false
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?

    /// `opening`, `reordering` and `searching` are for pictures: a screen this sheet pushes,
    /// the sheet while the order is being changed, and the time zone list after a search.
    init(
        shell: ShellModel, miniApps: [MiniAppUI], opening path: [Route] = [], reordering: Bool = false,
        searching: String = "", picture: @escaping @MainActor (Member, CGFloat) -> AnyView?
    ) {
        self.shell = shell
        self.miniApps = miniApps
        self.picture = picture
        self.searching = searching
        _path = State(initialValue: path)
        _isReordering = State(initialValue: reordering)
    }

    /// Reordering, unless a newer Pond's arrangement arrived from the other phone meanwhile:
    /// then nothing can be moved, and "Done" closes the sheet again.
    private var isMoving: Bool { isReordering && !shell.arrangementNeedsUpdate }

    private var space: SpaceModel { shell.space }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                peopleSection
                miniAppsSection
                inviteSection
                miniAppSettingsSection
                spaceSection
                leaveSection
            }
            // The form is never put in edit mode: "Change the order" swaps each mini app's
            // switch for two arrows, plain buttons, and every other row stays the stock one,
            // which takes a tap anywhere on it.
            .navigationTitle("Pond settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Trailing and not `.confirmationAction`: the bar fills a confirming action's
                // capsule with a colour of its own choosing, and the page asks for the words
                // in PondAccent.
                ToolbarItem(placement: .topBarTrailing) {
                    // In the bar, which stays where it is while the rows move: the way out of
                    // reordering is not a row of the list that is being reordered.
                    Button {
                        if isMoving {
                            withAnimation(reorderMotion) { isReordering = false }
                        } else {
                            dismiss()
                        }
                    } label: {
                        // Named and not left to the bar: with the stock style of a confirming
                        // action the bar drew a grey capsule in light mode that read as off.
                        Text("Done")
                            .fontWeight(.semibold)
                            .foregroundStyle(PondTint.pond.accent)
                    }
                    .tint(PondTint.pond.accent)
                    .accessibilityLabel(isMoving ? "Done reordering" : "Done")
                    .accessibilityIdentifier("pond.settings.done")
                }
            }
            .navigationDestination(for: Route.self) { destination($0) }
            // On the form, not on a row: a row hands its modifiers to each of its parts.
            .confirmationDialog("Switch who's using this phone?", isPresented: $confirmingSwitch, titleVisibility: .visible) {
                Button("Switch") {
                    dismiss()
                    space.switchMember()
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Leave this space on this phone?", isPresented: $confirmingLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) {
                    dismiss()
                    Task { await space.leaveSpace() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your photos, likes and comments stay safe. You can rejoin with the invite code.")
            }
            .accessibilityIdentifier("pond.settings.form")
        }
        .tint(PondTint.pond.accent)
        .pondTint(.pond)
    }

    private var looks: [MiniAppID: MiniAppUI] {
        Dictionary(miniApps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: The two of you

    @ViewBuilder private var peopleSection: some View {
        if let current = space.space {
            Section {
                ForEach(current.members) { member in
                    personRow(member, isMe: member.id == space.me?.id)
                }
                SettingsActionRow(title: "Switch person") { confirmingSwitch = true }
                    .accessibilityIdentifier("pond.settings.switch")
            } header: {
                Text(SwitcherWords.names(of: current))
                    .accessibilityLabel(SwitcherWords.names(of: current, spoken: true))
            }
        }
    }

    private func personRow(_ member: Member, isMe: Bool) -> some View {
        HStack(spacing: PondSpacing.m) {
            AvatarView(
                initials: Format.initials(member.name), size: Self.avatarSize,
                picture: picture(member, Self.avatarSize)
            )
            Text(member.name)
                .font(.body)
                .foregroundStyle(PondColor.textPrimary)
            Spacer(minLength: PondSpacing.s)
            // Which phones each of the two has is not known to this build, so neither row has
            // a second line. "You" says who "Switch person" would switch from.
            if isMe {
                Text("You")
                    .font(.body)
                    .foregroundStyle(PondColor.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isMe ? "\(member.name), you" : member.name)
    }

    // MARK: Mini apps

    private var miniAppsSection: some View {
        let rows = shell.miniAppSettings
        let looks = self.looks
        // A newer Pond arranged them in a way this one cannot read: nothing here can change it.
        let isLocked = shell.arrangementNeedsUpdate
        let isReordering = isMoving
        return Section {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let ui = looks[row.id]
                MiniAppSettingsRow(
                    title: row.title, line: ui?.settingsLine ?? "", systemImage: row.symbol,
                    tint: ui?.tint ?? .pond, isHome: row.isHome, isLocked: isLocked,
                    identifier: "pond.settings.miniApp.\(row.id.rawValue)",
                    isReordering: isReordering,
                    // Nil at the end a row cannot move past: its arrow is drawn, disabled.
                    // Each writes the records from a tap, never while the form is drawn.
                    moveUp: isLocked || index == 0 ? nil : { withAnimation(reorderMotion) { shell.moveMiniApp(row.id, by: -1) } },
                    moveDown: isLocked || index == rows.count - 1 ? nil : { withAnimation(reorderMotion) { shell.moveMiniApp(row.id, by: 1) } },
                    isOn: Binding(get: { row.isOn }, set: { shell.setMiniApp(row.id, on: $0) })
                )
            }
            if rows.count > 1, !isLocked, !isReordering {
                SettingsActionRow(title: "Change the order") {
                    withAnimation(reorderMotion) { self.isReordering = true }
                }
                .accessibilityIdentifier("pond.settings.reorder")
            }
        } header: {
            Text("Mini apps")
        } footer: {
            let home = rows.first { $0.isHome }?.title ?? "your photos"
            if isLocked {
                Text("A newer version of Pond arranged these. Update Pond on this phone to change them.")
            } else if isReordering {
                Text(Self.reorderingFooter)
            } else {
                Text("Pond always opens in \(home). Off hides a mini app for you both and keeps what's in it.")
            }
        }
    }

    // MARK: Invite

    @ViewBuilder private var inviteSection: some View {
        if let code = space.inviteCode {
            Section {
                HStack(spacing: 0) {
                    // The label doubles as the confirmation, so the row never changes size.
                    Text(copied ? "Copied" : "Invite code")
                        .font(.body)
                        .foregroundStyle(PondColor.textPrimary)
                        .layoutPriority(1)
                    Spacer(minLength: PondSpacing.m)
                    // A real code is far longer than the row; its two ends are enough to
                    // tell it from another.
                    Text(code)
                        .font(.callout.monospaced())
                        .foregroundStyle(PondColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityHidden(true)
                        .accessibilityIdentifier("pond.settings.invite")
                    // Borderless, or a tap anywhere on the row would press both.
                    Button {
                        copy(code)
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.body)
                            .dynamicTypeSize(...Self.largestInviteGlyph)
                            .foregroundStyle(PondColor.textPrimary)
                            .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Copy invite code")
                    .accessibilityIdentifier("pond.settings.invite.copy")
                    ShareLink(item: SpaceModel.inviteMessage(code: code)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.body)
                            .dynamicTypeSize(...Self.largestInviteGlyph)
                            .foregroundStyle(PondColor.textPrimary)
                            .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Share invite code")
                    .accessibilityIdentifier("pond.settings.invite.share")
                }
                // The two buttons are a full 44 points; the row around them stays a row.
                .padding(.vertical, -PondSpacing.xs)
                .padding(.trailing, -PondSpacing.s)
            } header: {
                Text("Invite")
            } footer: {
                Text("Your partner enters this code in Pond to join your space. Anyone with the code can see what's in it, so share it only with them.")
            }
        }
    }

    private func copy(_ code: String) {
        UIPasteboard.general.string = code
        Haptics.success()
        copied = true
        // A second tap starts the confirmation over instead of being cut short by the first.
        copyReset?.cancel()
        copyReset = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }

    // MARK: Each mini app's own settings

    @ViewBuilder private var miniAppSettingsSection: some View {
        let looks = self.looks
        // A mini app that is off has no row: its settings come back with it.
        let rows = shell.miniAppSettings.filter { $0.isOn && looks[$0.id]?.settings != nil }
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    NavigationLink(value: Route.miniApp(row.id)) {
                        HStack(spacing: PondSpacing.m) {
                            SettingsGlyph(systemImage: row.symbol, tint: looks[row.id]?.tint ?? .pond)
                            Text(row.title)
                                .font(.body)
                                .foregroundStyle(PondColor.textPrimary)
                        }
                    }
                    .accessibilityIdentifier("pond.settings.settings.\(row.id.rawValue)")
                }
            } header: {
                Text("Settings for each mini app")
            } footer: {
                Text("The same settings each mini app opens from its own screen.")
            }
        }
    }

    // MARK: This space

    private var spaceSection: some View {
        Section {
            NavigationLink(value: Route.timeZone) {
                LabeledContent {
                    // A zone a newer Pond set is not this build's to read, and the phone's own
                    // zone in its place would look like the couple's.
                    Text(shell.timeZoneNeedsUpdate ? "Update Pond" : TimeZoneChoices.city(of: shell.timeZone.identifier))
                        .font(.body)
                        .foregroundStyle(PondColor.textSecondary)
                } label: {
                    Text("Time zone")
                        .font(.body)
                        .foregroundStyle(PondColor.textPrimary)
                }
            }
            .accessibilityIdentifier("pond.settings.timeZone")
            NavigationLink(value: Route.diagnostics) {
                Text("Diagnostics")
                    .font(.body)
                    .foregroundStyle(PondColor.textPrimary)
            }
            .accessibilityIdentifier("pond.settings.diagnostics")
        } header: {
            Text("This space")
        } footer: {
            Text(TimeZoneListView.footer)
        }
    }

    // MARK: Leaving

    private var leaveSection: some View {
        Section {
            SettingsActionRow(title: "Leave this space on this phone", isDestructive: true) { confirmingLeave = true }
                .accessibilityIdentifier("pond.settings.leave")
        } footer: {
            Text("Pond \(Self.version)")
                .font(.footnote)
                .foregroundStyle(PondColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, PondSpacing.m)
                .accessibilityIdentifier("pond.settings.version")
        }
    }

    // MARK: What it pushes

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .timeZone:
            TimeZoneListView(shell: shell, searching: searching)
        case .diagnostics:
            DiagnosticsView(shell: shell, version: Self.shortVersion)
        case .miniApp(let id):
            if let ui = looks[id], let settings = ui.settings, let model = shell.model(for: id) {
                // The mini app's own colours, as when it shows these settings itself.
                settings(model)
                    .environment(space)
                    .pondTint(ui.tint)
                    .tint(ui.tint.accent)
            }
        }
    }

    private static let avatarSize: CGFloat = 32

    /// The footer of "Mini apps" while their order is being changed.
    static let reorderingFooter = "Move a mini app up or down with its arrows. The order is the same for you both. Tap Done when it's right."

    /// The copy and share glyphs follow the text size up to here and no further: their
    /// buttons stay 44 points, and a glyph any larger would reach past its button's edge.
    private static let largestInviteGlyph = DynamicTypeSize.accessibility1

    /// "1.0", as the bundle writes it.
    static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    /// "1.0 (412)"
    private static var version: String {
        guard let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else { return shortVersion }
        return "\(shortVersion) (\(build))"
    }
}
