import SwiftUI

/// The heart on something your partner made: a photo, an answer. One per item.
struct HeartButton: View {
    let isOn: Bool
    /// What VoiceOver says: "Heart Miles's photo".
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.soft()
            action()
        } label: {
            Image(systemName: isOn ? "heart.fill" : "heart")
                .font(.system(size: 24))
                .foregroundStyle(isOn ? Theme.like : PondColor.textPrimary)
                .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// On your own item, once your partner has hearted it: a small heart and "from Miles". It is
/// not a button; you cannot heart what you made. Nothing is drawn until they have.
struct HeartMarker: View {
    /// Your partner's name.
    let name: String
    /// The heart alone, where two long names leave no room for the words.
    var isCompact = false

    var body: some View {
        HStack(spacing: PondSpacing.xs) {
            Image(systemName: "heart.fill")
                .font(.system(size: 14))
                .foregroundStyle(Theme.like)
            if !isCompact {
                Text("from \(name)")
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) hearted this")
    }
}
