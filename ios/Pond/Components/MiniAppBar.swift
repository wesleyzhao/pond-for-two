import SwiftUI

/// The top bar of a mini app's root screen: the title, at most one action, the Pond button.
///
/// The root hides the system's navigation bar and draws this one, as the photo feed's roots
/// do, and still sets `.navigationTitle` to the same words: the hidden bar's title is what
/// the back button of a pushed screen shows. `miniAppBar(_:)` does all three.
struct MiniAppBar<Action: View>: View {
    let title: String
    @ViewBuilder var action: () -> Action
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, @ViewBuilder action: @escaping () -> Action) {
        self.title = title
        self.action = action
    }

    var body: some View {
        // The title never gives way to the action: when the two do not fit, the action goes.
        ViewThatFits(in: .horizontal) {
            row(showsAction: true, titleMayShrink: false)
            row(showsAction: false, titleMayShrink: true)
        }
        .padding(.leading, PondSpacing.l)
        .padding(.trailing, PondMetrics.barTrailing)
        .frame(minHeight: PondMetrics.bar)
        // Opaque and without a hairline; the status bar's strip gets the same backing.
        .background { PondColor.background.ignoresSafeArea(edges: .top) }
    }

    private func row(showsAction: Bool, titleMayShrink: Bool) -> some View {
        HStack(spacing: 0) {
            Text(title)
                .font(typeSize.isAccessibilitySize ? .title3.bold() : .title2.bold())
                .lineLimit(1)
                .fixedSize(horizontal: !titleMayShrink, vertical: false)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: PondSpacing.s)
            if showsAction {
                action()
            }
            PondButton()
        }
    }
}

extension MiniAppBar where Action == EmptyView {
    /// A bar without an action: the title and the Pond button.
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// The one action a bar may carry: a glyph in a 44-point target ("History", "Paddle settings").
struct BarAction: View {
    let systemImage: String
    /// What VoiceOver says; the glyph has no words of its own.
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: PondMetrics.barGlyph))
                .foregroundStyle(PondColor.textPrimary)
                .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel(label)
    }
}

extension View {
    /// Puts a `MiniAppBar` over this root screen in place of the system's navigation bar.
    func miniAppBar<Action: View>(_ title: String, @ViewBuilder action: @escaping () -> Action) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            MiniAppBar(title, action: action)
        }
        .navigationTitle(title)
        .toolbar(.hidden, for: .navigationBar)
    }

    /// The same without an action.
    func miniAppBar(_ title: String) -> some View {
        miniAppBar(title) { EmptyView() }
    }
}
