import XCTest
@testable import PondCore

final class SpaceTests: XCTestCase {
    func testInviteParsesAndPrintsAsSpaceDotSecret() throws {
        let invite = try XCTUnwrap(Invite("sp_7Gq-2.Zk3_x-9A"))
        XCTAssertEqual(invite.spaceID, "sp_7Gq-2")
        XCTAssertEqual(invite.secret, "Zk3_x-9A")
        XCTAssertEqual(invite.description, "sp_7Gq-2.Zk3_x-9A")
        XCTAssertEqual(Invite("  sp1.secret\n"), Invite("sp1.secret"), "pasted invites often carry whitespace")
        XCTAssertEqual(Invite("0b5e2c1a-0000-4000-8000-000000000001.aB+/9~=")?.secret, "aB+/9~=", "any Bearer-safe secret is fine")
    }

    func testInviteRejectsMalformedStrings() {
        for bad in ["", ".", "space", "space.", ".secret", "a.b.c", "a b.c", "a.b c", "a.b?x=1", "a.b\"", "é.x", "https://x.y/z"] {
            XCTAssertNil(Invite(bad), "\(bad) should not parse")
        }
    }

    func testSessionRoundTripsAndRefusesAMalformedInvite() throws {
        let session = Session(baseURL: URL(string: "https://example.test/api")!, invite: Invite("sp1.s3cret")!, me: "m1")
        let data = try JSONEncoder().encode(session)
        XCTAssertEqual(try JSONDecoder().decode(Session.self, from: data), session)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""invite":"sp1.s3cret""#))

        let broken = #"{"baseURL":"https://example.test","invite":"nodot","me":"m1"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(Session.self, from: Data(broken.utf8)))
    }

    func testSpaceDecodesTheDocumentedShapeAndToleratesNulls() throws {
        let json = #"""
        {"id":"sp1","name":"A & B","handle":"ab","bio":"hello","avatarKey":"k1","anniversary":"2021-06-12",
         "members":[{"id":"m1","name":"A","handle":"a","avatarKey":"k2"},{"id":"m2","name":"B","handle":null,"avatarKey":null}]}
        """#
        let space = try JSONDecoder().decode(Space.self, from: Data(json.utf8))
        XCTAssertEqual(space, Space(
            id: "sp1", name: "A & B", handle: "ab", bio: "hello", avatarKey: "k1",
            anniversary: DayStamp(year: 2021, month: 6, day: 12),
            members: [Member(id: "m1", name: "A", handle: "a", avatarKey: "k2"), Member(id: "m2", name: "B", handle: "")]
        ))
        XCTAssertEqual(space.member("m2")?.name, "B")
        XCTAssertEqual(space.others(than: "m1").map(\.id), ["m2"])
        XCTAssertEqual(try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(space)), space)

        let bare = try JSONDecoder().decode(Space.self, from: Data(#"{"id":"sp1","name":"A & B","bio":null,"anniversary":null,"members":[]}"#.utf8))
        XCTAssertEqual(bare, Space(id: "sp1", name: "A & B", handle: "", members: []))
    }

    func testAnniversaryAcceptsATimestampAndIgnoresNonsense() {
        XCTAssertEqual(DayStamp(wire: "2021-06-12T00:00:00.000Z"), DayStamp(year: 2021, month: 6, day: 12))
        for bad in ["", "2021-06", "2021-13-01", "2021-00-10", "2021-06-32", "June 12", "2021/06/12"] {
            XCTAssertNil(DayStamp(wire: bad), "\(bad) should not parse")
        }
    }
}
