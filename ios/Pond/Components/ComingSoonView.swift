import SwiftUI

/// The whole screen of a mini app this build names and does not have yet: its bar, what it
/// will be in two lines, and one card that says it is on its way. Nothing on it can be
/// tapped except the Pond button: a control that does nothing would be a broken promise.
struct ComingSoonView: View {
    /// The mini app's name: "Ripple".
    let title: String
    /// Its line from PLAN's Names table: "One photo a day, together".
    let tagline: String
    /// The card's glyph, the mini app's own.
    let systemImage: String
    /// What it will do, in a sentence, for the card.
    let detail: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PondSpacing.l) {
                    StateHeader(title: tagline, subtitle: "\(title) isn't in this version of Pond yet.")
                    InfoCard(systemImage: systemImage, title: "Coming soon", detail: detail, kind: .tinted)
                        .accessibilityIdentifier("comingSoon")
                        .padding(.horizontal, PondSpacing.l)
                }
                .padding(.bottom, PondSpacing.xl)
            }
            .background(PondColor.background)
            .miniAppBar(title)
        }
    }
}
