import XCTest
import DailyCore

final class DailyPhotoSizingTests: XCTestCase {
    private typealias Sizing = DailyPhotoSizing

    func testTheLimitAndTheTargetSizesAreTheDesigns() {
        XCTAssertEqual(Sizing.maximumBytes(for: .back), 240_000)
        XCTAssertEqual(Sizing.maximumBytes(for: .front), 120_000)
        XCTAssertLessThan(Sizing.maximumBytes(for: .back) + Sizing.maximumBytes(for: .front), 400_000, "a day costs well under half a megabyte")
        XCTAssertEqual(Sizing.backLongEdge, 1280)
        XCTAssertEqual(Sizing.frontLongEdge, 720)
        XCTAssertEqual(Sizing.firstAttempt(for: .back).longEdge, 1280)
        XCTAssertEqual(Sizing.firstAttempt(for: .front).longEdge, 720)
        XCTAssertEqual(Sizing.firstAttempt(for: .back).quality, 0.8)
        XCTAssertEqual(Sizing.firstAttempt(for: .back).step, 0)
    }

    func testTheLadderLowersQualityAtFullSizeAndThenShrinksThePhoto() {
        XCTAssertEqual(Sizing.ladder(for: .back).map(\.longEdge), [1280, 1280, 1280, 1280, 960, 720])
        XCTAssertEqual(Sizing.ladder(for: .back).map(\.quality), [0.8, 0.7, 0.6, 0.5, 0.5, 0.5])
        XCTAssertEqual(Sizing.ladder(for: .front).map(\.longEdge), [720, 720, 720, 720, 540, 405])
        XCTAssertEqual(Sizing.ladder(for: .front).map(\.quality), [0.8, 0.7, 0.6, 0.5, 0.5, 0.5])
    }

    func testEveryStepDownTheLadderAsksForASmallerFile() {
        for camera in [Sizing.Camera.back, .front] {
            let ladder = Sizing.ladder(for: camera)
            XCTAssertEqual(ladder.map(\.step), Array(ladder.indices))
            XCTAssertTrue(ladder.allSatisfy { $0.camera == camera })
            // Pixels times quality is a rough stand-in for the size of a JPEG.
            let weights = ladder.map { Double($0.longEdge * $0.longEdge) * $0.quality }
            XCTAssertEqual(weights, weights.sorted(by: >))
            XCTAssertEqual(Set(weights).count, weights.count)
            XCTAssertTrue(ladder.allSatisfy { (0.1...1.0).contains($0.quality) && $0.longEdge >= 400 })
        }
    }

    func testAResultWithinTheLimitIsDone() {
        let first = Sizing.firstAttempt(for: .back)
        XCTAssertEqual(Sizing.next(after: first, bytes: 1), .done)
        XCTAssertEqual(Sizing.next(after: first, bytes: 170_000), .done)
        XCTAssertEqual(Sizing.next(after: first, bytes: 240_000), .done, "exactly the limit is accepted")
        XCTAssertEqual(Sizing.next(after: Sizing.firstAttempt(for: .front), bytes: 120_000), .done)
        XCTAssertEqual(Sizing.next(after: Sizing.firstAttempt(for: .front), bytes: 120_001), .retry(Sizing.ladder(for: .front)[1]), "the front photo has its own, smaller limit")
    }

    func testAResultOverTheLimitMovesOneStepDownTheLadder() {
        let ladder = Sizing.ladder(for: .back)
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: 240_001), .retry(ladder[1]))
        XCTAssertEqual(Sizing.next(after: ladder[1], bytes: 900_000), .retry(ladder[2]))
        XCTAssertEqual(Sizing.next(after: ladder[3], bytes: 700_000), .retry(ladder[4]), "quality is at its floor, so the size shrinks")
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: .max), .retry(ladder[1]))
    }

    func testAPhotoThatNeverFitsWalksTheWholeLadderOnceAndThenGivesUp() {
        for camera in [Sizing.Camera.back, .front] {
            var attempt = Sizing.firstAttempt(for: camera)
            var tried = [attempt]
            while case let .retry(next) = Sizing.next(after: attempt, bytes: 5_000_000) {
                attempt = next
                tried.append(next)
                XCTAssertLessThan(tried.count, 100, "the ladder must end")
            }
            XCTAssertEqual(tried, Sizing.ladder(for: camera))
            XCTAssertEqual(Sizing.next(after: attempt, bytes: 5_000_000), .giveUp)
            XCTAssertEqual(Sizing.next(after: attempt, bytes: 100_000), .done, "the last attempt can still succeed")
        }
    }

    func testAnEncoderThatProducedNothingIsNotRetried() {
        let first = Sizing.firstAttempt(for: .front)
        XCTAssertEqual(Sizing.next(after: first, bytes: 0), .giveUp)
        XCTAssertEqual(Sizing.next(after: first, bytes: -1), .giveUp)
        XCTAssertEqual(Sizing.next(after: first, bytes: .min), .giveUp)
    }

    func testACallerCanAimLowerButNeverAboveWhatTheServerAccepts() {
        let ladder = Sizing.ladder(for: .back)
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: 200_000, limit: 150_000), .retry(ladder[1]))
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: 150_000, limit: 150_000), .done)
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: 300_000, limit: 5_000_000), .retry(ladder[1]))
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: 300_000, limit: .max), .retry(ladder[1]))
        XCTAssertEqual(Sizing.next(after: ladder[0], bytes: 10, limit: 0), .retry(ladder[1]), "a limit nothing can meet walks the ladder")
        XCTAssertEqual(Sizing.next(after: ladder[5], bytes: 10, limit: -5), .giveUp)
    }

    func testAPhotoIsScaledSoItsLongerSideIsTheTargetAndItsShapeIsKept() {
        XCTAssertEqual(Sizing.pixelSize(width: 3024, height: 4032, longEdge: 1440), .init(width: 1080, height: 1440))
        XCTAssertEqual(Sizing.pixelSize(width: 4032, height: 3024, longEdge: 1440), .init(width: 1440, height: 1080))
        XCTAssertEqual(Sizing.pixelSize(width: 2316, height: 3088, longEdge: 960), .init(width: 720, height: 960))
        XCTAssertEqual(Sizing.pixelSize(width: 3000, height: 3000, longEdge: 810), .init(width: 810, height: 810))
        XCTAssertEqual(Sizing.pixelSize(width: 1441, height: 1000, longEdge: 1440), .init(width: 1440, height: 999))
    }

    func testAPhotoAlreadySmallEnoughIsNotScaledUp() {
        XCTAssertEqual(Sizing.pixelSize(width: 800, height: 600, longEdge: 1440), .init(width: 800, height: 600))
        XCTAssertEqual(Sizing.pixelSize(width: 1440, height: 1080, longEdge: 1440), .init(width: 1440, height: 1080))
        XCTAssertEqual(Sizing.pixelSize(width: 1, height: 1, longEdge: 960), .init(width: 1, height: 1))
    }

    func testAnExtremeShapeKeepsAtLeastOnePixelAndNeverExceedsTheTarget() {
        XCTAssertEqual(Sizing.pixelSize(width: 100_000, height: 1, longEdge: 1440), .init(width: 1440, height: 1))
        XCTAssertEqual(Sizing.pixelSize(width: .max, height: .max, longEdge: 1440), .init(width: 1440, height: 1440))
        XCTAssertEqual(Sizing.pixelSize(width: .max, height: 1, longEdge: .max - 1)?.height, 1)
        XCTAssertLessThanOrEqual(Sizing.pixelSize(width: .max, height: 1, longEdge: .max - 1)?.width ?? .max, .max - 1)
    }

    func testASizeThatIsNotPositiveHasNoAnswer() {
        XCTAssertNil(Sizing.pixelSize(width: 0, height: 100, longEdge: 1440))
        XCTAssertNil(Sizing.pixelSize(width: 100, height: 0, longEdge: 1440))
        XCTAssertNil(Sizing.pixelSize(width: -4, height: 100, longEdge: 1440))
        XCTAssertNil(Sizing.pixelSize(width: 100, height: 100, longEdge: 0))
        XCTAssertNil(Sizing.pixelSize(width: .min, height: .min, longEdge: .min))
    }
}
