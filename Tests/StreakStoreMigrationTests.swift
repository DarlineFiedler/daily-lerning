@testable import DailyHangul
import XCTest

/// `StreakStore` liest Tage im alten `Double`-Format (bis Build 79) und schreibt sie
/// beim nächsten Speichern als zeitzonenneutrale `yyyy-MM-dd`-Strings (#190).
final class StreakStoreMigrationTests: XCTestCase {
    private let keys = [StreakKeys.current, StreakKeys.longest, StreakKeys.lastActiveDay,
                        StreakKeys.jokers, StreakKeys.weekAnchor, StreakKeys.jokerUses,
                        StreakKeys.activeDays]
    private let cal = Calendar.current
    /// Fester Bezugszeitpunkt (heute 12:00), damit der Test nicht über Mitternacht flackert.
    private lazy var ref: Date = cal.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!

    override func setUp() {
        super.setUp()
        keys.forEach { AppGroup.defaults.removeObject(forKey: $0) }
    }

    override func tearDown() {
        keys.forEach { AppGroup.defaults.removeObject(forKey: $0) }
        super.tearDown()
    }

    private func start(daysAgo: Int) -> Date {
        cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: ref))!
    }

    func testLegacyDoubleValuesAreReadAndRewrittenAsKeys() {
        let d = AppGroup.defaults
        let yesterday = start(daysAgo: 1)
        let joker = start(daysAgo: 2)
        let earlier = start(daysAgo: 3)
        d.set(5, forKey: StreakKeys.current)
        d.set(5, forKey: StreakKeys.longest)
        d.set(1, forKey: StreakKeys.jokers)
        d.set(yesterday.timeIntervalSince1970, forKey: StreakKeys.lastActiveDay)
        d.set(cal.startOfWeek(for: ref).timeIntervalSince1970, forKey: StreakKeys.weekAnchor)
        d.set([joker.timeIntervalSince1970], forKey: StreakKeys.jokerUses)
        d.set([earlier, yesterday].map(\.timeIntervalSince1970), forKey: StreakKeys.activeDays)

        // Lesen im alten Format
        XCTAssertEqual(StreakStore.lastActiveDay, yesterday)
        XCTAssertEqual(StreakStore.activeDays, [earlier, yesterday])
        XCTAssertEqual(StreakStore.jokerUses, [joker])
        XCTAssertEqual(StreakStore.displayStreak(asOf: ref, calendar: cal), 5)

        // Nach dem Verbuchen: Folgetag zählt, alles als Strings gespeichert
        XCTAssertEqual(StreakStore.registerActivity(on: ref, calendar: cal), 6)
        let todayKey = CalendarDay(ref, calendar: cal).key
        XCTAssertEqual(d.string(forKey: StreakKeys.lastActiveDay), todayKey)
        XCTAssertEqual(d.stringArray(forKey: StreakKeys.activeDays),
                       [earlier, yesterday, ref].map { CalendarDay($0, calendar: cal).key })
        XCTAssertEqual(d.stringArray(forKey: StreakKeys.jokerUses), [CalendarDay(joker, calendar: cal).key])
        XCTAssertEqual(d.string(forKey: StreakKeys.weekAnchor), CalendarDay(cal.startOfWeek(for: ref), calendar: cal).key)
        XCTAssertEqual(StreakStore.availableJokers(asOf: ref, calendar: cal), 1, "Kein Joker verbraucht, keine Doppelvergabe")
    }

    func testGarbageValuesAreIgnored() {
        AppGroup.defaults.set("kein-datum", forKey: StreakKeys.lastActiveDay)
        AppGroup.defaults.set(["2026-02-31", 42.5], forKey: StreakKeys.activeDays)
        XCTAssertNil(StreakStore.lastActiveDay)
        XCTAssertEqual(StreakStore.activeDays.count, 1, "Ungültiger Key verworfen, Double migriert")
        XCTAssertEqual(StreakStore.displayStreak(asOf: ref, calendar: cal), 0)
    }

    func testLegacyDuplicatesOfSameDayAreMerged() {
        // Alt: derselbe Tag nach Zonenwechsel am selben Tag als zwei verschiedene Zeitstempel.
        let day = start(daysAgo: 1)
        AppGroup.defaults.set([day.timeIntervalSince1970, day.timeIntervalSince1970 + 3600], forKey: StreakKeys.activeDays)
        XCTAssertEqual(StreakStore.activeDays, [day])
    }
}
