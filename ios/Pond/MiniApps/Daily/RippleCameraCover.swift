import Accessibility
import DailyCore
import PondCore
import SwiftUI
import UIKit

/// The capture cover (docs/design/visual.md, 35 to 39): the back photo, then the front one,
/// then review with a caption. Always dark. Its step is the model's (`DailyCapture`), so
/// closing it and opening it again returns to the same step, even after the app was killed.
struct RippleCameraCover: View {
    let model: DailyModel
    let close: () -> Void
    @State private var camera: RippleCamera
    @State private var isTaking = false
    @State private var isSwapped = false
    @State private var caption: String
    @FocusState private var isTyping: Bool
    @Environment(\.pondTint) private var tint
    @Environment(\.openURL) private var openURL

    init(model: DailyModel, camera: RippleCamera? = nil, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        _camera = State(initialValue: camera ?? RippleCamera.make())
        _caption = State(initialValue: model.capture.caption)
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            if camera.access == .denied {
                denied
            } else {
                switch model.capture.step {
                case .back:
                    shooting(isFront: false)
                case .front:
                    shooting(isFront: true)
                case .review:
                    review
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .task(id: model.capture.step) { await follow(model.capture.step) }
        .onDisappear { camera.stop() }
        .accessibilityIdentifier("ripple.cameraCover")
    }

    /// Each step's camera: the back one, the front one taking itself after a second, none in
    /// review.
    private func follow(_ step: DailyCapture.Step) async {
        await camera.askForAccess()
        guard camera.access != .denied else { return }
        switch step {
        case .back:
            camera.use(.back)
        case .front:
            camera.use(.front)
            AccessibilityNotification.Announcement("Now you").post()
            guard camera.takesItself else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, model.capture.step == .front else { return }
            await take()
        case .review:
            camera.stop()
        }
    }

    private func take() async {
        guard !isTaking else { return }
        isTaking = true
        defer { isTaking = false }
        if let photo = await camera.take() {
            Haptics.tap()
            model.captured(photo)
        } else {
            model.photoCouldNotBeTaken()
        }
    }

    /// Whether the photo of this step could not be taken: the model says, so the screen and
    /// its picture agree (`DailyModel.lastPhotoFailed`).
    private var photoFailed: Bool { model.lastPhotoFailed }

    /// "Try again" after a photo that did not work.
    private func tryAgain() {
        Task { await take() }
    }

    // MARK: The bar

    private var bar: some View {
        HStack(spacing: 0) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: PondMetrics.barGlyph))
                    .foregroundStyle(.white)
                    .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainPressStyle())
            .accessibilityLabel("Close")
            .accessibilityIdentifier("ripple.camera.close")
            Spacer(minLength: 0)
            // Level with the close button on the other side, so the timing is centred.
            Color.clear.frame(width: PondMetrics.touch, height: PondMetrics.touch)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: PondMetrics.bar)
        .overlay {
            if let round = model.captureRound {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(model.words.cameraTiming(for: round, at: model.readClock()))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, PondMetrics.touch + PondSpacing.s)
                }
            }
        }
    }

    // MARK: 35 and 36

    private func shooting(isFront: Bool) -> some View {
        VStack(spacing: 0) {
            viewfinder(isFront: isFront)
            Text(hint(isFront: isFront))
                .font(.footnote)
                .foregroundStyle(photoFailed ? .white : PondColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
                .padding(.horizontal, PondSpacing.l)
            Spacer(minLength: PondSpacing.l)
            if isFront && photoFailed {
                // The front photo takes itself; when it did not, the member is never stuck.
                RippleRatioRow(spacing: 10, ratio: 1.6) {
                    Button("Start over") {
                        Haptics.tap()
                        model.retake()
                    }
                    .buttonStyle(.pondSecondary)
                    .accessibilityIdentifier("ripple.camera.startOver")
                    Button("Try again", action: tryAgain)
                        .buttonStyle(.pondPrimary)
                        .disabled(isTaking)
                        .accessibilityIdentifier("ripple.camera.tryAgain")
                }
                .padding(.horizontal, PondSpacing.l)
                .padding(.bottom, PondSpacing.xl)
            } else {
                shutter(isEnabled: !isFront)
                    .padding(.bottom, PondSpacing.xl)
            }
        }
    }

    private func hint(isFront: Bool) -> String {
        if photoFailed {
            return isFront ? DailyWords.frontPhotoFailed : "That photo didn't work. Try again."
        }
        return isFront ? "The front photo takes itself." : "What's in front of you first. Then the front camera."
    }

    private func viewfinder(isFront: Bool) -> some View {
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if camera.isStandIn {
                    RippleStandInViewfinder(isFront: isFront)
                } else if camera.access == .allowed {
                    RippleViewfinder(session: camera.session)
                }
            }
            .overlay(alignment: .topLeading) {
                if isFront, let back = model.capture.back.flatMap(UIImage.init(data:)) {
                    inset(back)
                }
            }
            .overlay(alignment: .bottom) {
                if isFront && !photoFailed {
                    Text("Now you")
                        .font(.title.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                        .background(PondColor.cameraCapsule, in: Capsule())
                        .padding(.bottom, PondSpacing.l)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isFront ? "Front camera" : "Back camera")
    }

    private func inset(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: 112, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(PondColor.insetEdge, lineWidth: 3)
            }
            .insetShadow()
            .padding(PondSpacing.l)
    }

    private func shutter(isEnabled: Bool) -> some View {
        Button {
            Task { await take() }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white, lineWidth: 4)
                    .frame(width: 72, height: 72)
                Circle()
                    .fill(.white)
                    .frame(width: 58, height: 58)
            }
            .contentShape(Circle())
        }
        .buttonStyle(PlainPressStyle())
        .disabled(!isEnabled || isTaking || camera.access != .allowed)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel("Take photo")
        .accessibilityIdentifier("ripple.camera.shutter")
    }

    // MARK: 37 and 38

    @ViewBuilder private var review: some View {
        let back = model.capture.back.flatMap(UIImage.init(data:))
        let front = model.capture.front.flatMap(UIImage.init(data:))
        VStack(spacing: 0) {
            Color.clear
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    if let main = isSwapped ? front : back {
                        Image(uiImage: main)
                            .resizable()
                            .scaledToFill()
                            .accessibilityLabel(isSwapped ? "Your photo, front camera" : "Your photo, back camera")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: isTyping ? 14 : 0, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if let small = isSwapped ? back : front {
                        Button {
                            Haptics.tap()
                            isSwapped.toggle()
                        } label: {
                            inset(small)
                        }
                        .buttonStyle(PlainPressStyle())
                        .scaleEffect(isTyping ? 0.55 : 1, anchor: .topLeading)
                        .accessibilityLabel("Swap front and back")
                    }
                }
                .accessibilityElement(children: .contain)
                // With the keyboard up the photo takes what is left above it; otherwise the
                // caption and the buttons sit right under the photo.
                .frame(maxWidth: .infinity, maxHeight: isTyping ? CGFloat.infinity : nil, alignment: .top)
                .gesture(DragGesture(minimumDistance: 20).onEnded { value in
                    if value.translation.height > 0 { isTyping = false }
                })
            VStack(spacing: 10) {
                if model.captureIsStale, let day = model.captureRound?.day {
                    Text(model.words.staleCapture(day))
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ripple.review.stale")
                }
                TextField("", text: $caption, prompt: Text("Add a caption").foregroundStyle(PondColor.textSecondary))
                    .font(.body)
                    .foregroundStyle(.white)
                    .tint(tint.accent)
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit { isTyping = false }
                    .onChange(of: caption) { model.setCaption(caption) }
                    .padding(.horizontal, PondSpacing.m)
                    .frame(minHeight: 44)
                    .background(PondColor.fill, in: RoundedRectangle(cornerRadius: PondRadius.small, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { isTyping = true }
                    .accessibilityLabel("Caption")
                    .accessibilityIdentifier("ripple.caption")
                if model.captureIsStale {
                    // Photos from a round that has closed cannot be posted: only taken again.
                    Button("Retake", action: retake)
                        .buttonStyle(.pondPrimary)
                        .accessibilityIdentifier("ripple.retake")
                } else {
                    RippleReviewButtons(retake: retake, post: post)
                }
            }
            .padding(.top, PondSpacing.m)
            .padding(.horizontal, PondSpacing.l)
            .padding(.bottom, PondSpacing.m)
            Spacer(minLength: 0)
        }
    }

    private func retake() {
        Haptics.tap()
        isSwapped = false
        isTyping = false
        model.retake()
    }

    private func post() {
        isTyping = false
        model.setCaption(caption)
        if model.post() {
            Haptics.success()
        }
        close()
    }

    // MARK: 39

    private var denied: some View {
        VStack(spacing: 0) {
            // The block's top sits 189 below the bar (visual.md, 39), or less when the screen
            // has no room for that: the space under it takes the rest.
            Spacer(minLength: PondSpacing.xl)
                .frame(maxHeight: 189)
            Circle()
                .fill(PondColor.fill)
                .frame(width: 64, height: 64)
                .overlay {
                    Image(systemName: "camera")
                        .font(.system(size: 30))
                        .foregroundStyle(PondColor.textSecondary)
                }
                .accessibilityHidden(true)
            Text("Ripple needs the camera")
                .font(.title2.bold())
                .foregroundStyle(.white)
                .padding(.top, PondSpacing.l)
            Text("Pond can't use the camera yet. Turn it on in Settings, then come back.")
                .font(.body)
                .foregroundStyle(PondColor.textSecondary)
                .padding(.top, 6)
                .padding(.horizontal, 32 - PondSpacing.l)
            Spacer(minLength: PondSpacing.xl)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            .buttonStyle(.pondPrimary)
            .padding(.bottom, PondSpacing.s)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, PondSpacing.l)
    }
}

/// "Retake" and "Post" side by side, their widths 1 to 1.6.
struct RippleReviewButtons: View {
    let retake: () -> Void
    let post: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            VStack(spacing: 10) {
                postButton
                retakeButton
            }
        }
    }

    private var row: some View {
        RippleRatioRow(spacing: 10, ratio: 1.6) {
            retakeButton
            postButton
        }
    }

    private var retakeButton: some View {
        Button("Retake", action: retake)
            .buttonStyle(.pondSecondary)
            .accessibilityIdentifier("ripple.retake")
    }

    private var postButton: some View {
        Button("Post", action: post)
            .buttonStyle(.pondPrimary)
            .accessibilityIdentifier("ripple.post")
    }
}

/// Two views in a row, the second `ratio` times as wide as the first, together filling the
/// width less the gap.
struct RippleRatioRow: Layout {
    let spacing: CGFloat
    let ratio: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2, let width = proposal.width else {
            return subviews.reduce(CGSize.zero) { size, view in
                let fit = view.sizeThatFits(.unspecified)
                return CGSize(width: size.width + fit.width, height: max(size.height, fit.height))
            }
        }
        let widths = split(width)
        let heights = zip(subviews, widths).map { view, width in
            view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let widths = split(bounds.width)
        var x = bounds.minX
        for (view, width) in zip(subviews, widths) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func split(_ width: CGFloat) -> [CGFloat] {
        let room = max(0, width - spacing)
        let first = room / (1 + ratio)
        return [first, room - first]
    }
}
