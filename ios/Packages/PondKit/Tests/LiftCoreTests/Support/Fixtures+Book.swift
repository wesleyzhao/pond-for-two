import Foundation
import XCTest
@testable import LiftCore

extension Fixtures {
    /// The moment the tests import at: 2026-12-20 12:00 UTC, two days after the sample log was last changed.
    static let importTime = Date(timeIntervalSince1970: 1_797_768_000)

    /// The program a person of the web app trains: "w" or "e".
    static func program(ofWebPerson person: String?) throws -> Program {
        try program(XCTUnwrap(LiftImport.variant(ofWebPerson: person ?? "")))
    }

    /// A book from a fixture case that holds `who`, `settings` and `sessions` as the web page stores them.
    static func book(_ fixture: JSON, who: String? = nil) throws -> LiftBook {
        let program = try program(ofWebPerson: who ?? fixture["who"].string ?? "w")
        var settings = try fixture["settings"].isNull ? LiftSettings() : fixture["settings"].decoded(as: WebSettings.self).settings
        settings.variant = program.variant
        return LiftBook(program: program, settings: settings, days: try days(fixture["sessions"]))
    }

    /// Days stored under their keys, as the web page stores them.
    ///
    /// A key that is not a day key is left out: the page passes over such a record, and a book
    /// has no place for one. (The importer refuses it; see LiftImportHostileTests.)
    static func days(_ sessions: JSON) throws -> [DayKey: LiftDay] {
        var days: [DayKey: LiftDay] = [:]
        for (key, day) in sessions.object {
            guard let dayKey = DayKey(key) else { continue }
            days[dayKey] = try day.decoded(as: LiftDay.self)
        }
        return days
    }
}
