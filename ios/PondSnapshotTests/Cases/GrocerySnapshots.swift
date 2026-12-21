import GroceryCore
import PondCore
import SwiftUI
@testable import Pond

/// The worked example's screen. Its couple is a `PondWorld`: two phones and a server in
/// memory, the same ones its tests in the package use.
enum GrocerySnapshots {
    static var cases: [SnapshotCase] {
        [
            picture("grocery-empty") { _ in },
            picture("grocery-list") { couple in
                for name in ["Oat milk", "Lemons", "Bread", "Coffee beans"] { couple.mine.add(name) }
                for name in ["Dish soap", "Tomatoes"] { couple.theirs.add(name) }
                await couple.pond.settle()
                // Miles has the bread and the lemons already.
                for item in couple.theirs.items where ["Bread", "Lemons"].contains(item.value?.name ?? "") {
                    couple.theirs.toggle(item.key)
                }
                await couple.pond.settle()
                // Added in a tunnel: on the list at once, and marked as not sent yet.
                couple.pond.phone(0).isOffline = true
                couple.mine.add("Birthday candles")
                await couple.pond.settle()
            },
        ]
    }

    /// A picture of Juno's phone, after `fill` has played both of them.
    private static func picture(_ name: String, _ fill: @escaping @MainActor (Couple) async -> Void) -> SnapshotCase {
        let held = Held()
        // Nobody is signed in to the demo: this screen has its own couple.
        return SnapshotCase(name, start: .welcome) { _ in
            if let couple = held.couple { await fill(couple) }
        }
        .mounting { _ in
            let couple = Couple()
            held.couple = couple
            // The shell hands a mini app its tint; here nothing else does.
            return AnyView(GroceryView(model: couple.mine).pondTint(.grocery))
        }
    }
}

/// Two phones of one made-up space, each with the list's model as the shell would make it.
@MainActor
private final class Couple {
    let pond = PondWorld()
    let mine: GroceryModel
    let theirs: GroceryModel

    init() {
        mine = GroceryModel(pond.phone(0).context(for: Grocery.id))
        theirs = GroceryModel(pond.phone(1).context(for: Grocery.id))
    }
}

/// Carries the couple from where the view is made to where the picture is prepared.
private final class Held: @unchecked Sendable {
    var couple: Couple?
}
