import SwiftUI

// The thread under a day's photos or answers: the same pieces as the photo feed's comments,
// so it looks like the one the couple already knows. Each piece takes the avatar as a view,
// because a member's picture comes from whichever mini app has one.

/// The thread's title, with "Only the two of you" at the trailing end on the same baseline.
struct NotesHeader: View {
    /// "Notes" in Ripple, "Talk about it" in Deep End.
    let title: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: PondSpacing.s) {
                titleText
                Spacer(minLength: PondSpacing.s)
                privacy
            }
            // At large text sizes the two do not fit on one line.
            VStack(alignment: .leading, spacing: PondSpacing.hair) {
                titleText
                privacy
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(PondColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private var privacy: some View {
        Text("Only the two of you")
            .font(.footnote)
            .foregroundStyle(PondColor.textSecondary)
    }
}

/// One note: who, when, and what they wrote.
struct NoteRow<Avatar: View>: View {
    let name: String
    /// The time as `StampStyle.text` writes it: "2:41 PM", "Sat 2:10 PM".
    let time: String
    let text: String
    private let avatar: Avatar

    init(name: String, time: String, text: String, @ViewBuilder avatar: () -> Avatar) {
        self.name = name
        self.time = time
        self.text = text
        self.avatar = avatar()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PondSpacing.hair) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PondColor.textPrimary)
                        .lineLimit(1)
                    Text(time)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(PondColor.textSecondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(PondColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(time). \(text)")
    }
}

/// Where a note is written: pinned to the bottom of the screen, riding above the keyboard.
/// Put it in `safeAreaInset(edge: .bottom)`.
struct NoteInputBar<Avatar: View>: View {
    @Binding var text: String
    /// "Add a note for Miles…"
    let placeholder: String
    let send: () -> Void
    private let avatar: Avatar
    @Environment(\.pondTint) private var tint

    init(text: Binding<String>, placeholder: String, send: @escaping () -> Void, @ViewBuilder avatar: () -> Avatar) {
        _text = text
        self.placeholder = placeholder
        self.send = send
        self.avatar = avatar()
    }

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            avatar
                // Level with the field's one-line height, so it stays put as the field grows.
                .frame(height: 48)
                .accessibilityHidden(true)
            HStack(alignment: .bottom, spacing: 0) {
                TextField(
                    "", text: $text,
                    prompt: Text(placeholder).foregroundStyle(PondColor.textSecondary),
                    axis: .vertical
                )
                .font(.subheadline)
                .lineLimit(1...5)
                .tint(tint.accent)
                .padding(.leading, PondSpacing.l)
                .padding(.vertical, 14)
                .accessibilityLabel(placeholder)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .resizable()
                        .frame(width: 28, height: 28)
                        .foregroundStyle(isEmpty ? PondColor.glyphQuiet : tint.accent)
                        .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .disabled(isEmpty)
                .accessibilityLabel("Send note")
                // The glyph ends 9 points inside the field's edge; the 44-point frame around
                // it and the 48-point field leave 2 above and below.
                .padding(.trailing, 1)
                .padding(.vertical, 2)
            }
            .frame(minHeight: 48)
            .background(PondColor.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(PondColor.separator, lineWidth: 1)
            }
        }
        .padding(.top, PondSpacing.m)
        .padding(.horizontal, PondSpacing.l)
        .padding(.bottom, PondSpacing.s)
        .background(.bar)
        .overlay(alignment: .top) {
            PondColor.separator.frame(height: PondMetrics.hairline)
        }
    }
}
