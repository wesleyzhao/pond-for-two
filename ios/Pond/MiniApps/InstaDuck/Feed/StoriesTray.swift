import InstaDuckCore
import PondCore
import SwiftUI

/// The row of story circles above the feed.
struct StoriesTray: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        if !model.reels.isEmpty {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(model.reels) { reel in
                        Button {
                            router.play(reel, among: model.reels)
                        } label: {
                            VStack(spacing: 5) {
                                AvatarView(photo: reel.cover, size: 66, ring: model.isSeen(reel) ? .seen : .unseen)
                                // The circles keep their width, so the label under one stops
                                // growing while a short date still fits.
                                Text(Self.trayTitle(reel.title))
                                    .scaledFont(size: 11.5, upTo: .xxxLarge)
                                    .foregroundStyle(model.isSeen(reel) ? .secondary : .primary)
                                    .lineLimit(1)
                                    .frame(width: 78)
                            }
                        }
                        .buttonStyle(PlainPressStyle())
                        .accessibilityLabel("\(reel.title) story")
                        .accessibilityIdentifier("story.\(reel.kind.rawValue)")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .bottom) { Theme.hairline.frame(height: 0.5) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("stories.tray")
        }
    }

    private static let monthNames: Set<Substring> = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// A title that is a date loses its year to the ellipsis under a circle: "December 2025"
    /// and "November 7, 2026" do not fit, "Dec 2025" and "Nov 7, 2026" do. Names stay whole.
    private static func trayTitle(_ title: String) -> String {
        let words = title.split(separator: " ", maxSplits: 1)
        guard words.count == 2, monthNames.contains(words[0]), words[1].first?.isNumber == true else {
            return title
        }
        return "\(words[0].prefix(3)) \(words[1])"
    }
}
