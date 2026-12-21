import XCTest
import PondCore
import DailyCore

/// Values another module must be able to build for its own tests and previews. This file
/// imports DailyCore the way the app does, without `@testable`, so it fails to compile if an
/// initializer stops being public.
final class DailyPublicSurfaceTests: XCTestCase {
    private let sunday = DayStamp(year: 2026, month: 12, day: 20)

    func testTheShellCanBuildANotificationForItsOwnTests() {
        let fireAt = Date(timeIntervalSince1970: 1_797_800_000)
        let id = DailyNotificationPlan.id(.reminder, for: sunday)
        let notification = DailyNotification(id: id, fireAt: fireAt, day: sunday, kind: .reminder)
        XCTAssertEqual(notification.id, "daily.reminder.2026-12-20")
        XCTAssertEqual(notification.fireAt, fireAt)
        XCTAssertEqual(notification.day, sunday)
        XCTAssertEqual(notification.kind, .reminder)
    }

    func testAViewPreviewCanBuildACalendarCell() {
        let cell = DailyMonth.Cell(day: sunday, mark: .both)
        XCTAssertEqual(cell.id, sunday)
        XCTAssertEqual(cell.mark, .both)
    }
}
