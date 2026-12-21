import XCTest
@testable import PondCore

// The worked example of Sources/PondCore/Records/README.md, kept compiling and passing here.
// When one changes, change the other.

struct GroceryItem: Codable, Equatable, Sendable {
    var name: String
    var done = false
}

struct DailyPhoto: Codable, Equatable, Sendable {
    var photo: String
    var caption: String
}

enum Grocery {
    /// One list for the space: either member adds, ticks and removes.
    static let items = RecordCollection<GroceryItem>("grocery.items")
}

enum Daily {
    /// One photo per member per day, hidden from the other until both have posted.
    static let photos = RecordCollection<DailyPhoto>("daily.photos", ownership: .own, rule: .sealed)
}

@MainActor
final class RecordsExampleTests: XCTestCase {
    func testAnItemAddedOnOnePhoneShowsOnTheOther() async {
        let world = PondWorld()
        let mine = world.phone(0).records, theirs = world.phone(1).records

        mine.put(GroceryItem(name: "Oat milk"), in: Grocery.items, key: "3f0c1a52-8f0e-4a43-9a53-0c2f3f6f1d11")
        XCTAssertEqual(mine.all(Grocery.items).map(\.isPending), [true])
        await world.settle()
        XCTAssertEqual(theirs.all(Grocery.items).map(\.value?.name), ["Oat milk"])
        XCTAssertEqual(mine.all(Grocery.items).map(\.isPending), [false])

        theirs.update(in: Grocery.items, key: theirs.all(Grocery.items)[0].key) { $0.done.toggle() }
        await world.settle()
        XCTAssertEqual(mine.all(Grocery.items)[0].value?.done, true)

        mine.delete(from: Grocery.items, key: mine.all(Grocery.items)[0].key)
        await world.settle()
        XCTAssertTrue(theirs.all(Grocery.items).isEmpty)
    }

    func testAPhotoStaysSealedUntilBothHavePosted() async {
        let world = PondWorld()
        let mine = world.phone(0).records, theirs = world.phone(1).records
        let today = "2026-12-20"

        let photo = Attachment(data: Data([0xFF, 0xD8, 0xFF, 0xE0]), contentType: "image/jpeg")
        mine.put(
            DailyPhoto(photo: photo.id, caption: "Lunch"), in: Daily.photos, key: today,
            notify: Notify(title: "Theo", body: "posted today's photo", link: "pond://daily"),
            attachments: [photo]
        )
        await world.settle()

        // The other member sees that there is a photo, and when, and nothing else.
        let sealed = theirs.get(Daily.photos, key: today, of: mine.me)
        XCTAssertEqual(sealed?.isSealed, true)
        XCTAssertNil(sealed?.value)

        theirs.put(DailyPhoto(photo: Attachment.newID(), caption: "Desk"), in: Daily.photos, key: today)
        await world.settle()

        // Both have posted: each reads the other's.
        XCTAssertEqual(theirs.get(Daily.photos, key: today, of: mine.me)?.value?.caption, "Lunch")
        XCTAssertEqual(mine.get(Daily.photos, key: today, of: theirs.me)?.value?.caption, "Desk")
        let bytes = try? await theirs.media(photo.id)
        XCTAssertEqual(bytes?.data, photo.data)

        // A sealed record is written once: a second post loses and says so.
        mine.put(DailyPhoto(photo: photo.id, caption: "A better one"), in: Daily.photos, key: today)
        await world.settle()
        XCTAssertEqual(mine.get(Daily.photos, key: today)?.value?.caption, "Lunch")
        XCTAssertEqual(mine.failures.map(\.kind), [.conflict])
    }
}
