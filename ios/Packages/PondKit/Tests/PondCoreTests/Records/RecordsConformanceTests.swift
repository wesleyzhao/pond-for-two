import PondCore
import XCTest

/// docs/conformance/records.json against the in-memory server: the proof that the test double
/// every other test stands on answers as the contract says, and so as the backend does.
final class RecordsConformanceTests: XCTestCase {
    /// What the in-memory runner leaves out, with the reason docs/conformance/README.md gives:
    /// it has `fresh` and `clock`, and these need a capability it lacks.
    static let leftOut: [String: [String]] = [
        "media/cache-headers": ["http"],
        "auth/no-credential-or-a-wrong-one": ["http"],
        "auth/invite-names-a-stranger": ["http"],
        "auth/invite-form-on-record-routes": ["http", "header-auth"],
        "auth/device-only-on-record-routes": ["http", "device-only"],
        "devices/enroll-and-act-as-the-member": ["http"],
        "devices/removed-device-is-refused": ["http"],
        "devices/update-me": ["http"],
        "devices/which-credential-opens-what": ["http"],
        "devices/the-writer-is-the-device": ["http"],
    ]

    func testEveryScenarioTheInMemoryRunnerCanRunPasses() async throws {
        // A missing file throws here, which fails the test: it is never skipped.
        let file = try ConformanceFile.load()
        XCTAssertEqual(file.scenarios.count, 64, "the README counts 64 scenarios")

        let runner = ConformanceRunner(backend: InMemoryConformanceBackend(), seed: 2026)
        let report = await runner.run(file)

        XCTAssertEqual(report.failures, [], "\(report.failures.count) of \(report.ran.count) scenarios failed")
        XCTAssertEqual(report.ran.count, 54, "the README says the in-memory runner runs 54")
        let skipped = Dictionary(uniqueKeysWithValues: report.skipped.map { ($0.name, $0.missing) })
        XCTAssertEqual(skipped, Self.leftOut, "exactly the scenarios that need http are left out, and nothing else")
        XCTAssertEqual(report.ran.count + report.skipped.count, file.scenarios.count)
    }

    /// The runner itself must be able to fail: a server that breaks a rule is caught.
    func testARunnerNoticesABrokenRule() async throws {
        let file = try ConformanceFile.load()
        let backend = InMemoryConformanceBackend()
        backend.breaksOnceRule = true
        let report = await ConformanceRunner(backend: backend, seed: 1).run(file, only: ["once/first-write-wins", "pull/nothing-new"])
        XCTAssertEqual(report.ran, ["pull/nothing-new", "once/first-write-wins"])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertTrue(report.failures.first?.hasPrefix("once/first-write-wins: step ") ?? false, "\(report.failures)")
    }
}
