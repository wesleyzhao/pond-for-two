import InstaDuckCore
import PondCore
import SwiftUI

/// One photo, or a horizontally paged set of photos, in a frame of fixed aspect ratio.
struct MediaCarousel: View {
    let photos: [Photo]
    /// width / height of the frame.
    let aspect: CGFloat
    @Binding var page: Int

    @State private var visibleKey: PhotoKey?

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if photos.count == 1 {
                    PhotoImage(photo: photos[0], size: PhotoImage.size(for: photos[0], filling: aspect))
                } else {
                    pager
                }
            }
            .overlay(alignment: .topTrailing) {
                if photos.count > 1 {
                    Text("\(page + 1)/\(photos.count)")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(12)
                        .accessibilityIdentifier("carousel.counter")
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }

    private var pager: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(photos) { photo in
                    PhotoImage(photo: photo, size: PhotoImage.size(for: photo, filling: aspect))
                        .containerRelativeFrame([.horizontal, .vertical])
                        .clipped()
                        .id(photo.key)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $visibleKey)
        .onAppear {
            // Start on the requested page when the post was opened at a later photo.
            if visibleKey == nil, page > 0, page < photos.count {
                visibleKey = photos[page].key
            }
        }
        .onChange(of: visibleKey) { _, key in
            guard let key, let index = photos.firstIndex(where: { $0.key == key }), index != page else { return }
            page = index
        }
    }

    /// Instagram keeps portrait posts no taller than 4:5 and landscape no wider than 1.91:1.
    static func frameAspect(for photo: Photo) -> CGFloat {
        min(max(CGFloat(photo.aspectRatio), 4.0 / 5.0), 1.91)
    }
}

/// The row of dots under a carousel. Shows at most five, shrinking toward the edges like Instagram does.
struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(visibleRange, id: \.self) { index in
                Circle()
                    .fill(index == current ? Theme.link : Color(.systemGray3))
                    .frame(width: 6, height: 6)
                    .scaleEffect(scale(for: index))
            }
        }
        .animation(.easeOut(duration: 0.2), value: current)
        .accessibilityHidden(true)
    }

    private var visibleRange: Range<Int> {
        guard count > 5 else { return 0..<count }
        let start = min(max(current - 2, 0), count - 5)
        return start..<(start + 5)
    }

    private func scale(for index: Int) -> CGFloat {
        guard count > 5 else { return 1 }
        let range = visibleRange
        let isEdge = (index == range.lowerBound && range.lowerBound > 0) || (index == range.upperBound - 1 && range.upperBound < count)
        return isEdge && index != current ? 0.6 : 1
    }
}
