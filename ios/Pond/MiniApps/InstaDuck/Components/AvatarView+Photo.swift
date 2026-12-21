import InstaDuckCore
import SwiftUI

extension AvatarView where Picture == PhotoImage {
    /// An avatar from one of the album's photos, cropped around its faces. Initials when
    /// there is no photo.
    init(photo: Photo?, initials: String = "", size: CGFloat = 32, ring: AvatarRing = .none) {
        self.init(
            initials: initials, size: size, ring: ring,
            picture: photo.map { PhotoImage(photo: $0, size: .cropped(points: size, aspect: 1)) }
        )
    }
}
