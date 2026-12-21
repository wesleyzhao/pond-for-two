import SwiftUI

/// A small label for a fact. It is not a control and does not look like one: no chevron, no
/// fill colour.
struct Chip: View {
    enum Kind {
        /// On the canvas or a card: "Home", "Sending…".
        case neutral
        /// In the mini app's wash: "Miles has answered".
        case tinted
        /// On a wash, where the wash itself is the colour: "Scaled", "You were here".
        case onWash
        /// Over a photo: nearly opaque, so the words read over anything.
        case onPhoto
    }

    let text: String
    var systemImage: String?
    var kind: Kind = .neutral
    @Environment(\.pondTint) private var tint

    init(_ text: String, systemImage: String? = nil, kind: Kind = .neutral) {
        self.text = text
        self.systemImage = systemImage
        self.kind = kind
    }

    var body: some View {
        HStack(spacing: PondSpacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(kind == .tinted ? tint.onWash : PondColor.textPrimary)
        .padding(.vertical, PondSpacing.xs)
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .background(surface, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var surface: Color {
        switch kind {
        case .neutral: PondColor.fill
        case .tinted: tint.wash
        case .onWash: PondColor.background
        case .onPhoto: PondColor.chipOnPhoto
        }
    }
}
