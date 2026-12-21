import InstaDuckCore
import PondCore
import SwiftUI

/// What the other member liked and said, newest first, split after the newest item this screen
/// had shown before.
struct ActivityView: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    /// `lastSeenActivity` as it was when the screen opened. Opening marks everything seen, so
    /// the split between "New" and "Earlier" has to remember where it stood.
    @State private var seenBefore: Date? = nil
    @State private var hasOpened = false

    private var cutoff: Date? {
        hasOpened ? seenBefore : model.lastSeenActivity
    }

    /// Activity whose photo is still in the library.
    private var entries: [ActivityEntry] {
        model.social.activity().compactMap { item in
            model.library.photo(for: item.photo).map { ActivityEntry(item: item, photo: $0) }
        }
    }

    var body: some View {
        let entries = self.entries
        // Newest first, so everything new is at the front.
        let newCount = cutoff.map { seen in entries.prefix { $0.item.at > seen }.count } ?? entries.count
        ScrollView {
            LazyVStack(spacing: 0) {
                if entries.isEmpty {
                    emptyState
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
                } else {
                    if newCount > 0 {
                        sectionHeader("New")
                        ForEach(entries.prefix(newCount)) { entry in
                            ActivityRow(entry: entry)
                        }
                    }
                    if newCount < entries.count {
                        sectionHeader("Earlier")
                        ForEach(entries.dropFirst(newCount)) { entry in
                            ActivityRow(entry: entry)
                        }
                    }
                }
            }
        }
        .refreshable {
            // Only what the other member did: the feed underneath stays as the reader left it.
            await model.fetchUpdates()
        }
        // A container of its own, as on the feed, so the rows keep their identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.list")
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !hasOpened else { return }
            seenBefore = model.lastSeenActivity
            hasOpened = true
            model.markActivitySeen()
        }
        .onDisappear {
            // Whatever arrived while the list was open has been seen too.
            model.markActivitySeen()
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .scaledFont(size: 16, weight: .semibold)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "heart")
                .font(.system(size: 34, weight: .light))
                .frame(width: 84, height: 84)
                .overlay { Circle().strokeBorder(.primary, lineWidth: 1.5) }
                .padding(.bottom, 6)
            Text("Activity on your posts")
                .scaledFont(size: 19, weight: .semibold)
            Text("When \(spaceModel.partner?.name ?? "your partner") likes or comments on a photo, you'll see it here.")
                .scaledFont(size: 14)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity.empty")
    }
}

/// An activity item paired with the photo it is about.
private struct ActivityEntry: Identifiable {
    let item: InstaDuckCore.Activity
    let photo: Photo
    var id: String { item.id }
}

/// Who did what, when, and the photo it happened on. Opens that photo's post.
private struct ActivityRow: View {
    let entry: ActivityEntry
    @Environment(InstaDuckModel.self) private var model
    @Environment(SpaceModel.self) private var spaceModel
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var textSetting

    var body: some View {
        let member = spaceModel.member(entry.item.member)
        Button {
            router.push(.posts(.everything, start: entry.item.photo))
        } label: {
            HStack(spacing: 12) {
                AvatarView(
                    photo: member?.avatarKey.flatMap(model.library.photo(for:)),
                    initials: Format.initials(member?.name ?? ""), size: 44
                )
                Text(line(handle: member?.handle ?? entry.item.member.rawValue))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PhotoImage(photo: entry.photo, size: .cropped(points: 44, aspect: 1))
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityIdentifier("activity.row")
    }

    private func line(handle: String) -> AttributedString {
        let action: String
        switch entry.item.kind {
        case .like: action = " liked your photo."
        case .comment(let comment): action = " commented: \(comment.text)"
        }
        let size = TextSize.scaled(14, at: textSetting)
        var time = AttributedString(" " + Format.ago(entry.item.at))
        time.font = .system(size: size)
        time.foregroundColor = Color.secondary
        return AttributedString.runs([(handle, true), (action, false)], size: size) + time
    }
}
