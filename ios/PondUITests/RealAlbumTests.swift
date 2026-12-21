import XCTest

/// Walks the space this build was compiled with (`POND_INVITE`), over the network, and
/// photographs every screen. It needs the backend and Google, so it only runs when asked:
/// `TEST_RUNNER_POND_REAL=1 scripts/ui_tests_local.sh` asks for it.
final class RealAlbumTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["POND_REAL"] == "1", "only on request")
        continueAfterFailure = true
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        if !found.waitForExistence(timeout: timeout) {
            snap("failed-waiting-for-\(identifier)")
            XCTFail("\(identifier) never appeared", file: file, line: line)
        }
        return found
    }

    /// Photos arrive over the network after the layout does.
    private func settledSnap(_ name: String, after seconds: TimeInterval = 5) {
        Thread.sleep(forTimeInterval: seconds)
        snap(name)
    }

    func testEveryScreenWithTheRealAlbum() throws {
        app.launch()

        // The first request may have to wake the backend and read the albums from Google.
        let choose = element("choose.title")
        guard choose.waitForExistence(timeout: 120) else {
            snap("r00-did-not-open")
            return XCTFail("the build's own space never opened")
        }
        snap("r01-choose-member")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'member.'")).firstMatch.tap()
        waitFor("choose.continue").tap()

        waitFor("post.like", timeout: 120)
        settledSnap("r10-feed", after: 8)
        for index in 1...4 {
            app.swipeUp(velocity: .slow)
            settledSnap("r1\(index)-feed-scrolled", after: 4)
        }

        // Back to the top, where the stories are.
        waitFor("tab.home").tap()
        let story = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'story.'")).firstMatch
        if story.waitForExistence(timeout: 15) {
            story.tap()
            waitFor("story.close")
            settledSnap("r20-story", after: 4)
            element("story.next").tap()
            settledSnap("r21-story-next", after: 3)
            element("story.close").tap()
        } else {
            XCTFail("no stories with the real album")
        }

        waitFor("post.comment").tap()
        waitFor("comments.field")
        settledSnap("r25-comments", after: 2)
        // Pull the sheet down by its title, as a thumb would.
        let title = app.staticTexts["Comments"].firstMatch
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(element("comments.field").waitForNonExistence(timeout: 10), "the comments sheet stayed up")

        waitFor("tab.search").tap()
        waitFor("explore.tile")
        settledSnap("r30-explore", after: 8)
        let field = waitFor("search.field")
        field.tap()
        waitFor("search.cancel")
        settledSnap("r31-search-suggestions", after: 3)
        field.typeText("s")
        waitFor("search.result")
        settledSnap("r32-search-results", after: 3)
        element("search.result").tap()
        waitFor("grid.tile")
        settledSnap("r33-collection", after: 5)
        // XCUITest reports this tile as not hittable (cause not found) although a touch at its
        // centre opens it, so the walk taps where a finger would.
        let tile = element("grid.tile")
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        waitFor("post.like")
        settledSnap("r34-post-list", after: 5)
        app.navigationBars.buttons.firstMatch.tap()
        waitFor("grid.tile")

        waitFor("tab.places").tap()
        waitFor("places.toggle", timeout: 90)
        settledSnap("r40-places-map", after: 8)
        let pin = element("places.pin")
        if pin.waitForExistence(timeout: 10) {
            pin.tap()
            if element("places.card").waitForExistence(timeout: 5) {
                settledSnap("r41-places-card", after: 4)
                element("places.card.close").tap()
            }
        }
        element("places.toggle").tap()
        waitFor("places.row", timeout: 90)
        settledSnap("r42-places-list", after: 4)
        // The end of a long list: its last row has to clear the tab bar.
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        settledSnap("r43-places-list-end", after: 3)

        waitFor("tab.profile").tap()
        waitFor("profile.settings")
        settledSnap("r50-profile", after: 6)
        app.swipeUp(velocity: .slow)
        settledSnap("r51-profile-grid", after: 5)
        for _ in 0..<14 { app.swipeUp(velocity: .fast) }
        settledSnap("r52-profile-grid-end", after: 5)
    }
}
