// The example is in debug builds only (see Grocery.swift), and so are its tests.
#if DEBUG
import XCTest
import GroceryCore
import PondCore

/// The worked example's tests, as the extension guide shows them: two phones of one made-up
/// space on a server in memory, each with a model made from the context the shell would hand it.
@MainActor
final class GroceryCoreTests: XCTestCase {
    private func models(_ world: PondWorld) -> (mine: GroceryModel, theirs: GroceryModel) {
        (GroceryModel(world.phone(0).context(for: Grocery.id)), GroceryModel(world.phone(1).context(for: Grocery.id)))
    }

    private func names(_ model: GroceryModel) -> [String] {
        model.items.compactMap(\.value?.name)
    }

    func testAnItemAddedOnOnePhoneShowsOnTheOther() async {
        let world = PondWorld()
        let (mine, theirs) = models(world)
        mine.add("Oat milk")
        XCTAssertEqual(names(mine), ["Oat milk"], "on the list at once, before anything is sent")
        XCTAssertEqual(mine.items.map(\.isPending), [true])
        await world.settle()
        XCTAssertEqual(names(theirs), ["Oat milk"])
        XCTAssertEqual(mine.items.map(\.isPending), [false])

        theirs.toggle(theirs.items[0].key)
        await world.settle()
        XCTAssertEqual(mine.items[0].value?.done, true)

        mine.remove(mine.items[0].key)
        await world.settle()
        XCTAssertTrue(theirs.items.isEmpty)
    }

    func testWhatIsStillToBuyComesFirstAndEachPartIsInAlphabeticalOrder() async {
        let world = PondWorld()
        let (mine, theirs) = models(world)
        for name in ["lemons", "Oat milk", "Bread"] { mine.add(name) }
        theirs.add("apples")
        await world.settle()
        XCTAssertEqual(names(mine), ["apples", "Bread", "lemons", "Oat milk"])
        XCTAssertEqual(names(theirs), names(mine), "both phones show one order")

        let bread = mine.items[1].key
        mine.toggle(bread)
        XCTAssertEqual(names(mine), ["apples", "lemons", "Oat milk", "Bread"], "ticked off goes to the end")
        mine.toggle(bread)
        XCTAssertEqual(names(mine), ["apples", "Bread", "lemons", "Oat milk"], "and comes back where it was")
    }

    func testTheSwitcherLineCountsWhatIsLeftAndThereIsNeverABadge() async {
        let world = PondWorld()
        let (mine, theirs) = models(world)
        XCTAssertEqual(mine.summary, MiniAppSummary(badge: 0, line: "Nothing to buy"))
        mine.add("Oat milk")
        mine.add("Lemons")
        XCTAssertEqual(mine.summary, MiniAppSummary(badge: 0, line: "2 to buy"))
        await world.settle()
        XCTAssertEqual(theirs.summary.line, "2 to buy")
        theirs.toggle(theirs.items[0].key)
        theirs.toggle(theirs.items[0].key)
        XCTAssertEqual(theirs.summary, MiniAppSummary(badge: 0, line: "Nothing to buy"), "everything is ticked off")
        XCTAssertEqual(theirs.remaining, 0)
    }

    func testANameIsTrimmedCutAtTheLimitAndAnEmptyOneAddsNothing() {
        let world = PondWorld()
        let mine = models(world).mine
        XCTAssertFalse(mine.add(""))
        XCTAssertFalse(mine.add("  \n "))
        XCTAssertTrue(mine.items.isEmpty)
        XCTAssertTrue(mine.add("  Oat milk \n"))
        XCTAssertTrue(mine.add(String(repeating: "x", count: 500)))
        XCTAssertEqual(mine.items.compactMap(\.value?.name.count).sorted(), [8, Grocery.nameLimit])
    }

    func testTheOtherPhoneIsToldWhoAddedWhat() async {
        let world = PondWorld()
        let (mine, _) = models(world)
        // What a phone finds on its first sync is history, and history is not announced.
        mine.add("Bread")
        await world.settle()
        XCTAssertTrue(world.phone(1).notices.isEmpty)

        mine.add("Oat milk")
        await world.settle()
        XCTAssertTrue(world.phone(0).notices.isEmpty, "nobody is told about their own item")
        let told = world.phone(1).notices
        XCTAssertEqual(told.map(\.notify), [Notify(title: "Groceries", body: "Juno added Oat milk.", link: "pond://grocery")])
        // The link in it is one the shell hands back to this mini app, which understands it.
        let link = DeepLink(URL(string: "pond://grocery")!)
        XCTAssertEqual(link?.app, Grocery.id)
        XCTAssertEqual(link.map(mine.open), true)
        XCTAssertFalse(mine.open(DeepLink(app: Grocery.id, path: ["aisle", "3"])))
    }

    func testAnItemAddedOfflineWaitsAndGoesWhenThePhoneIsBack() async {
        let world = PondWorld()
        let (mine, theirs) = models(world)
        world.phone(0).isOffline = true
        mine.add("Oat milk")
        await world.settle()
        XCTAssertEqual(mine.items.map(\.isPending), [true], "kept on the phone")
        XCTAssertTrue(theirs.items.isEmpty)

        world.phone(0).isOffline = false
        await world.settle()
        XCTAssertEqual(names(theirs), ["Oat milk"])
        XCTAssertEqual(mine.items.map(\.isPending), [false])
    }

    func testTickedOffItemsAreClearedForBoth() async {
        let world = PondWorld()
        let (mine, theirs) = models(world)
        for name in ["Bread", "Lemons", "Oat milk"] { mine.add(name) }
        await world.settle()
        theirs.toggle(theirs.items[0].key)
        theirs.toggle(theirs.items[0].key)
        await world.settle()
        XCTAssertEqual(mine.remaining, 1)

        mine.clearDone()
        await world.settle()
        XCTAssertEqual(names(mine), ["Oat milk"])
        XCTAssertEqual(names(theirs), ["Oat milk"])
    }

    func testTheListIsStillThereAfterTheAppIsClosedAndOpenedAgain() async {
        let world = PondWorld()
        var mine = models(world).mine
        mine.add("Oat milk")
        // Closed before anything was sent: the item is on this phone's disk.
        world.phone(0).relaunch()
        mine = GroceryModel(world.phone(0).context(for: Grocery.id))
        XCTAssertEqual(names(mine), ["Oat milk"])
        await world.settle()
        XCTAssertEqual(names(models(world).theirs), ["Oat milk"])
    }

    func testAnItemFromANewerBuildIsLeftOutAndNotCounted() async {
        let world = PondWorld()
        let (mine, theirs) = models(world)
        // A later version of this mini app writes items in a shape this build must not touch.
        struct LaterItem: Codable, Sendable { var title: String }
        let later = RecordCollection<LaterItem>("grocery.items", version: 2)
        world.phone(1).records.put(LaterItem(title: "Oat milk"), in: later, key: "later")
        theirs.add("Lemons")
        await world.settle()
        XCTAssertEqual(names(mine), ["Lemons"])
        XCTAssertEqual(mine.summary.line, "1 to buy")
    }

    func testTheDescriptorIsWhatTheShellRegisters() async throws {
        XCTAssertEqual(Grocery.descriptor.id, "grocery")
        XCTAssertTrue(Grocery.id.isWellFormed)
        XCTAssertEqual(Grocery.descriptor.title, "Groceries")
        XCTAssertEqual(Grocery.descriptor.symbol, "cart")
        XCTAssertEqual(Grocery.items.name, "grocery.items")

        // The model the descriptor makes is a working one, and it has a folder of its own.
        let world = PondWorld()
        let context = world.phone(0).context(for: Grocery.id)
        let made = Grocery.descriptor.make(context)
        made.add("Oat milk")
        XCTAssertEqual(made.items.count, 1)
        XCTAssertEqual(context.store.directory.lastPathComponent, "grocery")
        XCTAssertEqual(context.me.name, "Juno")
        XCTAssertEqual(context.partner?.name, "Miles")
    }
}
#endif
