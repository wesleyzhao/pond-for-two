import InstaDuckCore
import PondCore
import SwiftUI

/// The three-column grid of square tiles used by the profile and every collection.
/// It does not scroll by itself: callers place it inside their own scroll view.
struct PostGrid: View {
    let tiles: [PostTile]
    let onTap: (PostTile) -> Void

    private static let spacing: CGFloat = 1.5
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: PostGrid.spacing), count: 3)

    var body: some View {
        // Every tile asks for the same rendition, so a photo seen in one grid is cached for all.
        let side = PhotoImage.screenWidth / 3
        LazyVGrid(columns: Self.columns, spacing: Self.spacing) {
            ForEach(tiles) { tile in
                Button {
                    onTap(tile)
                } label: {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            PhotoImage(photo: tile.photo, size: .cropped(points: side, aspect: 1))
                        }
                        .clipped()
                        .overlay(alignment: .topTrailing) {
                            if tile.isCarousel {
                                Image(systemName: "square.fill.on.square.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                    .padding(7)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityLabel(label(for: tile))
                .accessibilityIdentifier("grid.tile")
            }
        }
    }

    private func label(for tile: PostTile) -> String {
        let count = tile.isCarousel ? "\(tile.post.photos.count) photos" : "Photo"
        return "\(count), \(tile.photo.localDay.title)"
    }
}
