import PondCore
import SwiftUI

/// The ring around an avatar that opens a story.
enum AvatarRing {
    case none, unseen, seen
}

/// A round avatar: a picture when there is one, otherwise initials on the sunrise gradient.
///
/// The picture is whatever view the caller has for it, drawn `size` points wide and high and
/// clipped to the circle. A mini app with pictures of its own adds an initializer that takes
/// its own kind (the photo feed's is `AvatarView(photo:)`).
struct AvatarView<Picture: View>: View {
    var initials: String
    var size: CGFloat
    var ring: AvatarRing
    var picture: Picture?

    init(initials: String = "", size: CGFloat = 32, ring: AvatarRing = .none, picture: Picture?) {
        self.initials = initials
        self.size = size
        self.ring = ring
        self.picture = picture
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 0.5) }
            .padding(ring == .none ? 0 : ringGap + ringWidth)
            .overlay {
                switch ring {
                case .none: EmptyView()
                case .unseen: Circle().strokeBorder(Theme.sunrise, lineWidth: ringWidth)
                case .seen: Circle().strokeBorder(Theme.seenRing, lineWidth: 1)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let picture {
            picture
        } else {
            ZStack {
                Theme.sunrise
                Text(initials.prefix(2).uppercased())
                    .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }

    private var ringWidth: CGFloat { size >= 56 ? 2.5 : 2 }
    private var ringGap: CGFloat { size >= 56 ? 3 : 2 }
}

/// Members' pictures, as the shell has them: from the first mini app that has one (the photo
/// feed's), or none. The shell hands this to every mini app's screens, so a member looks the
/// same everywhere in Pond.
struct MemberPictures {
    /// A member's picture `size` points wide, or nil for initials.
    var draw: @MainActor (Member, CGFloat) -> AnyView?

    /// No pictures: every avatar is initials.
    static let none = MemberPictures { _, _ in nil }
}

private struct MemberPicturesKey: EnvironmentKey {
    static let defaultValue = MemberPictures.none
}

extension EnvironmentValues {
    /// Members' pictures, from the shell (`MemberPictures`).
    var memberPicture: MemberPictures {
        get { self[MemberPicturesKey.self] }
        set { self[MemberPicturesKey.self] = newValue }
    }
}

/// A member's avatar: their picture from the shell, or their initials.
struct MemberAvatar: View {
    /// The member, or nil when only a name is known: then initials.
    let member: Member?
    /// The name the initials come from.
    let name: String
    var size: CGFloat = 32
    @Environment(\.memberPicture) private var pictures

    var body: some View {
        AvatarView(initials: Format.initials(name), size: size, picture: member.flatMap { pictures.draw($0, size) })
    }
}
