import XCTest
@testable import PondCore

/// The list a couple picks their time zone from: what a row says, the order of the rows, and
/// what a search finds.
final class TimeZoneChoiceTests: XCTestCase {
    /// 2026-12-20 12:00 UTC: winter in the north.
    private let winter = Date(timeIntervalSince1970: 1_797_768_000)
    /// 2026-06-20 12:00 UTC.
    private let summer = Date(timeIntervalSince1970: 1_781_956_800)
    private let english = Locale(identifier: "en_US")

    func testTheCityIsTheLastPartOfTheZonesNameWithSpaces() {
        XCTAssertEqual(TimeZoneChoices.city(of: "America/Los_Angeles"), "Los Angeles")
        XCTAssertEqual(TimeZoneChoices.city(of: "America/Argentina/Buenos_Aires"), "Buenos Aires")
        XCTAssertEqual(TimeZoneChoices.city(of: "Europe/Lisbon"), "Lisbon")
        XCTAssertEqual(TimeZoneChoices.city(of: "GMT"), "GMT")
        XCTAssertEqual(TimeZoneChoices.city(of: ""), "")
    }

    func testTheOffsetIsWrittenFromGreenwichWithMinutesOnlyWhenThereAreSome() {
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: 0), "GMT")
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: -8 * 3600), "GMT-8")
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: 9 * 3600), "GMT+9")
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: 5 * 3600 + 30 * 60), "GMT+5:30")
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: -(3 * 3600 + 30 * 60)), "GMT-3:30")
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: 5 * 3600 + 45 * 60), "GMT+5:45")
        XCTAssertEqual(TimeZoneChoices.offsetLabel(seconds: 14 * 3600), "GMT+14")
    }

    func testARowNamesTheCityAndEndsWithTheOffsetInForceThatDay() throws {
        let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let inWinter = TimeZoneChoices.choice(for: losAngeles, at: winter, locale: english)
        XCTAssertEqual(inWinter.id, "America/Los_Angeles")
        XCTAssertEqual(inWinter.city, "Los Angeles")
        XCTAssertTrue(inWinter.detail.hasSuffix("GMT-8"), inWinter.detail)
        let inSummer = TimeZoneChoices.choice(for: losAngeles, at: summer, locale: english)
        XCTAssertTrue(inSummer.detail.hasSuffix("GMT-7"), inSummer.detail)

        // A zone that is only ever called by its offset does not say it twice.
        let greenwich = TimeZoneChoices.choice(for: try XCTUnwrap(TimeZone(secondsFromGMT: 0)), at: winter, locale: english)
        XCTAssertEqual(greenwich.detail.components(separatedBy: "GMT").count, 2, greenwich.detail)
    }

    func testTheListIsSortedByCityWhateverContinentTheZoneIsIn() {
        let list = TimeZoneChoices.all(
            identifiers: ["Europe/Zurich", "America/Los_Angeles", "Asia/Tokyo", "Africa/Abidjan", "America/Argentina/Buenos_Aires", "no/such_zone_at_all"],
            at: winter, locale: english
        )
        XCTAssertEqual(list.map(\.city), ["Abidjan", "Buenos Aires", "Los Angeles", "Tokyo", "Zurich"])
        XCTAssertEqual(list.map(\.id).first, "Africa/Abidjan")
    }

    func testTheSystemsOwnListHasEveryZoneOnceAndTheCouplesOwnZoneIsInIt() {
        let list = TimeZoneChoices.all(at: winter, locale: english)
        XCTAssertGreaterThan(list.count, 300)
        XCTAssertEqual(Set(list.map(\.id)).count, list.count)
        XCTAssertTrue(list.contains { $0.id == "America/Los_Angeles" })
        XCTAssertEqual(list.map(\.city), list.map(\.city).sorted { first, second in
            first.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: english)
                < second.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: english)
        }, "sorted by city")
    }

    func testASearchMatchesTheCityTheZonesNameOrItsOffsetWhateverTheCase() {
        let list = [
            TimeZoneChoice(id: "America/Los_Angeles", city: "Los Angeles", detail: "Pacific Time · GMT-8"),
            TimeZoneChoice(id: "America/Sao_Paulo", city: "Sao Paulo", detail: "Brasilia Time · GMT-3"),
            TimeZoneChoice(id: "Europe/Zurich", city: "Zürich", detail: "Central European Time · GMT+1"),
            TimeZoneChoice(id: "Asia/Tokyo", city: "Tokyo", detail: "Japan Time · GMT+9"),
        ]
        func found(_ query: String) -> [String] { TimeZoneChoices.matching(query, in: list).map(\.city) }
        XCTAssertEqual(found(""), list.map(\.city), "nothing typed finds everything")
        XCTAssertEqual(found("   "), list.map(\.city))
        XCTAssertEqual(found("los"), ["Los Angeles"])
        XCTAssertEqual(found("LOS ANG"), ["Los Angeles"])
        XCTAssertEqual(found("angeles los"), ["Los Angeles"], "the words in any order")
        XCTAssertEqual(found("pacific"), ["Los Angeles"], "the zone's name")
        XCTAssertEqual(found("zurich"), ["Zürich"], "without the accent")
        XCTAssertEqual(found("america"), ["Los Angeles", "Sao Paulo"], "the continent, from the zone's own name")
        XCTAssertEqual(found("Sao_Paulo"), ["Sao Paulo"], "typed as the zone is written")
        XCTAssertEqual(found("gmt+9"), ["Tokyo"])
        XCTAssertEqual(found("time"), list.map(\.city))
        XCTAssertEqual(found("atlantis"), [])
    }
}
