#if DEBUG
import GroceryCore
import PondCore
import SwiftUI

// The screen of the worked example (docs/design/lean.md, section 8): a shopping list for two.
// It is in debug builds only. It shows what a mini app's screen is made of: it reads its
// model, calls the model's methods, and holds nothing of its own but what is being typed.

/// The list, with a field under it to add to it.
struct GroceryView: View {
    let model: GroceryModel
    @State private var newItem = ""
    @FocusState private var isAdding: Bool
    @Environment(\.pondTint) private var tint

    var body: some View {
        VStack(spacing: 0) {
            MiniAppBar(Grocery.descriptor.title)
            let items = model.items
            if items.isEmpty {
                empty
            } else {
                list(items)
            }
        }
        .background(PondColor.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { addBar }
        // The cursor and the add button; the shell hands the same tint to `\.pondTint`.
        .tint(tint.accent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("grocery")
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: Grocery.descriptor.symbol)
                .font(.largeTitle.weight(.light))
                .imageScale(.large)
                .foregroundStyle(PondColor.textSecondary)
                .accessibilityHidden(true)
            Text("Nothing to buy")
                .font(.title3.weight(.semibold))
            Text("Add what you need. You both see the list.")
                .font(.subheadline)
                .foregroundStyle(PondColor.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("grocery.empty")
    }

    private func list(_ items: [Record<GroceryItem>]) -> some View {
        List {
            ForEach(items, id: \.key) { item in
                if let value = item.value {
                    row(item, value)
                        .listRowBackground(PondColor.background)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                model.remove(item.key)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                }
            }
            if items.contains(where: { $0.value?.done == true }) {
                Button("Remove ticked items") {
                    withAnimation { model.clearDone() }
                }
                .font(.headline)
                .foregroundStyle(tint.accent)
                .frame(maxWidth: .infinity, minHeight: PondMetrics.touch, alignment: .leading)
                .listRowBackground(PondColor.background)
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("grocery.clear")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .animation(.default, value: items.map(\.key))
    }

    private func row(_ item: Record<GroceryItem>, _ value: GroceryItem) -> some View {
        Button {
            Haptics.tap()
            model.toggle(item.key)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: value.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(value.done ? tint.accent : PondColor.textSecondary)
                Text(value.name)
                    .font(.body)
                    .strikethrough(value.done)
                    .foregroundStyle(value.done ? PondColor.textSecondary : PondColor.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if item.isPending {
                    // Shown at once and sent when the phone can: say which is which.
                    Image(systemName: "clock")
                        .font(.footnote)
                        .foregroundStyle(PondColor.textSecondary)
                        .accessibilityLabel("Not sent yet")
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value.name)
        .accessibilityValue(value.done ? (item.isPending ? "Ticked off, not sent yet" : "Ticked off") : (item.isPending ? "To buy, not sent yet" : "To buy"))
        .accessibilityHint(value.done ? "Puts it back on the list" : "Ticks it off")
    }

    private var addBar: some View {
        HStack(spacing: 4) {
            TextField("Add an item", text: $newItem)
                .font(.body)
                .submitLabel(.done)
                .focused($isAdding)
                .onSubmit { add() }
                .accessibilityIdentifier("grocery.field")
                .padding(.horizontal, PondSpacing.l)
                .frame(minHeight: PondMetrics.touch)
                .background(PondColor.fill, in: RoundedRectangle(cornerRadius: PondRadius.button, style: .continuous))
                // A text field is only as tall as its line; the whole box takes the tap.
                .contentShape(Rectangle())
                .onTapGesture { isAdding = true }
            Button {
                add()
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(newItem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Add")
            .accessibilityIdentifier("grocery.add")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(PondColor.background)
    }

    private func add() {
        // The keyboard stays up: a list is rarely one item long.
        if model.add(newItem) {
            newItem = ""
        }
        isAdding = true
    }
}
#endif
