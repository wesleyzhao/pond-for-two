import SwiftUI

/// One of two choices: a pick question's answers, a workout's variant, who holds the phone.
/// The caller puts the pair in one group labelled "Pick one".
struct OptionRow<Leading: View>: View {
    let title: String
    var detail: String?
    let isChosen: Bool
    let action: () -> Void
    /// What stands between the tick and the words, if anything: a person's avatar.
    private let leading: Leading
    @Environment(\.pondTint) private var tint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String, detail: String? = nil, isChosen: Bool, action: @escaping () -> Void,
        @ViewBuilder leading: () -> Leading
    ) {
        self.title = title
        self.detail = detail
        self.isChosen = isChosen
        self.action = action
        self.leading = leading()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: PondSpacing.m) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 26))
                    .foregroundStyle(isChosen ? tint.accent : PondColor.textSecondary)
                    .accessibilityHidden(true)
                leading
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PondSpacing.hair) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(PondColor.textPrimary)
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(PondColor.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, PondSpacing.l)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(isChosen ? tint.wash : PondColor.card, in: shape)
            .overlay {
                if isChosen {
                    shape.strokeBorder(tint.accent, lineWidth: 2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PlainPressStyle())
        .animation(reduceMotion ? nil : PondMotion.option, value: isChosen)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: PondRadius.button, style: .continuous)
    }
}

extension OptionRow where Leading == EmptyView {
    /// A row of words alone.
    init(title: String, detail: String? = nil, isChosen: Bool, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, isChosen: isChosen, action: action) { EmptyView() }
    }
}
