import PondCore
import SwiftUI

/// "Diagnostics": the few facts that say why something has not arrived, and "Copy", so one
/// paste tells whoever is helping everything.
struct DiagnosticsView: View {
    let shell: ShellModel
    /// The app's version as its bundle writes it.
    let version: String
    @State private var copied = false
    @State private var copyReset: Task<Void, Never>?

    var body: some View {
        let facts = shell.diagnostics(version: version)
        Form {
            Section {
                ForEach(facts.lines) { line in
                    LabeledContent {
                        value(line.value)
                    } label: {
                        Text(line.label)
                            .font(.body)
                            .foregroundStyle(PondColor.textPrimary)
                    }
                }
            }
            if !facts.failures.isEmpty {
                Section {
                    ForEach(facts.failures) { failure in
                        VStack(alignment: .leading, spacing: PondSpacing.hair) {
                            Text(failure.what)
                                .font(.body)
                                .foregroundStyle(PondColor.textPrimary)
                            value(failure.detail)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Couldn't be saved")
                } footer: {
                    // Nothing is lost and nothing here is the reader's fault.
                    Text("These changes are still on this phone. The server did not take them.")
                }
            }
            Section {
                SettingsActionRow(title: copied ? "Copied" : "Copy") { copy(facts.text) }
                    .accessibilityIdentifier("pond.settings.diagnostics.copy")
            }
        }
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("pond.settings.diagnostics.list")
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.footnote.monospaced())
            .foregroundStyle(PondColor.textSecondary)
            .multilineTextAlignment(.trailing)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        copied = true
        copyReset?.cancel()
        copyReset = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}
