import Foundation
import XCTest
@testable import LiftCore

/// The files under Fixtures, and the bundled programs.
enum Fixtures {
    static func data(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"), "no fixture \(name)")
        return try Data(contentsOf: url)
    }

    static func json(_ name: String) throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: data(name))
    }

    /// The settings block and the counts of docs/design/workout/program.json, written by tools/lift/export-program.mjs.
    static let rules = Result { try json("rules.json") }

    private static let programs = Result { try Dictionary(uniqueKeysWithValues: Variant.allCases.map { ($0, try Program.bundled($0)) }) }

    static func program(_ variant: Variant) throws -> Program {
        try XCTUnwrap(try programs.get()[variant])
    }
}
