import XCTest
@testable import PondCore

/// Files a build from before mini apps had folders of their own kept directly in the phone's
/// folder: the shell moves the ones a mini app claims into that mini app's folder before its
/// model is made, and removes what stayed behind when the space is left.
@MainActor
final class EarlierFilesTests: ShellTestCase {
    private func write(_ text: String, to name: String, in folder: URL? = nil) throws {
        let folder = folder ?? directory!
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(FakeModel.Note(text: text)).write(to: folder.appendingPathComponent(name))
    }

    private var feedFolder: URL { directory.appendingPathComponent("apps/fake") }

    func testAFileAMiniAppClaimsIsInItsFolderBeforeItsModelIsMade() async throws {
        registry.earlierFiles["fake"] = ["note.json", "note.corrupt.json"]
        try write("from the build before", to: "note.json")
        try write("unreadable then", to: "note.corrupt.json")
        try write("nobody's", to: "stranger.json")

        _ = await readyShell()
        let model = try XCTUnwrap(registry.made.first)
        XCTAssertEqual(model.noteWhenMade?.text, "from the build before", "the model found it where it keeps its files")
        XCTAssertTrue(files().contains("apps/fake/note.json"))
        XCTAssertTrue(files().contains("apps/fake/note.corrupt.json"))
        XCTAssertFalse(files().contains("note.json"), "moved, not copied")
        XCTAssertFalse(files().contains("note.corrupt.json"))
        XCTAssertTrue(files().contains("stranger.json"), "a file no mini app claims is left alone")
    }

    func testOnlyTheMiniAppThatClaimsAFileGetsIt() async throws {
        registry.earlierFiles["two"] = ["note.json"]
        try write("for the second one", to: "note.json")
        _ = await readyShell(["one", "two"])
        XCTAssertNil(registry.models(of: "one").first?.noteWhenMade)
        XCTAssertEqual(registry.models(of: "two").first?.noteWhenMade?.text, "for the second one")
    }

    func testAMiniAppThatIsTurnedOffStillGetsItsFiles() async throws {
        registry.earlierFiles["two"] = ["note.json"]
        try write("for the second one", to: "note.json")
        let shell = await readyShell(["one", "two"])
        shell.arrange(order: ["one", "two"], hidden: ["two"])
        await shell.records?.sync()

        // The next launch finds the second mini app off, and the build before left it a file.
        try FileManager.default.removeItem(at: directory.appendingPathComponent("apps/two"))
        try write("left at the top", to: "note.json")
        let relaunched = self.shell(["one", "two"])
        await relaunched.space.start()
        XCTAssertEqual(relaunched.arrangement.map(\.id), ["one"])
        XCTAssertTrue(files().contains("apps/two/note.json"), "there for the day it is turned on")
        XCTAssertFalse(files().contains("note.json"))
    }

    func testAFileAlreadyInTheFolderIsNotReplacedAndTheOldOneGoesWhenTheSpaceIsLeft() async throws {
        registry.earlierFiles["fake"] = ["note.json"]
        try write("from the build before", to: "note.json")
        try write("newer", to: "note.json", in: feedFolder)

        let shell = await readyShell(["fake"], environment(builtIn: nil))
        XCTAssertEqual(registry.made.first?.noteWhenMade?.text, "newer")
        XCTAssertTrue(files().contains("note.json"), "the old one is not deleted while the space is in use")

        await shell.space.leaveSpace()
        XCTAssertEqual(files(), [], "leaving the space leaves nothing behind, in the folders or outside them")
    }

    func testTheSpaceLayersOwnFilesCannotBeClaimed() async throws {
        registry.earlierFiles["fake"] = ["session.json", "space.json", "pending-join.json", "refused-session.json", "apps", "records"]
        let shell = await readyShell(["fake"], environment(builtIn: nil))
        XCTAssertEqual(store.load(.session), Couple.session)
        XCTAssertEqual(store.load(.space), Couple.space)
        XCTAssertFalse(files().contains { $0.hasPrefix("apps/fake/s") }, "nothing of the shell's was moved")

        let relaunched = self.shell(["fake"], environment(builtIn: nil))
        await relaunched.space.start()
        XCTAssertEqual(relaunched.space.phase, .ready, "the phone is still in its space")
        _ = shell
    }

    func testJoiningAnotherSpaceDoesNotCarryTheOldSpacesFilesIntoIt() async throws {
        // The build before was closed on "who is holding this phone?" for a new space, with
        // the files of the space it was in before still at the top of the folder.
        registry.earlierFiles["fake"] = ["note.json"]
        let other = Invite("other.secret")!
        let theirs = Space(id: other.spaceID, name: "Another couple", handle: "another", members: Couple.space.members)
        backend.space = theirs
        backend.invite = other
        try store.save(Couple.space, to: .space)
        try store.save(Store.PendingJoin(invite: other, space: theirs), to: .pendingJoin)
        try write("of the old space", to: "note.json")

        let shell = shell(["fake"], environment(builtIn: nil))
        await shell.space.start()
        XCTAssertEqual(shell.space.phase, .choosingMember(theirs))
        await shell.space.choose(Couple.juno)
        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertNil(registry.made.first?.noteWhenMade, "the new space starts without the old one's files")
        XCTAssertFalse(files().contains("note.json"))
    }

    func testWhichFilesAreTheSpaceLayersOwn() {
        for name in ["session.json", "space.json", "pending-join.json", "refused-session.json", "session.corrupt.json", "space.corrupt.json"] {
            XCTAssertTrue(Store.isSpaceLayerFile(name), name)
        }
        for name in ["note.json", "social-juno.json", "sessions.json", "apps", "records", "session.txt", ""] {
            XCTAssertFalse(Store.isSpaceLayerFile(name), name)
        }
    }
}
