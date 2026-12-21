import DailyCore
import PondCore
import SwiftUI

/// Where Ripple pushes.
enum RippleRoute: Hashable {
    case history
    case day(DayStamp)
}

/// Ripple's root (docs/design/visual.md, section 11): one canvas, one pair, in every state.
/// What shows comes from the model's board (`DailyBoard`); this view picks the pieces.
struct RippleRootView: View {
    let model: DailyModel
    @State private var path: [RippleRoute]
    @State private var showsCamera = false
    @Environment(\.pondTint) private var tint
    /// The shell, to know whether Ripple is the mini app on screen. Absent in a preview, where
    /// Ripple is all there is.
    @Environment(ShellModel.self) private var shell: ShellModel?

    /// Whether Ripple is the mini app on screen: the shell keeps it alive, unseen, while
    /// another mini app or the switcher is in front.
    private var isInFront: Bool {
        guard let shell else { return true }
        let isCurrent = shell.current.map { $0.rawValue == Daily.miniAppID } ?? true
        return isCurrent && !shell.isSwitcherShown
    }

    /// - Parameter path: what is pushed when it first shows; nothing but in a picture.
    init(model: DailyModel, path: [RippleRoute] = []) {
        self.model = model
        _path = State(initialValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            root
                .miniAppBar(DailyWords.title) {
                    BarAction(systemImage: "calendar", label: "History") { path.append(.history) }
                }
                .navigationDestination(for: RippleRoute.self) { route in
                    switch route {
                    case .history:
                        RippleHistoryView(model: model) { path.append(.day($0)) }
                    case let .day(day):
                        RippleDayView(model: model, day: day)
                    }
                }
        }
        .tint(tint.accent)
        .fullScreenCover(isPresented: $showsCamera) {
            RippleCameraCover(model: model) { showsCamera = false }
                .pondTint(tint)
        }
        .onAppear {
            model.setInFront(isInFront)
            openLinkedDay()
        }
        .onDisappear { model.setInFront(false) }
        .onChange(of: isInFront) { model.setInFront(isInFront) }
        .onChange(of: model.openedDay) { openLinkedDay() }
    }

    /// A link to a day (`pond://daily/2026-12-20`): today's round is the root itself, any
    /// other day is pushed.
    private func openLinkedDay() {
        guard let day = model.openedDay else { return }
        model.openedDay = nil
        if let board = model.board, board.shown?.day == day {
            path = []
        } else {
            path = [.day(day)]
        }
    }

    /// Every state carries the identifier `ripple.root` on an element that is always there
    /// (a scroll view, a progress view, a text), so a UI test can wait for it.
    @ViewBuilder private var root: some View {
        if let board = model.board {
            RippleBoardView(model: model, board: board, openCamera: openCamera) { path.append(.day($0)) }
        } else if model.needsUpdate {
            needsUpdate
        } else {
            // Nothing to show until the space is known, which takes a moment after a launch.
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PondColor.background)
                .accessibilityIdentifier("ripple.root")
        }
    }

    /// A newer Pond wrote Ripple's times: rather than a moment that may be wrong, nothing.
    private var needsUpdate: some View {
        VStack(spacing: PondSpacing.s) {
            Text(DailyWords.needsUpdateScreen.title)
                .font(.title2.bold())
                .foregroundStyle(PondColor.textPrimary)
            Text(DailyWords.needsUpdateScreen.detail)
                .font(.body)
                .foregroundStyle(PondColor.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, PondSpacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PondColor.background)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ripple.root")
    }

    private func openCamera() {
        Haptics.tap()
        showsCamera = true
    }
}

/// The root's content for one board.
struct RippleBoardView: View {
    let model: DailyModel
    let board: DailyBoard
    let openCamera: () -> Void
    let open: (DayStamp) -> Void

    private var words: DailyWords { model.words }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if board.lead != .today {
                    InfoCard(systemImage: "bell", title: words.aheadCard.title, detail: words.aheadCard.detail, kind: .tinted)
                        .padding(.horizontal, PondSpacing.l)
                        .padding(.top, PondSpacing.s)
                }
                if !model.partnerHasJoined {
                    inviteCard
                }
                if let shown = board.shown {
                    RippleRoundSection(model: model, view: shown, isRootYesterday: board.lead == .beforeTodaysMoment)
                    if case .waiting = shown.phase, model.partnerHasJoined {
                        InfoCard(systemImage: "bell", title: words.waitingCard.title, detail: words.waitingCard.detail, kind: .tinted)
                            .padding(.horizontal, PondSpacing.l)
                    }
                    if shown.phase.isTogether {
                        RippleNotes(model: model, day: shown.day)
                            .padding(.top, PondSpacing.xs)
                    } else if showsWeek(shown) {
                        RippleWeekStrip(model: model, board: board, line: weekLine(shown), open: open)
                    }
                } else {
                    firstRoundWeek
                }
            }
            .padding(.bottom, PondSpacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("ripple.root")
        .background(PondColor.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
    }

    /// Before the space's first Ripple: the days to come, and no gaps.
    private var firstRoundWeek: some View {
        VStack(alignment: .leading, spacing: PondSpacing.xs) {
            Text("This week")
                .font(.headline)
                .foregroundStyle(PondColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(DailyWords.firstRoundLine)
                .font(.subheadline)
                .foregroundStyle(PondColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PondSpacing.l)
        // A new section: 24 below the card above it, not the stack's 14.
        .padding(.top, PondSpacing.xl - 14)
    }

    /// The card that offers the invite while the partner has not joined.
    private var inviteCard: some View {
        AskCard(systemImage: "person.badge.plus", title: words.inviteCard.title, detail: words.inviteCard.detail, kind: .neutral) {
            ShareLink(item: model.invite) {
                Text("Share invite")
            }
        }
        .padding(.horizontal, PondSpacing.l)
        .padding(.top, board.lead == .today ? PondSpacing.s : 0)
    }

    private func showsWeek(_ shown: DailyRoundView) -> Bool {
        switch shown.phase {
        case .due, .sending, .waiting: true
        default: board.lead == .today
        }
    }

    private func weekLine(_ shown: DailyRoundView) -> String? {
        words.lineUnderPair(for: shown.phase, streak: board.streak, isToday: shown.day == board.today)
    }

    /// The pinned action: the camera while a round is due, "Try again" for a refused post,
    /// the note field under a pair you both posted.
    @ViewBuilder private var bottom: some View {
        if let shown = board.shown {
            switch shown.phase {
            case .due:
                pinned(footnote: cameraFootnote(shown)) {
                    Button(action: openCamera) {
                        Label("Open camera", systemImage: "camera.fill")
                    }
                    .buttonStyle(.pondPrimary)
                    .accessibilityIdentifier("ripple.camera")
                }
            case .sending(_, .notSent, _):
                pinned(footnote: nil) {
                    Button("Try again") {
                        Haptics.tap()
                        model.retrySend(shown.day)
                    }
                    .buttonStyle(.pondPrimary)
                    .accessibilityIdentifier("ripple.retry")
                }
            case .together:
                RippleNoteBar(model: model, day: shown.day)
            default:
                EmptyView()
            }
        }
    }

    /// The screen's main action on the canvas at its bottom edge, as `pinnedAction` draws it.
    private func pinned<Action: View>(footnote: String?, @ViewBuilder _ action: () -> Action) -> some View {
        VStack(spacing: PondSpacing.s) {
            action()
            if let footnote {
                Text(footnote)
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, PondSpacing.m)
        .padding(.horizontal, PondSpacing.l)
        .padding(.bottom, PondSpacing.s)
        .frame(maxWidth: .infinity)
        .background(PondColor.background)
        // What scrolls under the bar is cut at its edge: the hairline says where.
        .overlay(alignment: .top) { PondColor.separator.frame(height: PondMetrics.hairline) }
    }

    private func cameraFootnote(_ shown: DailyRoundView) -> String {
        words.cameraFootnote(for: shown.round, at: model.now, isRootYesterday: board.lead == .beforeTodaysMoment)
    }
}
