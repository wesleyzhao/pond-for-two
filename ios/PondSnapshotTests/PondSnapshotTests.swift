import ObjectiveC
import XCTest

/// Empties the snapshot directory, renders every registered snapshot to a PNG, one test per
/// picture, then checks that the directory holds exactly the registered names.
///
/// The tests are made at run time from `SnapshotRegistry`, so adding a picture is one line
/// there and a broken screen fails under its own name without stopping the others. The suite
/// is put together by hand to keep the emptying first and the check last.
final class PondSnapshotTests: XCTestCase {
    override class var defaultTestSuite: XCTestSuite {
        let suite = XCTestSuite(name: "PondSnapshotTests")
        suite.addTest(PondSnapshotTests(selector: #selector(testAAStartWithAnEmptyDirectory)))
        for snapshot in SnapshotRegistry.all {
            let selector = NSSelectorFromString("test_" + Self.methodName(for: snapshot.name))
            let body: @convention(block) (PondSnapshotTests) -> Void = { test in
                test.render(snapshot)
            }
            class_addMethod(
                PondSnapshotTests.self, selector,
                imp_implementationWithBlock(unsafeBitCast(body, to: AnyObject.self)), "v@:"
            )
            suite.addTest(PondSnapshotTests(selector: selector))
        }
        suite.addTest(PondSnapshotTests(selector: #selector(testZZEveryRegisteredSnapshotWasWritten)))
        return suite
    }

    /// A snapshot's name as part of a method name: letters, digits and underscores.
    private static func methodName(for name: String) -> String {
        String(name.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// A test method cannot be async when it is added at run time, so the work runs in a task
    /// on the main actor while the test waits for it.
    private func render(_ snapshot: SnapshotCase) {
        let finished = expectation(description: snapshot.name)
        let outcome = Outcome()
        Task { @MainActor in
            do {
                try await snapshot.render()
            } catch {
                outcome.error = error
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 120)
        if let error = outcome.error {
            XCTFail("\(snapshot.name): \(error)")
        }
    }

    @objc @MainActor func testAAStartWithAnEmptyDirectory() {
        SnapshotRenderer.emptyDirectory()
        XCTAssertTrue(SnapshotRenderer.writtenNames().isEmpty)
    }

    @objc @MainActor func testZZEveryRegisteredSnapshotWasWritten() {
        let registered = SnapshotRegistry.all.map(\.name)
        XCTAssertEqual(Set(registered).count, registered.count, "two snapshots share a name")
        let written = SnapshotRenderer.writtenNames()
        let missing = Set(registered).subtracting(written).sorted()
        let unexpected = written.subtracting(registered).sorted()
        XCTAssertTrue(missing.isEmpty, "registered but not written: \(missing.joined(separator: ", "))")
        XCTAssertTrue(unexpected.isEmpty, "written but not registered: \(unexpected.joined(separator: ", "))")
        NSLog("%@", "POND_SNAPSHOT_COUNT=\(written.count)")
    }
}

/// What a render task leaves for the test that waits for it.
private final class Outcome: @unchecked Sendable {
    var error: Error?
}
