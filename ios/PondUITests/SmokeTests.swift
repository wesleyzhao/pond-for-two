import XCTest

/// Drives the app end to end against the in-memory demo couple and photographs each screen.
final class AppFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(signedIn: Bool = true) {
        app.launchArguments += ["-demo", "1"]
        if !signedIn { app.launchArguments += ["-demoSignedOut", "1"] }
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        if !found.waitForExistence(timeout: timeout) {
            snap("failed-waiting-for-\(identifier)")
            XCTFail("\(identifier) never appeared", file: file, line: line)
        }
        return found
    }

    func testOnboardingAsksWhoIsHoldingThePhone() {
        launch(signedIn: false)
        waitFor("choose.title", timeout: 40)
        snap("01-choose-member")

        // Someone whose space this is not can get to the welcome screen, and back.
        waitFor("choose.otherInvite").tap()
        waitFor("welcome.back")
        snap("03-welcome-from-choose")
        element("welcome.back").tap()
        waitFor("choose.title")

        waitFor("member.juno").tap()
        waitFor("choose.continue").tap()
        waitFor("post.like", timeout: 30)
        snap("02-feed-after-choosing")
    }

    // The pictures of the two shell tests are named "shell-1" to "shell-7", in the order they
    // are taken. A bare number in front would read as one of the numbered pictures of
    // docs/design/visual.md, where 41 and 46 are other screens.

    func testThePondButtonLeadsToTheOtherMiniAppsAndBack() {
        launch()
        waitFor("post.like", timeout: 40)

        // From the feed to the switcher: one tile per mini app, the feed's ringed.
        waitFor("pond.switcher").tap()
        waitFor("pond.tile.instaduck")
        XCTAssertTrue(element("pond.tile.daily").exists)
        XCTAssertTrue(element("pond.tile.questions").exists)
        XCTAssertTrue(element("pond.tile.lift").exists)
        snap("shell-1-switcher")

        // Ripple opens on its root, and has the way back out.
        element("pond.tile.daily").tap()
        waitFor("ripple.root")
        snap("shell-2-ripple")
        waitFor("pond.switcher").tap()
        waitFor("pond.tile.instaduck").tap()
        waitFor("post.like")

        // The button closes what it opened.
        waitFor("pond.switcher").tap()
        waitFor("pond.tile.daily")
        waitFor("pond.switcher").tap()
        XCTAssertTrue(element("post.like").waitForExistence(timeout: 5))
        // The tiles are gone once the switcher has faded out.
        XCTAssertTrue(element("pond.tile.daily").waitForNonExistence(timeout: 5))
    }

    func testPondSettingsArrangeTheMiniAppsAndSwitchPerson() {
        launch()
        waitFor("post.like", timeout: 40)
        waitFor("pond.switcher").tap()
        waitFor("pond.settings").tap()
        waitFor("pond.settings.switch")
        snap("shell-3-pond-settings")

        // Off takes the mini app's tile away, and on brings it back.
        flipSwitch("pond.settings.miniApp.daily")
        waitFor("pond.settings.done").tap()
        XCTAssertTrue(element("pond.tile.daily").waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("pond.tile.instaduck").exists)
        waitFor("pond.settings").tap()
        flipSwitch("pond.settings.miniApp.daily")

        // "Change the order" brings the arrows out, an arrow moves its row at once, and
        // "Done" puts them away and stays.
        waitFor("pond.settings.reorder").tap()
        XCTAssertTrue(element("pond.settings.reorder").waitForNonExistence(timeout: 5))
        waitFor("pond.settings.miniApp.lift.up").tap()
        snap("shell-4-pond-settings-reordering")
        waitFor("pond.settings.miniApp.lift.down").tap()
        waitFor("pond.settings.done").tap()
        waitFor("pond.settings.reorder")
        XCTAssertFalse(element("pond.settings.miniApp.lift.up").exists)

        // The rows that push.
        waitFor("pond.settings.settings.instaduck").tap()
        waitFor("settings.feedMode")
        snap("shell-5-pond-settings-instaduck")
        app.navigationBars.buttons.firstMatch.tap()
        waitFor("pond.settings.timeZone").tap()
        waitFor("pond.settings.timeZone.list")
        snap("shell-6-pond-settings-time-zone")
        app.navigationBars.buttons.firstMatch.tap()
        waitFor("pond.settings.diagnostics").tap()
        waitFor("pond.settings.diagnostics.copy")
        snap("shell-7-pond-settings-diagnostics")
        app.navigationBars.buttons.firstMatch.tap()
        waitFor("pond.settings.done").tap()
        waitFor("pond.tile.daily")

        // Switching person is Pond's, and ends at "Who's holding this phone?".
        waitFor("pond.settings").tap()
        waitFor("pond.settings.switch").tap()
        let confirm = app.buttons["Switch"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        waitFor("choose.title")
    }

    /// Turns the switch of a row of Pond settings. The row is wider than its switch, and a
    /// tap in the middle of it turns nothing.
    private func flipSwitch(_ identifier: String) {
        let row = waitFor(identifier)
        let inner = row.switches.firstMatch
        (inner.exists ? inner : row).tap()
    }

    func testFeedLikeSaveAndModes() {
        launch()
        let like = waitFor("post.like", timeout: 40)
        XCTAssertTrue(element("stories.tray").exists)
        snap("10-feed")

        // The demo's first post may already be liked; either way a tap flips it.
        let flipped = like.label == "Like" ? "Unlike" : "Like"
        like.tap()
        XCTAssertTrue(app.buttons[flipped].firstMatch.waitForExistence(timeout: 5))
        let save = waitFor("post.save")
        let saved = save.label == "Save" ? "Remove from saved" : "Save"
        save.tap()
        XCTAssertTrue(app.buttons[saved].firstMatch.waitForExistence(timeout: 5))
        snap("11-feed-liked-saved")

        element("post.media").doubleTap()
        snap("12-feed-double-tap")

        app.swipeUp(velocity: .fast)
        app.swipeUp(velocity: .fast)
        snap("13-feed-scrolled")

        // The header hides while reading down; bring it back before using its menu.
        app.swipeDown(velocity: .slow)
        waitFor("feed.modeMenu").tap()
        app.buttons["Latest"].firstMatch.tap()
        waitFor("post.like")
        XCTAssertTrue(app.staticTexts["Latest"].waitForExistence(timeout: 5))
        snap("14-feed-latest")
    }

    func testCommentsSheet() {
        launch()
        waitFor("post.comment", timeout: 40).tap()
        let field = waitFor("comments.field")
        snap("20-comments")
        field.tap()
        field.typeText("Best day ever")
        waitFor("comments.post").tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Best day ever'")).firstMatch.waitForExistence(timeout: 5))
        snap("21-comments-posted")
    }

    func testStories() {
        launch()
        waitFor("post.like", timeout: 40)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'story.'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        waitFor("story.close")
        snap("30-story")
        waitFor("story.next").tap()
        snap("31-story-next")
        waitFor("story.like").tap()
        snap("32-story-liked")
        element("story.close").tap()
        waitFor("post.like")
    }

    func testSearchPlacesProfileAndSettings() {
        launch()
        waitFor("post.like", timeout: 40)

        waitFor("tab.search").tap()
        waitFor("explore.tile")
        snap("40-explore")
        let field = waitFor("search.field")
        field.tap()
        waitFor("search.cancel")
        snap("41-search-suggestions")
        field.typeText("a")
        waitFor("search.result")
        snap("42-search-results")
        element("search.result").tap()
        waitFor("grid.tile")
        snap("43-collection")
        element("grid.tile").tap()
        waitFor("post.like")
        snap("44-post-list")

        // A map that is still fetching tiles keeps the app busy, and every query waits for it.
        waitFor("tab.places").tap()
        waitFor("places.toggle", timeout: 90)
        snap("50-places-map")
        element("places.toggle").tap()
        waitFor("places.row", timeout: 90)
        snap("51-places-list")
        app.swipeUp(velocity: .fast)
        app.swipeUp(velocity: .fast)
        snap("52-places-list-end")

        waitFor("tab.profile").tap()
        waitFor("profile.settings")
        snap("60-profile")
        waitFor("profile.tab.liked").tap()
        snap("61-profile-liked")
        element("profile.settings").tap()
        waitFor("settings.feedMode")
        snap("62-settings")

        // The space's albums are listed. With one album there is nothing to remove; a second
        // one can be taken out again.
        waitFor("settings.album")
        XCTAssertFalse(element("settings.album.more").exists, "the only album cannot be removed")
        waitFor("settings.addAlbum").tap()
        let link = app.alerts.textFields.firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        link.typeText("https://photos.app.goo.gl/demoSecondAlbum")
        app.alerts.buttons["Add"].tap()
        let more = app.descendants(matching: .any).matching(identifier: "settings.album.more")
        XCTAssertTrue(more.firstMatch.waitForExistence(timeout: 10))
        snap("63-settings-two-albums")
        more.element(boundBy: 1).tap()
        app.buttons["Remove album"].firstMatch.tap()
        // The question that follows has a button of the same name; its explanation tells them apart.
        let question = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nothing is deleted from Google Photos'")).firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        snap("64-settings-remove-album")
        app.buttons["Remove album"].firstMatch.tap()
        // One album is left, and the last one cannot be removed.
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: more.firstMatch)], timeout: 10)
        snap("65-settings-album-removed")
    }

    func testActivity() {
        launch()
        waitFor("feed.activity", timeout: 40).tap()
        waitFor("activity.row")
        snap("70-activity")
    }
}
