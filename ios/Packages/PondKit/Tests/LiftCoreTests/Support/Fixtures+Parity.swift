@testable import LiftCore

extension Fixtures {
    /// What the web page answered, written by tools/lift/parity.mjs.
    static let parity = Result { try json("parity.json") }
}
