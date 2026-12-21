import InstaDuckCore
import PondCore
import SwiftUI

/// One post: who and where, the photos, the action row, likes, caption, comments and date.
struct PostCell: View {
    let post: Post
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var textSetting
    @State private var page: Int
    @State private var burst = 0
    @State private var captionExpanded = false
    @State private var editingCaption = false

    /// `opening` is the photo to land on, for a post opened from a tile deeper in its carousel.
    init(post: Post, opening: PhotoKey? = nil) {
        self.post = post
        _page = State(initialValue: opening.flatMap { key in post.photos.firstIndex { $0.key == key } } ?? 0)
    }

    private var keys: [PhotoKey] { post.photos.map(\.key) }
    private var currentPhoto: Photo { post.photos[min(page, post.photos.count - 1)] }
    private var isLiked: Bool { model.isLiked(post) }
    private var isSaved: Bool { model.isSaved(post) }
    private var handle: String { spaceModel.space?.handle ?? "instaduck" }
    /// The size of the likes, caption and comment lines, which mix weights within one line.
    private var lineSize: CGFloat { TextSize.scaled(14, at: textSetting) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = post.reason {
                Label(Format.reason(reason), systemImage: "sparkles")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .accessibilityIdentifier("post.reason")
            }
            header
            MediaCarousel(photos: post.photos, aspect: MediaCarousel.frameAspect(for: post.photos[0]), page: $page)
                .overlay { HeartBurst(trigger: burst) }
                .onTapGesture(count: 2) { doubleTap() }
                .accessibilityIdentifier("post.media")
            actions
            details
        }
        .padding(.bottom, 16)
        .sheet(isPresented: $editingCaption) {
            CaptionEditor(post: post)
                .feedModels(model, spaceModel, router)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("post")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            AvatarView(
                photo: spaceModel.space?.avatarKey.flatMap(model.library.photo(for:)),
                initials: Format.initials(spaceModel.space?.name ?? ""), size: 32
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(handle)
                    .scaledFont(size: 13, weight: .semibold)
                if let place = post.place {
                    Button {
                        router.push(.collection(.place(place)))
                    } label: {
                        Text(place)
                            .scaledFont(size: 11.5)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .buttonStyle(PlainPressStyle())
                    .accessibilityIdentifier("post.place")
                }
            }
            Spacer(minLength: 8)
            menu
        }
        .padding(.leading, 12)
        // The menu button is 44 tall, so this is still 52 until larger text needs more.
        .padding(.vertical, 4)
        .frame(minHeight: 52)
    }

    private var menu: some View {
        Menu {
            // A collection is one photo from each of several days and has no caption of its
            // own: one written here would land on a single day's post instead.
            if post.kind != .collection {
                Button {
                    editingCaption = true
                } label: {
                    Label("Edit caption", systemImage: "pencil")
                }
            }
            Button {
                toggleSave()
            } label: {
                Label(isSaved ? "Remove from saved" : "Save", systemImage: isSaved ? "bookmark.slash" : "bookmark")
            }
            if let place = post.place {
                Button {
                    router.push(.collection(.place(place)))
                } label: {
                    Label("More from \(place)", systemImage: "mappin.and.ellipse")
                }
            }
            Divider()
            Button {
                let key = currentPhoto.key
                Task { try? await spaceModel.updateSpace(SpacePatch(avatarKey: key)) }
            } label: {
                Label("Use as our profile photo", systemImage: "person.2.circle")
            }
            Button {
                let key = currentPhoto.key
                Task { try? await spaceModel.updateMe(MemberPatch(avatarKey: key)) }
            } label: {
                Label("Use as my photo", systemImage: "person.crop.circle")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("post.menu")
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 16) {
            Button {
                toggleLike()
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .foregroundStyle(isLiked ? Theme.like : .primary)
                    .symbolEffect(.bounce, value: isLiked)
            }
            .accessibilityLabel(isLiked ? "Unlike" : "Like")
            .accessibilityIdentifier("post.like")

            Button {
                router.openComments(for: post, on: currentPhoto.key)
            } label: {
                Image(systemName: "message")
            }
            .accessibilityLabel("Comment")
            .accessibilityIdentifier("post.comment")

            if let url = ImageURL.url(for: currentPhoto, .fit(width: 2048)), url.scheme?.hasPrefix("http") == true {
                ShareLink(item: url) {
                    Image(systemName: "paperplane")
                }
                .accessibilityLabel("Share")
            }

            Spacer()

            Button {
                toggleSave()
            } label: {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
            }
            .accessibilityLabel(isSaved ? "Remove from saved" : "Save")
            .accessibilityIdentifier("post.save")
        }
        .font(.system(size: 23))
        .foregroundStyle(.primary)
        .buttonStyle(PlainPressStyle())
        .frame(height: 46)
        .overlay {
            if post.photos.count > 1 {
                PageDots(count: post.photos.count, current: page)
            }
        }
        .padding(.horizontal, 14)
    }

    // MARK: Likes, caption, comments, date

    private var details: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let likedBy {
                Text(likedBy)
                    .accessibilityIdentifier("post.likedBy")
            }
            if let caption, !caption.isEmpty {
                Text(AttributedString.line(bold: handle, caption, size: lineSize))
                    .lineLimit(captionExpanded ? nil : 2)
                    .onTapGesture { captionExpanded.toggle() }
                    .accessibilityIdentifier("post.caption")
            }
            commentsPreview
            Text(dateLine)
                .scaledFont(size: 12)
                .foregroundStyle(.secondary)
                .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
    }

    /// What the couple wrote, or else the generated line. Not for a collection: a caption on
    /// one of its photos was written for that day's post and says nothing about the others.
    private var caption: String? {
        post.kind == .collection ? post.caption : model.caption(for: post)
    }

    private var likedBy: AttributedString? {
        let names = model.social.likers(of: keys).map { spaceModel.member($0)?.handle ?? $0.rawValue }
        guard let first = names.first else { return nil }
        var runs: [(String, Bool)] = [("Liked by ", false), (first, true)]
        if names.count == 2 {
            runs += [(" and ", false), (names[1], true)]
        } else if names.count > 2 {
            runs += [(" and ", false), (Format.plural(names.count - 1, "other"), true)]
        }
        return AttributedString.runs(runs, size: lineSize)
    }

    @ViewBuilder private var commentsPreview: some View {
        let comments = model.social.comments(for: keys)
        if let latest = comments.last {
            Button {
                router.openComments(for: post, on: currentPhoto.key)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    if comments.count > 1 {
                        Text("View all \(comments.count) comments")
                            .scaledFont(size: 14)
                            .foregroundStyle(.secondary)
                    }
                    Text(AttributedString.line(
                        bold: spaceModel.member(latest.author)?.handle ?? latest.author.rawValue, latest.text, size: lineSize
                    ))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(PlainPressStyle())
            .accessibilityIdentifier("post.comments")
        }
    }

    private var dateLine: String {
        guard post.kind == .collection, let last = post.photos.last else { return Format.postDate(post.photos[0]) }
        let first = post.photos[0].localDay.monthTitle
        let latest = last.localDay.monthTitle
        return first == latest ? first : "\(first) – \(latest)"
    }

    // MARK: Behaviour

    private func doubleTap() {
        burst += 1
        Haptics.like()
        if !isLiked {
            model.setLike(true, photos: keys, tapped: currentPhoto.key)
        }
    }

    private func toggleLike() {
        if !isLiked { Haptics.like() }
        model.setLike(!isLiked, photos: keys, tapped: currentPhoto.key)
    }

    private func toggleSave() {
        Haptics.tap()
        model.setSaved(!isSaved, photos: keys)
    }
}

/// A sheet for writing or clearing a post's caption.
struct CaptionEditor: View {
    let post: Post
    @Environment(InstaDuckModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    /// The photo that holds the caption today, or the first one when nobody wrote one yet.
    private var target: PhotoKey {
        post.photos.map(\.key).first { model.social.caption(for: [$0]) != nil } ?? post.photos[0].key
    }

    var body: some View {
        NavigationStack {
            HStack(alignment: .top, spacing: 12) {
                PhotoImage(photo: post.photos[0], size: .cropped(points: 64, aspect: 1))
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                TextField("Write a caption…", text: $text, axis: .vertical)
                    .scaledFont(size: 15)
                    .lineLimit(3...10)
                    .focused($focused)
                    .accessibilityIdentifier("caption.field")
            }
            .padding(16)
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle("Caption")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.setCaption(text, on: target)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(Theme.link)
                    .accessibilityIdentifier("caption.done")
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            text = model.social.caption(for: post.photos.map(\.key)) ?? ""
            focused = true
        }
    }
}
