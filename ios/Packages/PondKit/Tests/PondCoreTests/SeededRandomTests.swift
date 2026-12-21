import XCTest
import PondCore

final class SeededRandomTests: XCTestCase {
    func testSeededRandomIsDeterministicAndWeightedSampleRespectsZeroWeights() {
        var a = SeededRandom("2026-12-19", "morning", 0)
        var b = SeededRandom("2026-12-19", "morning", 0)
        XCTAssertEqual((0..<5).map { _ in a.next() }, (0..<5).map { _ in b.next() })
        var rng = SeededRandom(seed: 42)
        let picked = [1, 2, 3, 4, 5].weightedSample(3, using: &rng) { $0 == 3 ? 0 : 1 }
        XCTAssertEqual(picked.count, 3)
        XCTAssertFalse(picked.contains(3))
        XCTAssertEqual(Set(picked).count, 3)
    }
}
