import DailyCore
import PondCore
import SwiftUI

/// Ripple's settings: a stock `Form` titled "Ripple settings". Pond settings pushes it; History
/// shows it in a sheet with "Done". Every change is saved as it is made.
///
/// The window is one record for the space, so a change here is a change on both phones. The
/// time zone is Pond's own: the same row, value and pushed list as in Pond settings, through
/// the shell. Without a shell (a preview) the row is left out rather than shown dead. The
/// notification switches arrive with notifications (PLAN, pull request 9); until then there is
/// no section for them.
struct RippleSettingsView: View {
    let model: DailyModel
    @Environment(ShellModel.self) private var shell: ShellModel?

    /// The pickers show minutes after midnight as times on one fixed day in UTC, so no zone
    /// and no change of clocks moves them.
    private static let utc = TimeZone(secondsFromGMT: 0) ?? .current
    private static let lastMinute = DailyWindow.minutesInDay - 1

    var body: some View {
        let window = model.window
        Form {
            Section {
                DatePicker(
                    "Earliest", selection: time(\.start),
                    in: Self.date(0)...Self.date(max(0, min(window.end, Self.lastMinute) - DailyWindow.minimumLength)),
                    displayedComponents: .hourAndMinute
                )
                DatePicker(
                    "Latest", selection: time(\.end),
                    in: Self.date(min(window.start + DailyWindow.minimumLength, Self.lastMinute))...Self.date(Self.lastMinute),
                    displayedComponents: .hourAndMinute
                )
            } header: {
                Text("Daily moment")
            } footer: {
                Text("Each day Pond picks one surprise minute between these two times and tells you both at the same moment. This is shared: a change here is a change for \(model.words.partner) too.")
            }
            .environment(\.timeZone, Self.utc)
            if let shell {
                Section {
                    NavigationLink {
                        TimeZoneListView(shell: shell)
                    } label: {
                        LabeledContent {
                            // As in Pond settings: a zone a newer Pond set is not this build's
                            // to read. Ripple's zone is the shell's.
                            Text(shell.timeZoneNeedsUpdate ? "Update Pond" : TimeZoneChoices.city(of: model.zone.identifier))
                                .font(.body)
                                .foregroundStyle(PondColor.textSecondary)
                        } label: {
                            Text("Time zone")
                                .font(.body)
                                .foregroundStyle(PondColor.textPrimary)
                        }
                    }
                    .accessibilityIdentifier("ripple.settings.timeZone")
                } header: {
                    Text("Time zone")
                } footer: {
                    Text(TimeZoneListView.footer)
                }
            }
        }
        .navigationTitle("Ripple settings")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("ripple.settings")
    }

    /// One end of the window as a time for a picker; a choice is written at once.
    private func time(_ end: WritableKeyPath<DailyWindow, Int>) -> Binding<Date> {
        Binding(
            get: { Self.date(min(model.window[keyPath: end], Self.lastMinute)) },
            set: { date in
                var window = model.window
                window[keyPath: end] = Self.minutes(of: date)
                // A time that would bring the two within an hour is not offered; this is
                // the last word if one arrives anyway.
                if model.setWindow(window) { Haptics.tap() }
            }
        )
    }

    static func date(_ minutes: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(minutes * 60))
    }

    static func minutes(of date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
