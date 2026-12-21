import XCTest
@testable import LiftCore

/// PLAN P1: the bundled program carries no numbers from the paper sheet and none of the web app's scaled
/// title and week-1 note, which name people. They are found by their wording, so no name is written here.
/// tools/lift/check-bundle.mjs makes the same check when the files are written. This is narrower than a check for
/// the names themselves: a name in some other wording would pass, so a new bundle is also read by eye.
final class BundlePrivacyTests: XCTestCase {
    private let forbidden = ["sheetlog", "your version of", "summer program"]

    func testNoStringOrKeyInTheBundledProgramsNamesAPersonOrTheSheetLog() throws {
        for variant in Variant.allCases {
            let json = try JSONDecoder().decode(JSON.self, from: Program.bundledJSON(variant))
            let texts = strings(in: json)
            XCTAssertGreaterThan(texts.count, 1000, "the scan saw too little of the \(variant) program to mean anything")
            for text in texts {
                let lowered = text.lowercased()
                for word in forbidden {
                    XCTAssertFalse(lowered.contains(word), "\(variant): \"\(text)\" contains \"\(word)\"")
                }
            }
        }
    }

    func testTheScanFindsAForbiddenWordWhereverItHides() throws {
        let planted = try JSONDecoder().decode(JSON.self, from: Data(#"{"a":[{"SheetLog":1},{"b":"Your Version Of Sam's plan"}],"c":"Sam · Summer Program"}"#.utf8))
        let found = strings(in: planted).map { $0.lowercased() }
        for word in forbidden {
            XCTAssertTrue(found.contains { $0.contains(word) }, word)
        }
    }

    /// Every string and every key, at any depth.
    private func strings(in json: JSON) -> [String] {
        switch json {
        case .string(let text): return [text]
        case .array(let items): return items.flatMap(strings)
        case .object(let fields): return fields.flatMap { [$0.key] + strings(in: $0.value) }
        case .null, .bool, .number: return []
        }
    }
}
