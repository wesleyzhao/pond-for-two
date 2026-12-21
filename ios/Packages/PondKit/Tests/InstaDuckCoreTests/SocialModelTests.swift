import XCTest
@testable import InstaDuckCore
import PondCore

final class SocialModelTests: XCTestCase {
    func testCommentIDIsLowercasedSoDeviceAndServerSpellingsMatch() {
        let comment = Comment(id: "0B5E2C1A-AAAA-4000-8000-00000000000F", photo: "k", author: "m1", text: "x", createdAt: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(comment.id, "0b5e2c1a-aaaa-4000-8000-00000000000f")
    }
}
