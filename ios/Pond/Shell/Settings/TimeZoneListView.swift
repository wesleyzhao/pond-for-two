import PondCore
import SwiftUI

/// The list a couple picks their time zone from, pushed by "Time zone": every zone the
/// system knows by its city, with a search. A tap chooses, saves and goes back, as the
/// system's own pickers do; there is no "Save".
struct TimeZoneListView: View {
    /// What is written under the row that pushes this list, and under the list.
    static let footer = "Pond's days start and end in this time zone, for both of you and in every mini app."

    /// What is written instead when a newer Pond set the zone in a way this one cannot read.
    static let needsUpdate = "A newer version of Pond set the time zone. Update Pond on this phone to see it and to change it."

    let shell: ShellModel
    /// Made once: four hundred zones, each asked for its name.
    @State private var all: [TimeZoneChoice] = []
    @State private var query: String
    @Environment(\.dismiss) private var dismiss

    /// `searching` is for a picture of the list after a search.
    init(shell: ShellModel, searching: String = "") {
        self.shell = shell
        _query = State(initialValue: searching)
    }

    var body: some View {
        Group {
            if shell.timeZoneNeedsUpdate {
                // Nothing here can be chosen, so nothing is listed: four hundred zones that
                // cannot be picked read as a broken list. The reason alone, and no search.
                ContentUnavailableView {
                    Label("Update Pond", systemImage: "arrow.down.circle")
                } description: {
                    Text(Self.needsUpdate)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PondColor.groupedBackground)
                .accessibilityIdentifier("pond.settings.timeZone.update")
            } else {
                list
            }
        }
        .navigationTitle("Time zone")
        .navigationBarTitleDisplayMode(.inline)
        .solidNavigationBar()
    }

    private var list: some View {
        let chosen = shell.timeZone.identifier
        let found = TimeZoneChoices.matching(query, in: all)
        return ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(found) { choice in
                        row(choice, isChosen: choice.id == chosen)
                    }
                } footer: {
                    if !found.isEmpty { Text(Self.footer) }
                }
            }
            .hardTopScrollEdge()
            // The list is long and the couple's own zone is somewhere in the middle of it:
            // it opens there.
            .onChange(of: all.isEmpty) {
                proxy.scrollTo(chosen, anchor: .center)
            }
        }
        .overlay {
            if found.isEmpty, !all.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or time zone")
        .autocorrectionDisabled()
        .onAppear {
            if all.isEmpty { all = Self.choices(holding: shell.timeZone) }
        }
        .accessibilityIdentifier("pond.settings.timeZone.list")
    }

    private func row(_ choice: TimeZoneChoice, isChosen: Bool) -> some View {
        Button {
            guard let zone = TimeZone(identifier: choice.id) else { return }
            Haptics.tap()
            shell.setHomeTimeZone(zone)
            dismiss()
        } label: {
            HStack(spacing: PondSpacing.s) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.city)
                        .font(.body)
                        .foregroundStyle(PondColor.textPrimary)
                    Text(choice.detail)
                        .font(.footnote)
                        .foregroundStyle(PondColor.textSecondary)
                }
                Spacer(minLength: PondSpacing.s)
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PondTint.pond.accent)
                        .accessibilityHidden(true)
                }
            }
        }
        // The stock button of a list: the whole row takes the tap, not only the two lines.
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// Every zone the system lists, and the couple's own if it is one the system does not.
    private static func choices(holding zone: TimeZone) -> [TimeZoneChoice] {
        let known = TimeZone.knownTimeZoneIdentifiers
        let identifiers = known.contains(zone.identifier) ? known : known + [zone.identifier]
        return TimeZoneChoices.all(identifiers: identifiers, at: Date())
    }
}
