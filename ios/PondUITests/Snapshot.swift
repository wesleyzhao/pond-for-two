import XCTest

extension XCTestCase {
    /// Attach a named full-screen screenshot. CI exports these from the result bundle.
    func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
