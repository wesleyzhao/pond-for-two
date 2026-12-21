import InstaDuckCore
import PondCore
import SwiftUI

/// The comment thread of one post, with the field for adding to it.
struct CommentsSheet: View {
    let target: CommentsTarget
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @State private var draft = ""
    /// Set when I post, so the thread follows my comment once the model hands it back.
    @State private var followsNewest = false
    @FocusState private var fieldFocused: Bool

    private static let quickEmoji = ["❤️", "🙌", "🔥", "👏", "😢", "😍", "😮", "😂"]

    private var canPost: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            thread
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composer
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comments.sheet")
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
        // One colour for the sheet, the list and the composer, so rows scroll cleanly under the field.
        .presentationBackground(Color(.systemBackground))
        .onAppear {
            if target.focusInput { fieldFocused = true }
        }
    }

    private var header: some View {
        Text("Comments")
            .scaledFont(size: 15, weight: .semibold)
            .frame(maxWidth: .infinity)
            .padding(.top, 26)
            .padding(.bottom, 14)
            .overlay(alignment: .bottom) { Theme.hairline.frame(height: 0.5) }
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Thread

    private var thread: some View {
        let comments = model.social.comments(for: target.photos)
        let ids = comments.map(\.id)
        return ScrollViewReader { proxy in
            Group {
                if comments.isEmpty {
                    emptyState
                } else {
                    list(of: comments)
                }
            }
            // Comments from the other phone slide in where they belong without moving what is being read.
            .animation(.easeOut(duration: 0.25), value: ids)
            .onChange(of: ids) { _, ids in
                guard followsNewest, let last = ids.last else { return }
                followsNewest = false
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }

    private func list(of comments: [Comment]) -> some View {
        List {
            ForEach(comments) { comment in
                let isMine = comment.author == model.me
                CommentRow(comment: comment)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 6))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing) {
                        if isMine {
                            // No destructive role: the row leaves when the model drops the comment,
                            // not on the list's own guess.
                            Button {
                                model.deleteComment(comment.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(Theme.like)
                        }
                    }
                    .contextMenu {
                        if isMine {
                            Button(role: .destructive) {
                                model.deleteComment(comment.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("No comments yet")
                .scaledFont(size: 20, weight: .semibold)
            Text("Start the conversation.")
                .scaledFont(size: 14)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("comments.empty")
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 0) {
            Theme.hairline.frame(height: 0.5)
            HStack(spacing: 0) {
                ForEach(Array(Self.quickEmoji.enumerated()), id: \.offset) { index, emoji in
                    Button {
                        Haptics.soft()
                        draft += emoji
                    } label: {
                        Text(emoji)
                            .font(.system(size: 26))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainPressStyle())
                    .accessibilityIdentifier("comments.emoji.\(index)")
                }
            }
            .padding(.horizontal, 8)
            HStack(alignment: .bottom, spacing: 10) {
                AvatarView(
                    photo: spaceModel.me?.avatarKey.flatMap(model.library.photo(for:)),
                    initials: Format.initials(spaceModel.me?.name ?? ""), size: 32
                )
                .padding(.bottom, 4)
                field
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .background(Color(.systemBackground))
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(prompt, text: $draft, axis: .vertical)
                .scaledFont(size: 14)
                .lineLimit(1...5)
                .focused($fieldFocused)
                .accessibilityIdentifier("comments.field")
            if canPost {
                Button {
                    post()
                } label: {
                    Text("Post")
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.link)
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityIdentifier("comments.post")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        // A capsule while the draft is one line; the same corners once it grows.
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color(.separator), lineWidth: 1) }
        // The whole outline is the field, not only the line of text inside it.
        .contentShape(Rectangle())
        .onTapGesture { fieldFocused = true }
    }

    private var prompt: String {
        spaceModel.partner.map { "Add a comment for \($0.name)…" } ?? "Add a comment…"
    }

    private func post() {
        guard canPost else { return }
        model.addComment(draft, on: target.photo)
        draft = ""
        followsNewest = true
        Haptics.tap()
    }
}

/// One comment: who said it and when, what they said, and its heart.
private struct CommentRow: View {
    let comment: Comment
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel

    private var isLiked: Bool { model.social.isCommentLiked(comment.id) }

    var body: some View {
        let author = spaceModel.member(comment.author)
        HStack(alignment: .top, spacing: 12) {
            AvatarView(
                photo: author?.avatarKey.flatMap(model.library.photo(for:)),
                initials: Format.initials(author?.name ?? ""), size: 32
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(author?.handle ?? comment.author.rawValue)
                        .scaledFont(size: 13, weight: .semibold)
                        .lineLimit(1)
                    Text(Format.ago(comment.createdAt))
                        .scaledFont(size: 12)
                        .foregroundStyle(.secondary)
                }
                Text(comment.text)
                    .scaledFont(size: 14)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            likeButton
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment.row")
    }

    private var likeButton: some View {
        let likes = model.social.commentLikers(of: comment.id).count
        return Button {
            if !isLiked { Haptics.like() }
            model.setCommentLiked(!isLiked, comment: comment.id)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 13))
                    .foregroundStyle(isLiked ? Theme.like : Color.secondary)
                    .symbolEffect(.bounce, value: isLiked)
                if likes > 0 {
                    Text(Format.count(likes))
                        .scaledFont(size: 11)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)
            // Wider and taller than the glyph, so the heart is easy to hit.
            .frame(width: 40)
            .frame(minHeight: 40, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel(isLiked ? "Unlike comment" : "Like comment")
        .accessibilityValue(likes > 0 ? Format.plural(likes, "like") : "")
        .accessibilityIdentifier("comment.like")
    }
}
