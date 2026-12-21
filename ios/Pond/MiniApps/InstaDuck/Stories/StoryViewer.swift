import Combine
import InstaDuckCore
import PondCore
import SwiftUI

/// The full-screen story player: one photo at a time on a five-second timer, tap to step,
/// swipe sideways to change reel, hold to pause, pull down to close. The timer waits for the
/// photo to be on screen and for the reader to be looking at the app.
struct StoryViewer: View {
    let presentation: StoryPresentation

    @Environment(InstaDuckModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    /// The reels that can be played; one without photos would have nothing to show.
    private let reels: [StoryReel]
    @State private var reelIndex: Int
    /// Where each reel opened in this session was left, so coming back lands on the same photo.
    @State private var positions: [StoryReel.ID: Int] = [:]
    /// The photo whose image is on screen, or could not be fetched. The clock waits for it.
    @State private var loadedPhoto: PhotoKey?
    @State private var clock = StoryClock()
    @State private var ticker = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    /// Resets by itself when a touch ends or the system takes it over, so a pause can never stick.
    @GestureState private var isTouching = false
    @State private var isTracking = false
    @State private var touchBegan = Date.distantPast
    @State private var direction: DragDirection?
    @State private var swipe: CGFloat = 0
    @State private var pull: CGFloat = 0
    @State private var chromeHidden = false
    @State private var isClosing = false

    @State private var reply = ""
    @State private var sentCount = 0
    @State private var showsSent = false
    @FocusState private var replyingIn: StoryReel.ID?

    /// A touch shorter than this is a tap; a longer one is a hold that hides the chrome.
    private static let holdDelay: TimeInterval = 0.25
    private static let dismissDistance: CGFloat = 120
    private static let slide = Animation.spring(duration: 0.32)

    init(presentation: StoryPresentation) {
        self.presentation = presentation
        let reels = presentation.reels.filter { !$0.photos.isEmpty }
        self.reels = reels
        _reelIndex = State(initialValue: reels.firstIndex { $0.id == presentation.start } ?? 0)
    }

    private var currentReel: StoryReel? {
        reels.indices.contains(reelIndex) ? reels[reelIndex] : nil
    }

    private var currentPhoto: Photo? {
        currentReel.map { $0.photos[photoIndex(in: $0)] }
    }

    private var isCurrentPhotoLoaded: Bool {
        currentPhoto.map { $0.key == loadedPhoto } ?? true
    }

    /// Text typed but not sent. It belongs to the photo it was typed under.
    private var hasDraft: Bool {
        !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isPaused: Bool {
        if isTouching || replyingIn != nil || isClosing { return true }
        // An unsent draft holds its photo, rather than riding along to the next one.
        if hasDraft { return true }
        // The five seconds are for the photo, not for its placeholder.
        if !isCurrentPhotoLoaded { return true }
        // VoiceOver cannot hold to pause, so there the reel only moves when asked to.
        if UIAccessibility.isVoiceOverRunning { return true }
        // Not active covers Notification Center, Control Center, the app switcher and alerts.
        return UIApplication.shared.applicationState != .active
    }

    /// Whether the reel is advancing with nobody touching the phone.
    private var playsUnattended: Bool {
        replyingIn == nil && !hasDraft && !UIAccessibility.isVoiceOverRunning
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                tapZones(width: proxy.size.width)
                pages(width: proxy.size.width)
            }
        }
        .overlay(alignment: .bottom) {
            if showsSent {
                Text("Sent")
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    // Clear of the reply bar and the place pill above it.
                    .padding(.bottom, 128)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("story.sent")
            }
        }
        .background { Color.black.ignoresSafeArea() }
        // Stories are always dark, whatever the phone is set to.
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story.viewer")
        .onReceive(ticker) { now in
            tick(now)
        }
        .onChange(of: isTouching) { _, touching in
            if !touching { touchReleased() }
        }
        .onChange(of: replyingIn) { before, after in
            // The photo was dimmed behind the keyboard; give it its full time again.
            if before != nil, after == nil { clock.restart() }
        }
        // Nothing here needs a touch, so the phone would otherwise dim and lock mid-reel.
        .onChange(of: playsUnattended, initial: true) { _, unattended in
            UIApplication.shared.isIdleTimerDisabled = unattended
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task(id: sentCount) {
            guard sentCount > 0 else { return }
            withAnimation(.easeOut(duration: 0.2)) { showsSent = true }
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { showsSent = false }
        }
        .onAppear {
            if reels.isEmpty {
                close()
            } else {
                show(reel: reelIndex)
            }
        }
    }

    // MARK: Layers

    /// Sits under the pages and receives every touch that does not land on a control, so taps,
    /// holds, sideways swipes and the pull to close are told apart in one place.
    private func tapZones(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            zone("Previous", "story.previous") { previous() }
                .frame(width: width * 0.3)
            zone("Next", "story.next") { next() }
        }
        .contentShape(Rectangle())
        .gesture(touch(width: width))
    }

    private func zone(_ label: String, _ identifier: String, action: @escaping () -> Void) -> some View {
        Color.clear
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(position)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
            .accessibilityIdentifier(identifier)
    }

    /// "Photo 3 of 8, March 9, 2025": VoiceOver is shown neither the photo nor the progress bar.
    private var position: String {
        guard let reel = currentReel, let photo = currentPhoto else { return "" }
        return "Photo \(photoIndex(in: reel) + 1) of \(reel.photos.count), \(Format.postDate(photo))"
    }

    /// The current reel with its neighbours on either side, ready to slide in.
    private func pages(width: CGFloat) -> some View {
        // Each page shrinks about its own centre while pulling down. Scaling them as one group
        // would draw the neighbours' edges into view on both sides.
        let pullScale = 1 - min(pull, 300) / 300 * 0.12
        return ZStack {
            ForEach(Array(reels.enumerated()), id: \.element.id) { index, reel in
                if abs(index - reelIndex) <= 1 {
                    page(reel, at: index)
                        .scaleEffect(pullScale)
                        .offset(x: CGFloat(index - reelIndex) * width + swipe, y: pull)
                }
            }
        }
    }

    private func page(_ reel: StoryReel, at index: Int) -> some View {
        let isCurrent = index == reelIndex
        return StoryPage(
            reel: reel,
            index: photoIndex(in: reel),
            isCurrent: isCurrent,
            isLoading: isCurrent && !isCurrentPhotoLoaded,
            isReplying: replyingIn == reel.id,
            chromeHidden: chromeHidden,
            clock: clock,
            reply: isCurrent ? $reply : Binding.constant(""),
            focus: $replyingIn,
            onClose: { close() },
            onPlace: { place in openPlace(place) },
            onSend: { send() },
            onLoaded: { photo, fetched in photoLoaded(photo, in: reel, fetched: fetched) }
        )
        // Only the reel being played takes touches and is visible to accessibility and UI tests.
        .allowsHitTesting(isCurrent)
        .accessibilityHidden(!isCurrent)
    }

    // MARK: Playback

    private func photoIndex(in reel: StoryReel) -> Int {
        min(max(positions[reel.id] ?? model.resumeIndex(in: reel), 0), reel.photos.count - 1)
    }

    private func tick(_ now: Date) {
        if isTouching, isTracking, direction == nil, replyingIn == nil, !chromeHidden,
           now.timeIntervalSince(touchBegan) >= Self.holdDelay {
            withAnimation(.easeOut(duration: 0.2)) { chromeHidden = true }
        }
        if clock.tick(at: now, paused: isPaused), !isClosing {
            next()
        }
    }

    private func next() {
        guard let reel = currentReel else { return }
        let index = photoIndex(in: reel)
        if index < reel.photos.count - 1 {
            show(photo: index + 1, in: reel)
        } else if reelIndex < reels.count - 1 {
            withAnimation(Self.slide) { show(reel: reelIndex + 1) }
        } else {
            close()
        }
    }

    private func previous() {
        guard let reel = currentReel else { return }
        let index = photoIndex(in: reel)
        if index > 0 {
            show(photo: index - 1, in: reel)
        } else if reelIndex > 0 {
            withAnimation(Self.slide) { show(reel: reelIndex - 1) }
        } else {
            clock.restart()
        }
    }

    /// Makes a reel current at the photo it was left on, or else at its first unwatched one.
    private func show(reel index: Int) {
        let reel = reels[index]
        reelIndex = index
        replyingIn = nil
        reply = ""
        show(photo: photoIndex(in: reel), in: reel)
    }

    /// Pins the reel to this photo, so the resume point moving once it counts as watched does
    /// not move the reader. The clock then waits in `isPaused` until `photoLoaded`.
    private func show(photo index: Int, in reel: StoryReel) {
        // A draft was written about the photo being left; it must not be sent under another.
        if positions[reel.id] != index { reply = "" }
        positions[reel.id] = index
        clock.restart()
    }

    /// The current photo is on screen: its five seconds start and it counts as watched. One that
    /// could not be fetched still plays, so a reel never stalls, but is not recorded as watched.
    private func photoLoaded(_ photo: PhotoKey, in reel: StoryReel, fetched: Bool) {
        guard reel.id == currentReel?.id, currentPhoto?.key == photo else { return }
        loadedPhoto = photo
        if fetched { model.markSeen(photo, in: reel) }
    }

    private func close() {
        isClosing = true
        dismiss()
    }

    private func openPlace(_ place: String) {
        close()
        router.push(.collection(.place(place)))
    }

    private func send() {
        defer { replyingIn = nil }
        guard let reel = currentReel else { return }
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.addComment(text, on: reel.photos[photoIndex(in: reel)].key)
        reply = ""
        Haptics.success()
        sentCount += 1
    }

    // MARK: Touches

    private func touch(width: CGFloat) -> some Gesture {
        // Global coordinates: the pages move under the finger, the screen does not.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isTouching) { _, touching, _ in
                touching = true
            }
            .onChanged { value in
                touchChanged(value)
            }
            .onEnded { value in
                touchEnded(value, width: width)
            }
    }

    private static func dominantDirection(of translation: CGSize) -> DragDirection? {
        guard max(abs(translation.width), abs(translation.height)) > 10 else { return nil }
        return abs(translation.width) > abs(translation.height) ? .horizontal : .vertical
    }

    private func touchChanged(_ value: DragGesture.Value) {
        if !isTracking {
            isTracking = true
            touchBegan = Date()
        }
        // While replying, a touch outside the field only puts the keyboard away.
        guard replyingIn == nil else { return }
        if direction == nil {
            direction = Self.dominantDirection(of: value.translation)
        }
        switch direction {
        case .horizontal?:
            let distance = value.translation.width
            let hasNeighbour = distance < 0 ? reelIndex < reels.count - 1 : reelIndex > 0
            swipe = hasNeighbour ? distance : distance / 3
        case .vertical?:
            pull = max(0, value.translation.height)
        case .none:
            break
        }
    }

    private func touchEnded(_ value: DragGesture.Value, width: CGFloat) {
        // Measured from the touch's own start, so a hold is never read as a tap even if
        // `touchReleased` has already run for this touch.
        let held = Date().timeIntervalSince(touchBegan)
        let moved = direction ?? Self.dominantDirection(of: value.translation)
        isTracking = false
        direction = nil
        showChrome()
        if replyingIn != nil {
            replyingIn = nil
            return
        }
        switch moved {
        case .horizontal?:
            endSwipe(value, width: width)
        case .vertical?:
            if value.translation.height > Self.dismissDistance {
                close()
            } else {
                withAnimation(Self.slide) { pull = 0 }
            }
        case .none:
            guard held < Self.holdDelay else { return }
            if value.startLocation.x < width * 0.3 {
                previous()
            } else {
                next()
            }
        }
    }

    /// Settles on the neighbouring reel after a long enough drag or a flick, else springs back.
    private func endSwipe(_ value: DragGesture.Value, width: CGFloat) {
        let distance = value.translation.width
        let flick = value.predictedEndTranslation.width
        var target = reelIndex
        if distance < 0, distance < -width / 3 || flick < -width / 2 {
            target += 1
        } else if distance > 0, distance > width / 3 || flick > width / 2 {
            target -= 1
        }
        withAnimation(Self.slide) {
            swipe = 0
            if target != reelIndex, reels.indices.contains(target) {
                show(reel: target)
            }
        }
    }

    /// A touch the system took over never reaches `onEnded`; put everything back where it was.
    private func touchReleased() {
        guard !isClosing else { return }
        isTracking = false
        direction = nil
        showChrome()
        if swipe != 0 || pull != 0 {
            withAnimation(Self.slide) {
                swipe = 0
                pull = 0
            }
        }
    }

    private func showChrome() {
        guard chromeHidden else { return }
        withAnimation(.easeOut(duration: 0.2)) { chromeHidden = false }
    }
}

private enum DragDirection {
    case horizontal, vertical
}

/// How long the current photo has been on screen. Kept out of the viewer's own state so that
/// only the progress bar redraws on every tick.
@MainActor
@Observable
private final class StoryClock {
    static let duration: TimeInterval = 5

    private(set) var elapsed: TimeInterval = 0
    @ObservationIgnored private var lastTick: Date?

    var progress: Double { min(elapsed / Self.duration, 1) }

    func restart() {
        elapsed = 0
    }

    /// Adds the time since the last tick unless paused; true once the photo has had its five seconds.
    func tick(at now: Date, paused: Bool) -> Bool {
        let previous = lastTick
        lastTick = now
        guard !paused, let previous else { return false }
        // Capped so that time spent in the background does not skip a photo on return.
        elapsed += min(max(now.timeIntervalSince(previous), 0), 0.1)
        return elapsed >= Self.duration
    }
}

/// One reel: the photo in a rounded card with the progress bar, header and place over it, and
/// the reply bar underneath.
private struct StoryPage: View {
    let reel: StoryReel
    let index: Int
    let isCurrent: Bool
    /// The photo is still on its way; only ever true for the reel being played.
    let isLoading: Bool
    let isReplying: Bool
    let chromeHidden: Bool
    let clock: StoryClock
    @Binding var reply: String
    let focus: FocusState<StoryReel.ID?>.Binding
    let onClose: () -> Void
    let onPlace: (String) -> Void
    let onSend: () -> Void
    /// The photo, and whether its image could be fetched, once the wait for it is over.
    let onLoaded: (PhotoKey, Bool) -> Void

    @Environment(InstaDuckModel.self) private var model
    @State private var showsSpinner = false

    private static let barHeight: CGFloat = 64

    private var photo: Photo { reel.photos[index] }
    private var isLiked: Bool { model.social.isLiked([photo.key]) }

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { proxy in
                let card = CGSize(width: proxy.size.width, height: max(proxy.size.height - Self.barHeight, 1))
                StoryMedia(photo: photo, size: card)
                    .overlay { Color.black.opacity(isReplying ? 0.45 : 0) }
                    .overlay {
                        if isLoading, showsSpinner {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    // Touches fall through the photo to the viewer's tap zones.
                    .allowsHitTesting(false)
                    // Likewise for accessibility: the zones underneath are what is found here.
                    .accessibilityHidden(true)
                    .overlay(alignment: .top) { header }
                    .overlay(alignment: .bottomLeading) { placePill }
                    .task(id: isCurrent ? index : -1) { await load(in: card) }
            }
            // The photo keeps its size when the keyboard comes up; only the reply bar rides on it.
            .ignoresSafeArea(.keyboard)
            replyBar
        }
        .animation(.easeOut(duration: 0.2), value: isReplying)
        .task(id: isLoading) {
            // Photos already on the phone are there within a frame or two; only a real wait
            // gets a spinner, so it does not flash on every step.
            guard isLoading else {
                showsSpinner = false
                return
            }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            showsSpinner = true
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 0) {
            StoryProgress(count: reel.photos.count, index: index, clock: isCurrent ? clock : nil)
                .padding(.horizontal, 8)
                .padding(.top, 8)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    AvatarView(photo: reel.cover, size: 32)
                    // Title and date share one row, so they stop growing sooner than the rest.
                    Text(reel.title)
                        .scaledFont(size: 14, weight: .semibold, upTo: .xxxLarge)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .accessibilityIdentifier("story.title")
                    Text(reel.subtitle ?? Format.postDate(photo))
                        .scaledFont(size: 14, upTo: .xxxLarge)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                .allowsHitTesting(false)
                Spacer(minLength: 8)
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("story.close")
            }
            .padding(.leading, 12)
            .padding(.trailing, 2)
            .padding(.top, 4)
        }
        .background(alignment: .top) {
            // Keeps the white text readable over a bright sky.
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .allowsHitTesting(false)
        }
        .opacity(chromeHidden ? 0 : 1)
    }

    @ViewBuilder private var placePill: some View {
        if let place = model.library.place(for: photo) {
            Button {
                onPlace(place)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "mappin")
                    Text(place)
                        .lineLimit(1)
                }
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(PlainPressStyle())
            .padding(12)
            .opacity(chromeHidden ? 0 : 1)
            .accessibilityLabel("More from \(place)")
            .accessibilityIdentifier("story.place")
        }
    }

    // MARK: Reply bar

    private var replyBar: some View {
        HStack(spacing: 6) {
            TextField("Send message", text: $reply, prompt: Text("Send message").foregroundStyle(Color.white.opacity(0.75)))
                .scaledFont(size: 15)
                .foregroundStyle(.white)
                .tint(.white)
                .submitLabel(.send)
                .focused(focus, equals: reel.id)
                .onSubmit { onSend() }
                .accessibilityIdentifier("story.reply")
                .padding(.horizontal, 16)
                .frame(height: 44)
                .overlay {
                    Capsule()
                        .strokeBorder(.white.opacity(0.5), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                // The whole capsule focuses the field, not just the line of text inside it.
                .contentShape(Capsule())
                .onTapGesture { focus.wrappedValue = reel.id }
            Button {
                if !isLiked { Haptics.like() }
                model.setLike(!isLiked, photos: [photo.key])
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 25))
                    .foregroundStyle(isLiked ? Theme.like : .white)
                    .symbolEffect(.bounce, value: isLiked)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainPressStyle())
            .accessibilityLabel(isLiked ? "Unlike" : "Like")
            .accessibilityIdentifier("story.like")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: Self.barHeight)
        .opacity(chromeHidden ? 0 : 1)
    }

    /// Waits for the photo being played, reports it, and then loads the one that follows, so
    /// stepping forward does not show a placeholder. Stepping away cancels the wait.
    private func load(in card: CGSize) async {
        guard isCurrent else { return }
        let shown = photo
        let fetched = await PhotoPrefetcher.load(StoryMedia.renditions(of: shown, in: card))
        guard !Task.isCancelled else { return }
        onLoaded(shown.key, fetched)
        guard reel.photos.indices.contains(index + 1) else { return }
        PhotoPrefetcher.prefetch(StoryMedia.renditions(of: reel.photos[index + 1], in: card))
    }
}

/// One thin segment per photo: full for those already shown, filling for the one on screen.
private struct StoryProgress: View {
    let count: Int
    let index: Int
    /// The running clock, or nil for a reel that is waiting off screen.
    let clock: StoryClock?

    var body: some View {
        // Read in `body` itself, so this view is what redraws on every tick of the clock.
        let progress = CGFloat(clock?.progress ?? 0)
        HStack(spacing: 3) {
            ForEach(0..<count, id: \.self) { segment in
                Color.white.opacity(0.35)
                    .overlay {
                        Color.white.scaleEffect(x: fill(of: segment, progress: progress), y: 1, anchor: .leading)
                    }
                    .frame(height: 2.5)
                    .clipShape(Capsule())
            }
        }
        // The fill follows the clock exactly; it must not ease when a step happens inside the
        // animation that slides to another reel.
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func fill(of segment: Int, progress: CGFloat) -> CGFloat {
        if segment < index { return 1 }
        if segment > index { return 0 }
        return progress
    }
}

/// A story photo in a card of the given size: portrait photos fill it, everything else is shown
/// whole over a blurred, darkened copy of itself.
private struct StoryMedia: View {
    let photo: Photo
    let size: CGSize

    var body: some View {
        ZStack {
            if Self.fillsCard(photo) {
                PhotoImage(photo: photo, size: Self.filling(photo, in: size))
            } else {
                PhotoImage(photo: photo, size: Self.backdrop(in: size))
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 30, opaque: true)
                    .overlay { Color.black.opacity(0.45) }
                PhotoImage(photo: photo, size: .full)
                    .aspectRatio(CGFloat(photo.aspectRatio), contentMode: .fit)
                    .clipped()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private static func fillsCard(_ photo: Photo) -> Bool {
        photo.aspectRatio < 0.9
    }

    /// Cropped to the card's shape with faces kept in frame.
    private static func filling(_ photo: Photo, in card: CGSize) -> PhotoImage.Size {
        PhotoImage.size(for: photo, filling: card.width / card.height, points: card.width)
    }

    /// The backdrop is blurred beyond recognition, so a thumbnail is plenty.
    private static func backdrop(in card: CGSize) -> PhotoImage.Size {
        .cropped(points: 48, aspect: card.width / card.height)
    }

    /// What `body` loads for a photo, for fetching it ahead of time.
    static func renditions(of photo: Photo, in card: CGSize) -> [(Photo, PhotoImage.Size)] {
        if fillsCard(photo) {
            return [(photo, filling(photo, in: card))]
        }
        return [(photo, backdrop(in: card)), (photo, PhotoImage.Size.full)]
    }
}
