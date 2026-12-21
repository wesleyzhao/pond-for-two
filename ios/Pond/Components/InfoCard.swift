import SwiftUI

/// The disc at the leading end of an InfoCard or an AskCard: 44 points with a 22-point glyph.
struct CardDisc: View {
    enum Kind {
        /// A plain fact: grey on the card.
        case neutral
        /// A fact in the mini app's own colour.
        case tinted
        /// Something is really behind it: the mini app's fill with a white glyph.
        case sealed
    }

    let systemImage: String
    var kind: Kind = .neutral
    @Environment(\.pondTint) private var tint

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 22))
            .foregroundStyle(ink)
            .frame(width: 44, height: 44)
            .background(surface, in: Circle())
            .accessibilityHidden(true)
    }

    private var ink: Color {
        switch kind {
        case .neutral: PondColor.textSecondary
        case .tinted: tint.accent
        case .sealed: tint.onFill
        }
    }

    private var surface: Color {
        switch kind {
        case .neutral: PondColor.fillOnCard
        case .tinted: tint.wash
        case .sealed: tint.fill
        }
    }
}

/// One calm fact that is not an action: a disc, a line and a quieter line, on a card. It
/// never has a chevron and is not a button.
struct InfoCard: View {
    let systemImage: String
    let title: String
    let detail: String
    var kind: CardDisc.Kind = .neutral
    @Environment(\.pondTint) private var tint

    var body: some View {
        CardLines(systemImage: systemImage, title: title, detail: detail, kind: kind)
            .padding(.vertical, 14)
            .padding(.horizontal, PondSpacing.l)
            // A sealed card is the wash itself, so the lock's disc has something to sit on.
            .background(kind == .sealed ? tint.wash : PondColor.card, in: RoundedRectangle(cornerRadius: PondRadius.card, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

extension InfoCard {
    /// Stands in for an item a newer build made and this one cannot read. Never a button.
    static var needsUpdate: InfoCard {
        InfoCard(
            systemImage: "arrow.down.circle", title: "Update Pond to see this",
            detail: "It was made with a newer version of Pond."
        )
    }
}

/// The row an InfoCard and an AskCard share: the disc, then the two lines.
struct CardLines: View {
    let systemImage: String
    let title: String
    let detail: String
    var kind: CardDisc.Kind = .neutral
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes the disc goes above the words: beside them it would leave
        // a column a few letters wide.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PondSpacing.s))
            : AnyLayout(HStackLayout(alignment: .center, spacing: PondSpacing.m))
        layout {
            CardDisc(systemImage: systemImage, kind: kind)
            VStack(alignment: .leading, spacing: PondSpacing.hair) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(PondColor.textPrimary)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
