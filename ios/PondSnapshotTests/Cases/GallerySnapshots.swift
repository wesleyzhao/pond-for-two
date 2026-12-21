import PondCore
import SwiftUI
@testable import Pond

/// The shared components on their own, one picture per family in light and in dark: every
/// state docs/design/visual.md, section 9, gives them, side by side.
enum GallerySnapshots {
    static let cases: [SnapshotCase] = families.flatMap { family in
        [
            SnapshotCase("gallery-\(family.name)").mounting { _ in family.view() },
            SnapshotCase("gallery-\(family.name)-dark", scheme: .dark).mounting { _ in family.view() },
        ]
    }

    private static let families: [(name: String, view: @MainActor () -> AnyView)] = [
        ("pond-button", { AnyView(PondButtonGallery()) }),
        ("bar-and-header", { AnyView(BarGallery()) }),
        ("buttons", { AnyView(ButtonGallery()) }),
        ("cards", { AnyView(CardGallery()) }),
        ("chips-and-hearts", { AnyView(ChipGallery()) }),
        ("notes", { AnyView(NotesGallery()) }),
        ("option-rows", { AnyView(OptionGallery()) }),
        ("settings-rows", { AnyView(SettingsGallery()) }),
    ]
}

/// A page of a gallery: its pieces from the top, on the canvas.
private struct GalleryPage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: PondSpacing.l) {
            content()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PondColor.background.ignoresSafeArea())
    }
}

/// What a piece is, in small grey words above it.
private struct Caption: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(PondColor.textSecondary)
            .padding(.horizontal, PondSpacing.l)
    }
}

private struct PondButtonGallery: View {
    var body: some View {
        GalleryPage {
            Caption("The mark, resting and open, large")
            HStack(spacing: PondSpacing.xl) {
                PondMark().frame(width: 120, height: 120)
                PondMark(isFilled: true).frame(width: 120, height: 120)
            }
            .foregroundStyle(PondColor.textPrimary)
            .padding(.horizontal, PondSpacing.l)
            Caption("The button: resting, something new, open")
            HStack(spacing: PondSpacing.l) {
                PondMarkButton(state: .resting) {}
                PondMarkButton(state: .attention) {}
                PondMarkButton(state: .open) {}
            }
            .padding(.horizontal, PondSpacing.l)
            Caption("In a capsule, over a map: resting, something new")
            HStack(spacing: PondSpacing.s) {
                PondMarkButton(state: .resting, placement: .capsule) {}
                PondMarkButton(state: .attention, placement: .capsule) {}
            }
            .padding(PondSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [PondTint.ripple.fill, PondTint.paddle.fill], startPoint: .leading, endPoint: .trailing))
            Caption("Beside the photo feed's heart and its own dot")
            HStack(spacing: 0) {
                Spacer()
                Image(systemName: "heart")
                    .font(.system(size: 23))
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(Theme.like)
                            .frame(width: 9, height: 9)
                            .overlay { Circle().strokeBorder(PondColor.background, lineWidth: 1.5) }
                            .offset(x: 3, y: -2)
                    }
                    .frame(width: 44, height: 44)
                PondMarkButton(state: .attention) {}
            }
            .padding(.trailing, PondMetrics.barTrailing)
            Caption("The attention dot")
            AttentionDot().padding(.horizontal, PondSpacing.l)
        }
    }
}

private struct BarGallery: View {
    var body: some View {
        GalleryPage {
            MiniAppBar("Ripple") {
                BarAction(systemImage: "calendar", label: "History") {}
            }
            .pondTint(.ripple)
            StateHeader(title: "It's time", subtitle: "Miles posted 22 minutes ago.")
            PondColor.separator.frame(height: PondMetrics.hairline)
            MiniAppBar("Deep End") {
                BarAction(systemImage: "clock.arrow.circlepath", label: "History") {}
            }
            MiniAppBar("Paddle") {
                BarAction(systemImage: "gearshape", label: "Paddle settings") {}
            }
            MiniAppBar("No action")
            Caption("A title too long for the bar drops the action first")
            MiniAppBar("A very long mini app name") {
                BarAction(systemImage: "calendar", label: "History") {}
            }
            StateHeader(
                title: "Waiting for Miles", subtitle: "A second line that is long enough to wrap onto another line of its own."
            )
        }
    }
}

private struct ButtonGallery: View {
    var body: some View {
        GalleryPage {
            VStack(spacing: PondSpacing.m) {
                Button("Pond: continue") {}.buttonStyle(.pondPrimary).pondTint(.pond)
                Button {
                } label: {
                    Label("Ripple: take today's photo", systemImage: "camera")
                }
                .buttonStyle(.pondPrimary).pondTint(.ripple)
                Button("Deep End: lock in answer") {}.buttonStyle(.pondPrimary).pondTint(.deepEnd)
                Button("Paddle: start session") {}.buttonStyle(.pondPrimary).pondTint(.paddle)
                Button("Neutral: share") {}.buttonStyle(.pondPrimary).pondTint(.neutral)
                Button("Disabled: lock in answer") {}.buttonStyle(.pondPrimary).pondTint(.deepEnd).disabled(true)
                Button("Join with an invite") {}.buttonStyle(.pondSecondary)
                Button("Retake") {}.buttonStyle(.pondSecondary).disabled(true)
                Button("Import from another log") {}.buttonStyle(.pondPlain).pondTint(.paddle)
                Button("Plain, in Pond's accent") {}.buttonStyle(.pondPlain).pondTint(.pond)
            }
            .padding(.horizontal, PondSpacing.l)
        }
        .pinnedAction(footnote: "You can change this later.") {
            Button("Pinned action") {}.buttonStyle(.pondPrimary)
        }
        .pondTint(.ripple)
    }
}

private struct CardGallery: View {
    var body: some View {
        GalleryPage {
            VStack(spacing: PondSpacing.m) {
                InfoCard(systemImage: "hourglass", title: "Miles hasn't answered yet", detail: "You'll see both answers once Miles has.")
                InfoCard(
                    systemImage: "bell", title: "You'll get a notification", detail: "When Miles posts.", kind: .tinted
                )
                .pondTint(.ripple)
                InfoCard(
                    systemImage: "lock.fill", title: "Miles has answered", detail: "Unlocks when yours is delivered.", kind: .sealed
                )
                .pondTint(.deepEnd)
                InfoCard.needsUpdate
                AskCard(
                    systemImage: "bell", title: "Get the nudge when it's time?",
                    detail: "Pond tells you when today's question is waiting and when Miles answers."
                ) {
                    Button("Not now") {}
                } yes: {
                    Button("Turn on") {}
                }
                .pondTint(.deepEnd)
                AskCard(
                    systemImage: "person.badge.plus", title: "Miles hasn't joined yet",
                    detail: "Ripple shows two photos side by side. Share the invite so Miles can join."
                ) {
                    Button("Share invite") {}
                }
                .pondTint(.ripple)
                UpdateCard().pondTint(.pond)
            }
            .padding(.horizontal, PondSpacing.l)
        }
    }
}

private struct ChipGallery: View {
    var body: some View {
        GalleryPage {
            Caption("Chips: neutral, tinted, on a wash, on a photo")
            HStack(spacing: PondSpacing.s) {
                Chip("Home")
                Chip("Sending…")
                Chip("Not sent", systemImage: "exclamationmark.circle")
            }
            .padding(.horizontal, PondSpacing.l)
            HStack(spacing: PondSpacing.s) {
                Chip("Miles has answered", kind: .tinted).pondTint(.deepEnd)
                Chip("On time", systemImage: "checkmark", kind: .tinted).pondTint(.ripple)
            }
            .padding(.horizontal, PondSpacing.l)
            HStack(spacing: PondSpacing.s) {
                Chip("You were here", kind: .onWash)
                Chip("Scaled", kind: .onWash)
            }
            .padding(PondSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PondTint.paddle.wash)
            Chip("Sending…", kind: .onPhoto)
                .padding(PondSpacing.xl)
                .frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [PondTint.deepEnd.fill, PondTint.ripple.fill], startPoint: .top, endPoint: .bottom))
            Caption("The heart on your partner's item: off, on")
            HStack(spacing: PondSpacing.s) {
                HeartButton(isOn: false, label: "Heart Miles's photo") {}
                HeartButton(isOn: true, label: "Heart Miles's photo") {}
            }
            .padding(.horizontal, PondSpacing.s)
            Caption("The marker on your own item: with the name, and alone")
            HStack(spacing: PondSpacing.xl) {
                HeartMarker(name: "Miles")
                HeartMarker(name: "Miles", isCompact: true)
            }
            .padding(.horizontal, PondSpacing.l)
        }
    }
}

private struct NotesGallery: View {
    @State private var empty = ""
    @State private var written = "On my way home"

    var body: some View {
        GalleryPage {
            VStack(alignment: .leading, spacing: 0) {
                NotesHeader(title: "Notes")
                    .padding(.bottom, PondSpacing.s)
                NoteRow(name: "Miles", time: "2:41 PM", text: "Is that my mug?") { avatar("Miles") }
                NoteRow(name: "Juno", time: "Sat 2:10 PM", text: "It was yours. It is ours now, like everything on that shelf.") {
                    avatar("Juno")
                }
                NoteRow(name: "Miles", time: "Dec 3, 2:10 PM", text: "Noted.") { avatar("Miles") }
                NoteRow(name: "Juno", time: "Dec 3, 2025", text: "A year ago today.") { avatar("Juno") }
                NotesHeader(title: "Talk about it")
                    .padding(.top, PondSpacing.xl)
            }
            .padding(.horizontal, PondSpacing.l)
            .padding(.top, PondSpacing.l)
            Caption("The input bar, empty and with a note written")
            NoteInputBar(text: $empty, placeholder: "Add a note for Miles…", send: {}) { avatar("Juno") }
                .pondTint(.ripple)
            NoteInputBar(text: $written, placeholder: "Add a note for Miles…", send: {}) { avatar("Juno") }
                .pondTint(.deepEnd)
        }
    }

    private func avatar(_ name: String) -> some View {
        AvatarView<AnyView>(initials: Format.initials(name), size: 32, picture: nil)
    }
}

private struct OptionGallery: View {
    var body: some View {
        GalleryPage {
            Caption("A pick question, one chosen")
            VStack(spacing: 10) {
                OptionRow(title: "A polite dragon", isChosen: true) {}
                OptionRow(title: "A rude unicorn", isChosen: false) {}
            }
            .padding(.horizontal, PondSpacing.l)
            .pondTint(.deepEnd)
            Caption("A workout's variant, with a line under each")
            VStack(spacing: 10) {
                OptionRow(title: "Full", detail: "The program as written.", isChosen: false) {}
                OptionRow(title: "Scaled", detail: "Lighter loads and fewer sets, the same days.", isChosen: true) {}
            }
            .padding(.horizontal, PondSpacing.l)
            .pondTint(.paddle)
            Caption("Nothing chosen yet")
            VStack(spacing: 10) {
                OptionRow(title: "Mountains", isChosen: false) {}
                OptionRow(title: "Sea", isChosen: false) {}
            }
            .padding(.horizontal, PondSpacing.l)
            .pondTint(.ripple)
        }
    }
}

private struct SettingsGallery: View {
    @State private var ripple = true
    @State private var deepEnd = true
    @State private var paddle = false
    @State private var feed = true

    var body: some View {
        Form {
            Section {
                MiniAppSettingsRow(
                    title: "InstaDuck", line: "Your photos", systemImage: "photo.on.rectangle", tint: .instaDuck,
                    isHome: true, isOn: $feed
                )
                MiniAppSettingsRow(
                    title: "Ripple", line: "One photo a day, together", systemImage: "camera.aperture", tint: .ripple,
                    isOn: $ripple
                )
                MiniAppSettingsRow(
                    title: "Deep End", line: "One question a day", systemImage: "bubble.left.and.bubble.right",
                    tint: .deepEnd, isOn: $deepEnd
                )
                MiniAppSettingsRow(title: "Paddle", line: "Train together", systemImage: "dumbbell", tint: .paddle, isOn: $paddle)
            } header: {
                Text("Mini apps")
            }
            Section {
                MiniAppSettingsLabel(title: "Ripple", line: "One photo a day, together", systemImage: "camera.aperture", tint: .ripple)
                SettingsActionRow(title: "Switch person") {}
            } footer: {
                SettingsErrorFooter("Couldn't remove it. Try again when this phone is online.")
            }
            Section {
                SettingsActionRow(title: "Leave this space on this phone", isDestructive: true) {}
            }
        }
    }
}
