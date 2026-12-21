import SwiftUI

// The rows of a settings `Form` that are not stock: a mini app's row, the row that acts, the
// row that removes, and the error under a field (docs/design/visual.md, 9.25).

/// The small rounded square that stands for a mini app in a settings list.
struct SettingsGlyph: View {
    let systemImage: String
    let tint: PondTint

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 19))
            .foregroundStyle(tint.onFill)
            .frame(width: 30, height: 30)
            .background(tint.fill, in: RoundedRectangle(cornerRadius: PondRadius.settingsGlyph, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A mini app's name over its line, behind its glyph. With `isHome`, the "Home" chip.
struct MiniAppSettingsLabel: View {
    let title: String
    let line: String
    let systemImage: String
    let tint: PondTint
    var isHome = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes the chip would leave the name a few letters a line, so it
        // goes under the words there.
        let chipBelow = isHome && typeSize.isAccessibilitySize
        HStack(spacing: PondSpacing.m) {
            SettingsGlyph(systemImage: systemImage, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(PondColor.textPrimary)
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                if chipBelow {
                    Chip("Home")
                        .padding(.top, PondSpacing.xs)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if isHome, !chipBelow {
                Spacer(minLength: PondSpacing.s)
                Chip("Home")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A mini app's row in "Mini apps": its label and a switch. The home mini app's switch is on
/// and cannot be turned: Pond always opens there. While the order is being changed the switch
/// gives way to two arrows that move the row one place up or down.
struct MiniAppSettingsRow: View {
    let title: String
    let line: String
    let systemImage: String
    let tint: PondTint
    var isHome = false
    /// True while no switch here can be turned, for a reason the section's footer gives.
    var isLocked = false
    /// The switch's accessibility identifier; the arrows add ".up" and ".down" to it.
    var identifier = ""
    /// True while the couple is changing the order: arrows in place of the switch.
    var isReordering = false
    /// Moves the row one place: the arrows, and VoiceOver's "Move up" and "Move down" at
    /// rest. Nil at the end it cannot move past.
    var moveUp: (() -> Void)?
    var moveDown: (() -> Void)?
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: PondSpacing.s) {
            // Beside the switch and not inside it as its label: a switch that cannot be
            // turned dims its label with it, and the home mini app's name, glyph and chip
            // are not what is unavailable.
            MiniAppSettingsLabel(title: title, line: line, systemImage: systemImage, tint: tint, isHome: isHome)
                .frame(maxWidth: .infinity, alignment: .leading)
                // At rest the switch says the same words; while reordering the arrows do not.
                .accessibilityHidden(!isReordering)
            if isReordering {
                // Side by side, each a full 44 points; the row around them stays a row.
                HStack(spacing: 0) {
                    arrow("arrow.up", "Move \(title) up", ".up", moveUp)
                    arrow("arrow.down", "Move \(title) down", ".down", moveDown)
                }
                .padding(.vertical, -PondSpacing.xs)
                .padding(.trailing, -PondSpacing.s)
            } else {
                Toggle(isOn: isHome ? .constant(true) : $isOn) {
                    Text(line.isEmpty ? title : "\(title), \(line)")
                }
                .labelsHidden()
                .disabled(isHome || isLocked)
                // Named, not left to the system: inside a sheet with an accent of its own the
                // build drew an untinted switch in a neutral grey that read as off. The stock
                // green (visual.md, section 2, "Toggle green"); a disabled one fades it.
                .tint(PondColor.toggleOn)
                .accessibilityHint(isHome ? "Always on. Pond opens here." : "")
                .accessibilityIdentifier(identifier)
                .accessibilityMove("Move up", moveUp)
                .accessibilityMove("Move down", moveDown)
            }
        }
    }

    /// One of the two arrows: 44 x 44, PondAccent, GlyphQuiet and disabled at the end of the
    /// list. A plain button: it acts from a tap, and nothing about it is edited.
    private func arrow(_ symbol: String, _ label: String, _ suffix: String, _ action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(action == nil ? PondColor.glyphQuiet : PondTint.pond.accent)
                .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                .contentShape(Rectangle())
        }
        // Borderless, or a tap anywhere on the row would press both.
        .buttonStyle(.borderless)
        .disabled(action == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier + suffix)
    }
}

private extension View {
    /// A named accessibility action, when there is something for it to do.
    @ViewBuilder
    func accessibilityMove(_ name: String, _ action: (() -> Void)?) -> some View {
        if let action {
            accessibilityAction(named: Text(name), action)
        } else {
            self
        }
    }
}

/// A row that does something when tapped: "Switch person". Pond's own accent, because a
/// settings sheet is the shell's and not a mini app's.
///
/// The stock button of a list: the whole row takes the tap and shows it, whatever the
/// label's own height.
struct SettingsActionRow: View {
    let title: String
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        Button(role: isDestructive ? .destructive : nil, action: action) {
            Text(title)
                .font(.body)
                .foregroundStyle(isDestructive ? PondColor.destructive : PondTint.pond.accent)
        }
    }
}

/// What went wrong, as the footer of the section whose field it is about.
struct SettingsErrorFooter: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        // The glyph takes the words' text style, so the two grow together.
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(PondColor.destructive)
            .accessibilityElement(children: .combine)
    }
}
