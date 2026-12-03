@testable import DailyHangul
import XCTest

final class StreakTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // Montag
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private let maxJokers = StreakStore.maxJokers // 3

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 10))!
    }

    private func cday(_ y: Int, _ m: Int, _ d: Int) -> CalendarDay {
        CalendarDay(year: y, month: m, day: d)
    }

    /// Wochenbeginn (als Kalendertag) der Woche, die `date` enthält.
    private func week(of date: Date) -> CalendarDay {
        CalendarDay(cal.startOfWeek(for: date), calendar: cal)
    }

    /// Frischer Zustand mit gesetztem Wochen-Anker (keine Erst-Vergabe), damit
    /// Grant-Effekte in Streak-Tests nicht stören. Optional Startjoker.
    private func state(current: Int = 0, last: Date?, jokers: Int = 0, anchorWeekOf date: Date) -> StreakState {
        StreakState(current: current, longest: current, lastActiveDay: last.map { CalendarDay($0, calendar: cal) },
                    jokers: jokers, weekAnchor: week(of: date), jokerUses: [])
    }

    private func register(_ s: StreakState, on date: Date) -> StreakState {
        s.registeringActivity(on: date, calendar: cal, maxJokers: maxJokers)
    }

    // MARK: - Streak-Grundverhalten

    func testFirstActivityStartsAtOneAndGrantsStartJoker() {
        let s = register(StreakState(), on: day(2026, 7, 16))
        XCTAssertEqual(s.current, 1)
        XCTAssertEqual(s.jokers, 1, "Beim ersten Mal gibt es sofort einen Startjoker")
    }

    func testSameDayIsIdempotent() {
        let start = state(current: 5, last: day(2026, 7, 16), anchorWeekOf: day(2026, 7, 16))
        let s = register(start, on: day(2026, 7, 16))
        XCTAssertEqual(s.current, 5)
    }

    func testConsecutiveDayIncrements() {
        let start = state(current: 5, last: day(2026, 7, 15), anchorWeekOf: day(2026, 7, 15))
        let s = register(start, on: day(2026, 7, 16))
        XCTAssertEqual(s.current, 6)
    }

    // MARK: - Joker rettet die Streak

    func testGapWithoutJokerResetsToOne() {
        let start = state(current: 5, last: day(2026, 7, 13), jokers: 0, anchorWeekOf: day(2026, 7, 13))
        let s = register(start, on: day(2026, 7, 16)) // 14. + 15. verpasst → 2 Joker nötig
        XCTAssertEqual(s.current, 1)
        XCTAssertEqual(s.jokers, 0)
    }

    func testOneMissedDayIsBridgedByJoker() {
        let start = state(current: 5, last: day(2026, 7, 15), jokers: 2, anchorWeekOf: day(2026, 7, 15))
        let s = register(start, on: day(2026, 7, 17)) // 16. verpasst → 1 Joker
        XCTAssertEqual(s.current, 6, "Streak läuft weiter")
        XCTAssertEqual(s.jokers, 1, "Ein Joker verbraucht")
        XCTAssertEqual(s.jokerUses, [cday(2026, 7, 16)])
    }

    func testTwoMissedDaysConsumeTwoJokers() {
        let start = state(current: 4, last: day(2026, 7, 13), jokers: 2, anchorWeekOf: day(2026, 7, 13))
        let s = register(start, on: day(2026, 7, 16)) // 14. + 15. verpasst
        XCTAssertEqual(s.current, 5)
        XCTAssertEqual(s.jokers, 0)
        XCTAssertEqual(s.jokerUses.count, 2)
    }

    func testGapLargerThanJokersResetsAndKeepsJokers() {
        let start = state(current: 9, last: day(2026, 7, 12), jokers: 1, anchorWeekOf: day(2026, 7, 16))
        let s = register(start, on: day(2026, 7, 16)) // 3 Tage verpasst, nur 1 Joker
        XCTAssertEqual(s.current, 1, "Nicht genug Joker → Reset")
        XCTAssertEqual(s.jokers, 1, "Joker bleiben erhalten, wenn sie nicht reichen")
        XCTAssertTrue(s.jokerUses.isEmpty)
    }

    // MARK: - Wöchentliche Joker-Vergabe

    func testWeeklyJokerGrantedEachWeek() {
        var s = StreakState(jokers: 0, weekAnchor: week(of: day(2026, 7, 6))) // Mo 6.7.
        s = s.grantingJokers(asOf: day(2026, 7, 13), calendar: cal, max: maxJokers) // +1 Woche
        XCTAssertEqual(s.jokers, 1)
        s = s.grantingJokers(asOf: day(2026, 7, 20), calendar: cal, max: maxJokers) // +1 Woche
        XCTAssertEqual(s.jokers, 2)
    }

    func testGrantIsIdempotentWithinSameWeek() {
        var s = StreakState(jokers: 1, weekAnchor: week(of: day(2026, 7, 6)))
        s = s.grantingJokers(asOf: day(2026, 7, 7), calendar: cal, max: maxJokers)
        s = s.grantingJokers(asOf: day(2026, 7, 9), calendar: cal, max: maxJokers)
        XCTAssertEqual(s.jokers, 1, "Innerhalb derselben Woche keine weitere Vergabe")
    }

    func testJokersAreCappedAtMaximum() {
        var s = StreakState(jokers: 2, weekAnchor: week(of: day(2026, 7, 6)))
        // 5 Wochen später → +5, aber Deckel bei maxJokers
        s = s.grantingJokers(asOf: day(2026, 8, 10), calendar: cal, max: maxJokers)
        XCTAssertEqual(s.jokers, maxJokers)
    }

    func testMultipleElapsedWeeksGrantMultipleJokers() {
        var s = StreakState(jokers: 0, weekAnchor: week(of: day(2026, 7, 6)))
        s = s.grantingJokers(asOf: day(2026, 7, 20), calendar: cal, max: maxJokers) // 2 Wochen → +2
        XCTAssertEqual(s.jokers, 2)
    }

    // MARK: - Sichtbarer Streak (mit Joker-Rettung)

    func testDisplayStreakAliveTodayOrYesterday() {
        let s = state(current: 7, last: day(2026, 7, 15), jokers: 0, anchorWeekOf: day(2026, 7, 16))
        XCTAssertEqual(s.displayStreak(asOf: day(2026, 7, 16), calendar: cal, maxJokers: maxJokers), 7)
    }

    func testDisplayStreakZeroWhenExpiredAndNoJoker() {
        let s = state(current: 7, last: day(2026, 7, 13), jokers: 0, anchorWeekOf: day(2026, 7, 16))
        XCTAssertEqual(s.displayStreak(asOf: day(2026, 7, 16), calendar: cal, maxJokers: maxJokers), 0)
    }

    func testDisplayStreakStillAliveWhenJokerCanSaveIt() {
        // Gestern verpasst, aber ein Joker könnte den einen Tag noch retten.
        let s = state(current: 7, last: day(2026, 7, 14), jokers: 1, anchorWeekOf: day(2026, 7, 16))
        XCTAssertEqual(s.displayStreak(asOf: day(2026, 7, 16), calendar: cal, maxJokers: maxJokers), 7)
    }

    func testDisplayStreakZeroWhenGapExceedsJokers() {
        let s = state(current: 7, last: day(2026, 7, 12), jokers: 1, anchorWeekOf: day(2026, 7, 16))
        XCTAssertEqual(s.displayStreak(asOf: day(2026, 7, 16), calendar: cal, maxJokers: maxJokers), 0)
    }

    func testDisplayStreakZeroWhenNeverActive() {
        let s = StreakState()
        XCTAssertEqual(s.displayStreak(asOf: day(2026, 7, 16), calendar: cal, maxJokers: maxJokers), 0)
    }

    func testHistoryOlderThanRetentionIsPruned() {
        // Registrierdatum liegt `historyRetentionDays` nach `keep`; die Grenze fällt
        // damit genau auf `keep`, sodass `stale` (1 Tag davor) herausfällt.
        let keepDate = day(2026, 7, 16)
        let keep = cday(2026, 7, 16)
        let register = cal.date(byAdding: .day, value: StreakState.historyRetentionDays, to: keepDate)!
        let stale = keep.adding(days: -1)
        var s = StreakState(lastActiveDay: keep, weekAnchor: week(of: keepDate),
                            jokerUses: [stale], activeDays: [stale, keep])
        s = s.registeringActivity(on: register, calendar: cal, maxJokers: maxJokers)
        let active = Set(s.activeDays)
        XCTAssertFalse(active.contains(stale), "Zu alte aktive Tage werden entfernt")
        XCTAssertTrue(active.contains(keep), "Tage genau an der Grenze bleiben erhalten")
        XCTAssertTrue(s.jokerUses.isEmpty, "Zu alte Joker-Einsätze werden entfernt")
    }

    // MARK: - Aktive Tage (Kalender)

    func testActiveDaysAreRecorded() {
        var s = register(StreakState(), on: day(2026, 7, 15))
        s = register(s, on: day(2026, 7, 16))
        s = register(s, on: day(2026, 7, 16)) // selber Tag → kein Duplikat
        XCTAssertEqual(s.activeDays, [cday(2026, 7, 15), cday(2026, 7, 16)])
    }

    func testJokerBridgedDayIsNotAnActiveDay() {
        // 16. wird per Joker gerettet – zählt nicht als aktiver (gelernter) Tag.
        let start = state(current: 5, last: day(2026, 7, 15), jokers: 1, anchorWeekOf: day(2026, 7, 15))
        let s = register(start, on: day(2026, 7, 17))
        XCTAssertTrue(s.activeDays.contains(cday(2026, 7, 17)))
        XCTAssertFalse(s.activeDays.contains(cday(2026, 7, 16)))
    }

    // MARK: - Zusammenspiel: Wochenjoker deckt verpassten Tag beim nächsten Üben

    func testWeeklyJokerCoversMissedDayOnNextActivity() {
        // Aktiv So 12.7. (Streak 3), Mo 13.7. verpasst, wieder aktiv Di 14.7.
        // In der neuen Woche wird ein Joker vergeben, der den Montag rettet.
        var s = StreakState(current: 3, longest: 3, lastActiveDay: cday(2026, 7, 12),
                            jokers: 0, weekAnchor: week(of: day(2026, 7, 12)))
        s = register(s, on: day(2026, 7, 14))
        XCTAssertEqual(s.current, 4, "Streak läuft dank Wochenjoker weiter")
        XCTAssertEqual(s.jokers, 0, "Der neu vergebene Wochenjoker wurde direkt verbraucht")
        XCTAssertEqual(s.jokerUses.count, 1)
    }

    // MARK: - Zeitzonenwechsel (#190, #216)

    private func calendar(_ identifier: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = TimeZone(identifier: identifier)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int, in c: Calendar) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func testWestwardTimeZoneChangeKeepsStreakWithoutJoker() {
        // #190: Am 23.11. in Berlin geübt, am 24.11. in London → direkter Folgetag.
        let berlin = calendar("Europe/Berlin")
        let london = calendar("Europe/London")
        let anchor = CalendarDay(berlin.startOfWeek(for: date(2026, 11, 23, hour: 9, in: berlin)), calendar: berlin)
        var s = StreakState(current: 4, longest: 4, lastActiveDay: cday(2026, 11, 22), jokers: 2, weekAnchor: anchor)
        s = s.registeringActivity(on: date(2026, 11, 23, hour: 9, in: berlin), calendar: berlin, maxJokers: maxJokers)
        s = s.registeringActivity(on: date(2026, 11, 24, hour: 9, in: london), calendar: london, maxJokers: maxJokers)
        XCTAssertEqual(s.current, 6, "Folgetag zählt trotz Zeitzonenwechsel als lückenlos")
        XCTAssertEqual(s.jokers, 2, "Kein Joker verbraucht")
        XCTAssertTrue(s.jokerUses.isEmpty)
        XCTAssertEqual(s.activeDays, [cday(2026, 11, 23), cday(2026, 11, 24)])
    }

    func testDisplayStreakSurvivesWestwardTimeZoneChange() {
        let berlin = calendar("Europe/Berlin")
        let la = calendar("America/Los_Angeles")
        let s = StreakState().registeringActivity(on: date(2026, 11, 23, hour: 1, in: berlin),
                                                  calendar: berlin, maxJokers: maxJokers)
        // Am 24.11. (Ortszeit LA) ist der 23.11. „gestern" → Streak lebt ohne Joker.
        var noJoker = s
        noJoker.jokers = 0
        XCTAssertEqual(noJoker.displayStreak(asOf: date(2026, 11, 24, hour: 20, in: la), calendar: la, maxJokers: maxJokers), 1)
    }

    func testEastwardTimeZoneChangeStillGrantsWeeklyJoker() {
        // #216: Anker = Wochenbeginn in Berlin, Folgewoche in Tokyo → 1 Joker.
        let berlin = calendar("Europe/Berlin")
        let tokyo = calendar("Asia/Tokyo")
        let anchor = CalendarDay(berlin.startOfWeek(for: date(2026, 11, 18, hour: 12, in: berlin)), calendar: berlin)
        let s = StreakState(jokers: 0, weekAnchor: anchor)
            .grantingJokers(asOf: date(2026, 11, 23, hour: 12, in: tokyo), calendar: tokyo, max: maxJokers)
        XCTAssertEqual(s.jokers, 1)
        XCTAssertEqual(s.weekAnchor, cday(2026, 11, 23))
    }
}
