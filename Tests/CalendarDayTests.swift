@testable import DailyHangul
import XCTest

final class CalendarDayTests: XCTestCase {
    private func calendar(_ identifier: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: identifier)!
        return c
    }

    func testInitTakesDayFromCalendarTimeZone() {
        // 23:30 UTC am 22.11. ist in Berlin schon der 23.11.
        let instant = calendar("UTC").date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 23, minute: 30))!
        XCTAssertEqual(CalendarDay(instant, calendar: calendar("Europe/Berlin")), CalendarDay(year: 2026, month: 11, day: 23))
        XCTAssertEqual(CalendarDay(instant, calendar: calendar("UTC")), CalendarDay(year: 2026, month: 11, day: 22))
    }

    func testKeyRoundTrip() {
        let day = CalendarDay(year: 2026, month: 3, day: 7)
        XCTAssertEqual(day.key, "2026-03-07")
        XCTAssertEqual(CalendarDay(key: day.key), day)
    }

    func testInvalidKeysAreRejected() {
        for key in ["", "2026-13-01", "2026-02-31", "2026-1", "abcd-ef-gh", "2026-00-10",
                    "2026-3-7", "2026-03-07-", "-2026-03-07", "+026-03-07"] {
            XCTAssertNil(CalendarDay(key: key), key)
        }
    }

    func testDaysAcrossMonthYearAndDSTBoundaries() {
        XCTAssertEqual(CalendarDay(year: 2026, month: 12, day: 31).days(to: CalendarDay(year: 2027, month: 1, day: 1)), 1)
        XCTAssertEqual(CalendarDay(year: 2028, month: 2, day: 28).days(to: CalendarDay(year: 2028, month: 3, day: 1)), 2)
        // Sommerzeit-Umstellung Europa (29.3.2026) verschiebt nichts.
        XCTAssertEqual(CalendarDay(year: 2026, month: 3, day: 28).days(to: CalendarDay(year: 2026, month: 3, day: 30)), 2)
        XCTAssertEqual(CalendarDay(year: 2026, month: 7, day: 16).days(to: CalendarDay(year: 2026, month: 7, day: 10)), -6)
    }

    func testAddingDays() {
        let day = CalendarDay(year: 2026, month: 12, day: 30)
        XCTAssertEqual(day.adding(days: 3), CalendarDay(year: 2027, month: 1, day: 2))
        XCTAssertEqual(day.adding(days: -30), CalendarDay(year: 2026, month: 11, day: 30))
    }

    func testOrdering() {
        XCTAssertLessThan(CalendarDay(year: 2026, month: 1, day: 31), CalendarDay(year: 2026, month: 2, day: 1))
        XCTAssertLessThan(CalendarDay(year: 2025, month: 12, day: 31), CalendarDay(year: 2026, month: 1, day: 1))
    }

    func testStartInCalendarIsLocalMidnight() {
        let berlin = calendar("Europe/Berlin")
        let start = CalendarDay(year: 2026, month: 11, day: 23).start(in: berlin)
        XCTAssertEqual(start, berlin.date(from: DateComponents(year: 2026, month: 11, day: 23)))
    }

    func testLegacyTimestampMigratesToSameDayAcrossTimeZones() {
        // Alt gespeichert: 23.11. 00:00 Berlin (= 22.11. 23:00 London / 08:00 Tokyo).
        let legacy = calendar("Europe/Berlin").date(from: DateComponents(year: 2026, month: 11, day: 23))!
            .timeIntervalSince1970
        let expected = CalendarDay(year: 2026, month: 11, day: 23)
        for zone in ["Europe/Berlin", "Europe/London", "Asia/Tokyo", "America/New_York"] {
            XCTAssertEqual(CalendarDay(legacyTimestamp: legacy, calendar: calendar(zone)), expected, zone)
        }
    }

    func testNonGregorianDeviceCalendarStillUsesGregorianDays() {
        // Gerät mit buddhistischem/japanischem/islamischem Kalender: Key und Arithmetik bleiben gregorianisch.
        let instant = calendar("Asia/Bangkok").date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9))!
        for id: Calendar.Identifier in [.buddhist, .japanese, .islamicUmmAlQura, .hebrew] {
            var device = Calendar(identifier: id)
            device.timeZone = TimeZone(identifier: "Asia/Bangkok")!
            let day = CalendarDay(instant, calendar: device)
            XCTAssertEqual(day, CalendarDay(year: 2026, month: 11, day: 23), "\(id)")
            XCTAssertEqual(CalendarDay(key: day.key), day, "\(id)")
            XCTAssertEqual(day.start(in: device), device.startOfDay(for: instant), "\(id)")
            let nextDay = device.date(byAdding: .day, value: 1, to: instant)!
            XCTAssertEqual(day.days(to: CalendarDay(nextDay, calendar: device)), 1, "\(id)")
        }
    }
}
