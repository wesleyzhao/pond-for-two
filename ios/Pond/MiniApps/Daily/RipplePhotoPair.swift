import DailyCore
import PondCore
import SwiftUI
import UIKit

// Ripple's two photos side by side (docs/design/visual.md, 9.10) and the captions under them
// (9.11). The words come from DailyCore (`DailyWords.halves`, `DailyWords.timings`); these
// views only draw them.

/// One photo of a post, loaded through the model: from the phone while the post is on its
/// way, otherwise from the records layer, which keeps what it fetched.
struct RipplePhoto: View {
    let model: DailyModel
    let id: UUID
    @State private var image: UIImage?

    var body: some View {
        // Sized by its container, never by the photo: the photo fills the space it is given
        // from an overlay, and what reaches outside is cut off.
        PondColor.fillOnCard
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: id) {
                if let cached = RipplePhotoCache.image(for: id) {
                    image = cached
                    return
                }
                guard let data = await model.photo(id), let loaded = UIImage(data: data) else { return }
                RipplePhotoCache.keep(loaded, for: id)
                withAnimation(PondMotion.fadeIn) { image = loaded }
            }
    }
}

/// The photos shown since launch, so the root, a day and the calendar do not decode the same
/// bytes again. Photos never change under their ids.
@MainActor
enum RipplePhotoCache {
    private static var images: [UUID: UIImage] = [:]

    static func image(for id: UUID) -> UIImage? { images[id] }

    static func keep(_ image: UIImage, for id: UUID) {
        if images.count > 120 { images.removeAll() }
        images[id] = image
    }
}

/// The two halves, you on the left, each 3:4, 2 points apart.
struct RipplePhotoPair: View {
    let model: DailyModel
    let view: DailyRoundView
    let halves: (mine: DailyHalf, theirs: DailyHalf)
    /// What rides on your photo while it is on its way.
    let chip: (text: String, systemImage: String?)?
    @State private var isRevealed = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: PondSpacing.hair) {
            half(halves.mine, isMine: true)
                .overlay(alignment: .bottom) {
                    if let chip {
                        Chip(chip.text, systemImage: chip.systemImage, kind: .onPhoto)
                            .padding(.bottom, 10)
                    }
                }
            half(halves.theirs, isMine: false)
        }
        .onAppear { revealIfFirstLook() }
        .onChange(of: view.phase) { revealIfFirstLook() }
        .onChange(of: model.isSeen) { revealIfFirstLook() }
    }

    @ViewBuilder private func half(_ half: DailyHalf, isMine: Bool) -> some View {
        let name = isMine ? "Your photo" : "\(model.words.partner)'s photo"
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                switch half {
                case let .photo(post):
                    RipplePhotoHalf(model: model, post: post, spokenName: name)
                        .blur(radius: isRevealed || reduceMotion ? 0 : 20)
                        .opacity(isRevealed || !reduceMotion ? 1 : 0)
                case let .call(title, line):
                    RippleStateHalf(kind: .call, title: title, line: line)
                case let .sealed(title, line):
                    RippleStateHalf(kind: .sealed, title: title, line: line)
                case let .waiting(title, line):
                    RippleStateHalf(kind: .waiting, title: title, line: line)
                case let .empty(title, line):
                    RippleStateHalf(kind: .empty, title: title, line: line)
                case .needsUpdate:
                    RippleStateHalf(kind: .needsUpdate, title: "Can't show this photo", line: half.spoken)
                }
            }
            .clipShape(Rectangle())
    }

    /// The first look at a pair you both posted sharpens out of a blur (section 7); with
    /// Reduce Motion it fades in. It waits, blurred, until Ripple can be seen: the shell keeps
    /// a mini app's screen alive behind another one, and the model counts a look only while
    /// Ripple is in front (`DailyModel.isSeen`). Later looks show the pair at once.
    private func revealIfFirstLook() {
        guard model.isFirstLook(view) else {
            isRevealed = true
            return
        }
        isRevealed = false
        guard model.isSeen else { return }
        let day = view.day
        Task { @MainActor in
            await Task.yield()
            guard model.markSeen(day) else { return }
            withAnimation(reduceMotion ? PondMotion.crossFade : .easeOut(duration: PondMotion.reveal)) {
                isRevealed = true
            }
            Haptics.success()
        }
    }
}

/// A half with a photo: the back photo, the front one inset at the top leading corner. A tap
/// on the inset swaps the two.
struct RipplePhotoHalf: View {
    let model: DailyModel
    let post: DailyPost
    /// "Your photo", "Miles's photo".
    let spokenName: String
    @State private var isSwapped = false

    var body: some View {
        RipplePhoto(model: model, id: isSwapped ? post.front : post.back)
            .overlay(alignment: .topLeading) {
                Button {
                    Haptics.tap()
                    isSwapped.toggle()
                } label: {
                    RipplePhoto(model: model, id: isSwapped ? post.back : post.front)
                        .frame(width: 56, height: 75)
                        .clipShape(RoundedRectangle(cornerRadius: PondRadius.small, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: PondRadius.small, style: .continuous)
                                .strokeBorder(PondColor.insetEdge, lineWidth: 2.5)
                        }
                        .insetShadow()
                }
                .buttonStyle(PlainPressStyle())
                .padding(10)
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(post.caption.map { "\(spokenName), \($0)" } ?? spokenName)
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: "Swap front and back") { isSwapped.toggle() }
    }
}

/// A half without a photo: what stands in for it (9.10).
struct RippleStateHalf: View {
    enum Kind {
        case call, sealed, waiting, empty, needsUpdate
    }

    let kind: Kind
    let title: String
    let line: String
    @Environment(\.pondTint) private var tint
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        ZStack {
            surface
            VStack(spacing: 0) {
                disc
                    .padding(.bottom, isLarge ? PondSpacing.s : PondSpacing.xl)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PondColor.textPrimary)
                    .padding(.bottom, 3)
                // Two lines kept, so two halves side by side line up; four at the largest
                // sizes, where two would cut the line off.
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .lineLimit(isLarge ? 4 : 2, reservesSpace: true)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, PondSpacing.m)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind == .call ? "Your photo. \(line)." : "\(title). \(line)")
    }

    private var surface: Color {
        switch kind {
        case .call, .sealed: tint.wash
        case .waiting, .empty, .needsUpdate: PondColor.card
        }
    }

    @ViewBuilder private var disc: some View {
        switch kind {
        case .call:
            RippleCallRing()
        case .sealed:
            Circle()
                .fill(tint.fill)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tint.onFill)
                }
        case .waiting, .empty, .needsUpdate:
            Circle()
                .fill(PondColor.fillOnCard)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: glyph)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(PondColor.textSecondary)
                }
        }
    }

    private var glyph: String {
        switch kind {
        case .waiting: "hourglass"
        case .needsUpdate: "arrow.down.circle"
        default: "minus"
        }
    }
}

/// The call on your half while the round is due: a ring with the camera, and two fainter
/// rings outside it that breathe (section 7). Still with Reduce Motion.
struct RippleCallRing: View {
    @Environment(\.pondTint) private var tint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOut = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.accent.opacity(0.2), lineWidth: 2)
                .frame(width: 84, height: 84)
                .scaleEffect(isOut ? 1 : 0.94)
            Circle()
                .stroke(tint.accent.opacity(0.45), lineWidth: 2)
                .frame(width: 66, height: 66)
                .scaleEffect(isOut ? 1 : 0.96)
            Circle()
                .stroke(tint.accent, lineWidth: 2.5)
                .frame(width: 48, height: 48)
            Image(systemName: "camera")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint.accent)
        }
        // The outer rings are drawn past the 48 points the layout keeps for the disc.
        .frame(width: 48, height: 48)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: PondMotion.callBreath / 2).repeatForever(autoreverses: true)) {
                isOut = true
            }
        }
    }
}

/// Who, when and what under each half (9.11).
struct RippleCaptions: View {
    let model: DailyModel
    let view: DailyRoundView
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let timings = model.words.timings(for: view)
        HStack(alignment: .top, spacing: PondSpacing.m) {
            column(isMine: true, timing: timings.mine, caption: view.phase.mine?.caption)
            column(isMine: false, timing: timings.theirs, caption: view.phase.theirs?.caption)
        }
        .padding(.horizontal, PondSpacing.l)
    }

    private var isTogether: Bool {
        if case .together = view.phase { return true }
        return false
    }

    private func column(isMine: Bool, timing: DailyTiming, caption: String?) -> some View {
        let name = isMine ? "You" : model.words.partner
        return VStack(alignment: .leading, spacing: PondSpacing.hair) {
            if typeSize.isAccessibilitySize {
                nameRow(name, isMine: isMine)
                heart(isMine: isMine)
            } else {
                HStack(spacing: PondSpacing.xs) {
                    nameRow(name, isMine: isMine)
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        heart(isMine: isMine)
                        heart(isMine: isMine, isCompact: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: PondMetrics.touch)
            }
            if let text = timing.text {
                timingLabel(timing, text: text)
            }
            if let caption {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nameRow(_ name: String, isMine: Bool) -> some View {
        HStack(spacing: 6) {
            MemberAvatar(member: isMine ? model.myself : model.partner, name: isMine ? model.myself.name : model.words.partner, size: 20)
                .fixedSize()
                .accessibilityHidden(true)
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PondColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(minHeight: typeSize.isAccessibilitySize ? PondMetrics.touch : nil)
    }

    @ViewBuilder private func heart(isMine: Bool, isCompact: Bool = false) -> some View {
        if isTogether {
            if isMine {
                if model.partnerHearted(view.day) {
                    HeartMarker(name: model.words.partner, isCompact: isCompact)
                        .fixedSize()
                }
            } else {
                HeartButton(isOn: model.hasHearted(view.day), label: "Heart \(model.words.partner)'s photo") {
                    model.toggleHeart(on: view.day)
                }
                .fixedSize()
            }
        }
    }

    private func timingLabel(_ timing: DailyTiming, text: String) -> some View {
        RippleTimingLabel(timing: timing, text: text)
    }
}

/// "On time" in the accent with a check; "24 min late" with a clock; "Not yet".
struct RippleTimingLabel: View {
    let timing: DailyTiming
    let text: String
    @Environment(\.pondTint) private var tint

    var body: some View {
        HStack(spacing: PondSpacing.xs) {
            switch timing {
            case .onTime:
                Image(systemName: "checkmark")
                    .accessibilityHidden(true)
            case .late:
                Image(systemName: "clock")
                    .accessibilityHidden(true)
            case .notYet, .hidden:
                EmptyView()
            }
            Text(text)
        }
        .font(timing == .onTime ? .footnote.weight(.semibold) : .footnote)
        .foregroundStyle(timing == .onTime ? tint.accent : PondColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
