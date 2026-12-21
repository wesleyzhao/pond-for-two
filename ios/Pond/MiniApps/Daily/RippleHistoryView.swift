import DailyCore
import PondCore
import SwiftUI

/// History (06): the three numbers, a month of days, the legend. Pushed from the calendar
/// button; its gear opens Ripple's settings.
struct RippleHistoryView: View {
    let model: DailyModel
    let open: (DayStamp) -> Void
    @State private var shownMonth: DailyMonthID?
    @State private var showsSettings = false
    @Environment(\.pondTint) private var tint
    /// Handed to the settings sheet for its time zone row. Absent in a preview.
    @Environment(ShellModel.self) private var shell: ShellModel?

    var body: some View {
        let month = shownMonth ?? model.currentMonth
        ScrollView {
            VStack(alignment: .leading, spacing: PondSpacing.l) {
                numbers
                monthHeader(month)
                if let grid = model.month(month), let today = model.board?.today {
                    RippleMonthGrid(model: model, month: grid, today: today, open: open)
                }
                if hasARound {
                    legend
                }
                Text(lastLine(month))
                    .font(.footnote)
                    .foregroundStyle(PondColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, PondSpacing.l)
            .padding(.vertical, PondSpacing.m)
        }
        .background(PondColor.background)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Ripple settings")
            }
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                RippleSettingsView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsSettings = false }
                                .fontWeight(.bold)
                        }
                    }
            }
            // Handed over here and not left to come from the screen underneath: a sheet's
            // content is first evaluated without its presenter's environment.
            .environment(shell)
            .pondTint(tint)
            .tint(tint.accent)
        }
    }

    /// Whether the space's first round has opened.
    private var hasARound: Bool {
        guard let first = model.firstDay, let open = model.openDay else { return false }
        return first <= open
    }

    private var numbers: some View {
        let stats = model.stats
        return HStack(alignment: .top, spacing: PondSpacing.s) {
            number("\(stats.streak)", label: "days in a row", isRun: true)
            number("\(stats.longestRun)", label: "longest run")
            number("\(stats.bothPosted)", label: "both posted")
        }
        .padding(.vertical, PondSpacing.l)
        .padding(.horizontal, PondSpacing.s)
        .background(PondColor.card, in: RoundedRectangle(cornerRadius: PondRadius.card, style: .continuous))
    }

    private func number(_ value: String, label: String, isRun: Bool = false) -> some View {
        let lit = isRun && value != "0"
        return VStack(spacing: PondSpacing.xs) {
            HStack(spacing: PondSpacing.xs) {
                if isRun {
                    Image(systemName: "flame.fill")
                        .font(.title3)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(.title.bold().monospacedDigit())
            }
            .foregroundStyle(lit ? tint.accent : (isRun ? PondColor.textSecondary : PondColor.textPrimary))
            Text(label)
                .font(.footnote)
                .foregroundStyle(PondColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }

    private func monthHeader(_ month: DailyMonthID) -> some View {
        HStack {
            Text(model.words.month(month))
                .font(.title3.weight(.semibold))
                .foregroundStyle(PondColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: PondSpacing.s)
            pager("chevron.left", label: "Previous month", isEnabled: month > model.firstMonth) {
                shownMonth = month.previous
            }
            pager("chevron.right", label: "Next month", isEnabled: month < model.currentMonth) {
                shownMonth = month.next
            }
        }
    }

    private func pager(_ systemImage: String, label: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            withAnimation(PondMotion.crossFade) { action() }
        } label: {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(isEnabled ? tint.accent : PondColor.glyphQuiet)
                .frame(width: PondMetrics.touch, height: PondMetrics.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainPressStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private var legend: some View {
        HStack(spacing: PondSpacing.m) {
            swatch("Both") { HStack(spacing: 1) { tint.fill; tint.fill } }
            swatch("Only you") { HStack(spacing: 1) { tint.fill; PondColor.fillOnCard } }
            swatch("Stayed locked") { HStack(spacing: 1) { PondColor.fillOnCard; tint.wash } }
            swatch("Neither") {
                PondColor.card.overlay {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(PondColor.separator, lineWidth: 1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func swatch<Sample: View>(_ name: String, @ViewBuilder sample: () -> Sample) -> some View {
        HStack(spacing: PondSpacing.xs) {
            sample()
                .frame(width: 9, height: 12)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .accessibilityHidden(true)
            Text(name)
                .font(.footnote)
                .foregroundStyle(PondColor.textSecondary)
                .lineLimit(1)
        }
    }

    private func lastLine(_ month: DailyMonthID) -> String {
        guard hasARound else { return DailyWords.firstRoundLine }
        return model.words.monthLine(month, together: model.together(in: month), isCurrent: month == model.currentMonth)
    }
}
