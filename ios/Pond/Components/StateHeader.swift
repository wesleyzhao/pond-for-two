import SwiftUI

/// Says what state today's round is in, in words, at the top of a root: one bold line and a
/// quieter one under it.
struct StateHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: PondSpacing.xs) {
            Text(title)
                .font(.title.bold())
                .foregroundStyle(PondColor.textPrimary)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(PondColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PondSpacing.l)
        .padding(.top, 10)
        // One element with both lines, so VoiceOver reads the state in one go.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
