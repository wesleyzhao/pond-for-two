import SwiftUI

/// A question with one or two answers that belongs to the page and not over it: the
/// notification ask, the card that offers the invite, "Update Pond in TestFlight".
///
/// The answers are whatever the caller puts in the slots, styled with `.askAnswer`: a
/// `Button`, or a `ShareLink` for the invite. With two, the second is the one that says yes.
struct AskCard<First: View, Second: View>: View {
    let systemImage: String
    let title: String
    let detail: String
    var kind: CardDisc.Kind = .tinted
    private let first: First
    private let second: Second
    private let hasTwo: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Two answers side by side; the second is semibold.
    init(
        systemImage: String, title: String, detail: String, kind: CardDisc.Kind = .tinted,
        @ViewBuilder no: () -> First, @ViewBuilder yes: () -> Second
    ) {
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self.kind = kind
        first = no()
        second = yes()
        hasTwo = true
    }

    var body: some View {
        VStack(spacing: 0) {
            CardLines(systemImage: systemImage, title: title, detail: detail, kind: kind)
                .padding(.vertical, 14)
                .padding(.horizontal, PondSpacing.l)
                .accessibilityElement(children: .combine)
            PondColor.separator.frame(height: PondMetrics.hairline)
            answers
        }
        .background(PondColor.card, in: RoundedRectangle(cornerRadius: PondRadius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: PondRadius.card, style: .continuous))
    }

    @ViewBuilder private var answers: some View {
        if !hasTwo {
            second.buttonStyle(AskAnswerStyle(isMain: true))
        } else if typeSize.isAccessibilitySize {
            // Two answers side by side would each wrap to a column of syllables.
            VStack(spacing: 0) {
                first.buttonStyle(AskAnswerStyle(isMain: false))
                PondColor.separator.frame(height: PondMetrics.hairline)
                second.buttonStyle(AskAnswerStyle(isMain: true))
            }
        } else {
            HStack(spacing: 0) {
                first.buttonStyle(AskAnswerStyle(isMain: false))
                PondColor.separator.frame(width: PondMetrics.hairline)
                second.buttonStyle(AskAnswerStyle(isMain: true))
            }
            // The hairline between the two is as tall as the answers, not as the screen.
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension AskCard where First == EmptyView {
    /// One answer across the card's whole width, semibold.
    init(
        systemImage: String, title: String, detail: String, kind: CardDisc.Kind = .neutral,
        @ViewBuilder answer: () -> Second
    ) {
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self.kind = kind
        first = EmptyView()
        second = answer()
        hasTwo = false
    }
}

/// One answer of an AskCard: words in the tint's accent, across its share of the card.
struct AskAnswerStyle: ButtonStyle {
    /// The answer that says yes, or the only one.
    let isMain: Bool
    @Environment(\.pondTint) private var tint

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(isMain ? .body.weight(.semibold) : .body)
            .foregroundStyle(tint.accent)
            .multilineTextAlignment(.center)
            .padding(.horizontal, PondSpacing.s)
            .padding(.vertical, PondSpacing.s)
            .frame(maxWidth: .infinity, minHeight: PondMetrics.touch, maxHeight: .infinity)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}
