@testable import DailyHangul
import XCTest

/// Tests der reinen Ziel-Historie (`GoalHistory`) – Snapshot-Idempotenz, Wochen-Lookup,
/// Aufbewahrung und migrationssicheres Decoding.
final class GoalHistoryTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // Montag
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 10))!
    }

    private func snapshot(_ history: GoalHistory, daily: Int, weekly: Int,
                          metric: GoalMetric = .practiced, on date: Date) -> GoalHistory {
        history.recordingSnapshot(dailyTarget: daily, weeklyTarget: weekly,
                                  metric: metric, on: date, calendar: cal)
    }

    // MARK: - Snapshot

    func testSnapshotAddsEntryForDay() {
        let h = snapshot(GoalHistory(), daily: 5, weekly: 30, on: day(2026, 7, 23))
        let entry = h.entry(on: day(2026, 7, 23), calendar: cal)
        XCTAssertEqual(entry?.dailyTarget, 5)
        XCTAssertEqual(entry?.weeklyTarget, 30)
        XCTAssertEqual(entry?.metricRaw, GoalMetric.practiced.rawValue)
    }

    func testSnapshotIsIdempotentPerDayAndKeepsLatest() {
        var h = snapshot(GoalHistory(), daily: 5, weekly: 30, on: day(2026, 7, 23))
        // Zweiter Snapshot am selben Tag überschreibt den Eintrag (kein Duplikat).
        h = snapshot(h, daily: 8, weekly: 50, on: day(2026, 7, 23))
        XCTAssertEqual(h.days.count, 1)
        XCTAssertEqual(h.entry(on: day(2026, 7, 23), calendar: cal)?.dailyTarget, 8)
        XCTAssertEqual(h.entry(on: day(2026, 7, 23), calendar: cal)?.weeklyTarget, 50)
    }

    func testSnapshotSkipsZeroGoalDayWithoutExistingEntry() {
        // Kein aktives Ziel und noch kein Eintrag → kein reiner Null-Eintrag.
        let h = snapshot(GoalHistory(), daily: 0, weekly: 0, on: day(2026, 7, 23))
        XCTAssertTrue(h.days.isEmpty)
        XCTAssertNil(h.entry(on: day(2026, 7, 23), calendar: cal))
    }

    func testSnapshotClearsExistingEntryWhenGoalRemoved() {
        // Erst Ziel gesetzt, dann auf 0 zurück: der bestehende Eintrag wird auf 0
        // aktualisiert (Tag „ausgeschaltet"), nicht gelöscht.
        var h = snapshot(GoalHistory(), daily: 5, weekly: 30, on: day(2026, 7, 23))
        h = snapshot(h, daily: 0, weekly: 0, on: day(2026, 7, 23))
        XCTAssertEqual(h.days.count, 1)
        XCTAssertEqual(h.entry(on: day(2026, 7, 23), calendar: cal)?.dailyTarget, 0)
        XCTAssertEqual(h.entry(on: day(2026, 7, 23), calendar: cal)?.weeklyTarget, 0)
    }

    func testEntryIsNilForDayWithoutSnapshot() {
        let h = snapshot(GoalHistory(), daily: 5, weekly: 30, on: day(2026, 7, 23))
        XCTAssertNil(h.entry(on: day(2026, 7, 22), calendar: cal))
    }

    // MARK: - Wochen-Lookup

    func testLatestEntryInWeekPicksMostRecentDay() {
        var h = snapshot(GoalHistory(), daily: 3, weekly: 20, on: day(2026, 7, 20)) // Mo
        h = snapshot(h, daily: 6, weekly: 40, on: day(2026, 7, 22)) // Mi (jünger)
        let weekStart = cal.startOfWeek(for: day(2026, 7, 22))
        XCTAssertEqual(h.latestEntry(inWeekStarting: weekStart, calendar: cal)?.weeklyTarget, 40)
    }

    func testLatestEntryInWeekIsNilWhenNoEntry() {
        let h = snapshot(GoalHistory(), daily: 3, weekly: 20, on: day(2026, 7, 13)) // Vorwoche
        let weekStart = cal.startOfWeek(for: day(2026, 7, 22))
        XCTAssertNil(h.latestEntry(inWeekStarting: weekStart, calendar: cal))
    }

    // MARK: - Aufbewahrung

    func testOldEntriesArePrunedOnSnapshot() {
        let old = day(2026, 4, 1)
        var h = snapshot(GoalHistory(), daily: 1, weekly: 5, on: old)
        let recent = cal.date(byAdding: .day, value: GoalHistory.retentionDays + 1, to: old)!
        h = snapshot(h, daily: 1, weekly: 5, on: recent)
        XCTAssertFalse(h.days.contains { $0.day == CalendarDay(old, calendar: cal) })
    }

    // MARK: - Migration

    func testDecodingLegacyEntryDefaultsMissingFields() throws {
        // Alt-JSON mit nur `day` – fehlende Zielfelder fallen auf neutrale Werte zurück.
        let json = """
        {"days":[{"day":774316800}]}
        """
        let decoded = try JSONDecoder().decode(GoalHistory.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.days.count, 1)
        XCTAssertEqual(decoded.days[0].dailyTarget, 0)
        XCTAssertEqual(decoded.days[0].weeklyTarget, 0)
        XCTAssertEqual(decoded.days[0].metricRaw, GoalMetric.practiced.rawValue)
    }

    // MARK: - Zeitzonenwechsel (#199)

    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ c: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testSnapshotFromBerlinStaysOnItsDayInLondon() {
        let berlin = calendar("Europe/Berlin"), london = calendar("Europe/London")
        var h = GoalHistory().recordingSnapshot(dailyTarget: 10, weeklyTarget: 0, metric: .practiced,
                                                on: at(berlin, 2026, 7, 23, 9), calendar: berlin)
        XCTAssertEqual(h.entry(on: at(london, 2026, 7, 23, 15), calendar: london)?.dailyTarget, 10)
        XCTAssertNil(h.entry(on: at(london, 2026, 7, 22, 15), calendar: london))
        // Erneuter Snapshot in London am selben Tag überschreibt statt zu duplizieren.
        h = h.recordingSnapshot(dailyTarget: 12, weeklyTarget: 0, metric: .practiced,
                                on: at(london, 2026, 7, 23, 16), calendar: london)
        XCTAssertEqual(h.days.count, 1)
        XCTAssertEqual(h.entry(on: at(london, 2026, 7, 23, 17), calendar: london)?.dailyTarget, 12)
    }

    func testLatestEntryInWeekSurvivesTimezoneChange() {
        let berlin = calendar("Europe/Berlin"), london = calendar("Europe/London")
        // Mo 20.7. in Berlin gesetzt – in London liegt Berlin-Mitternacht noch am Sonntag.
        let h = GoalHistory().recordingSnapshot(dailyTarget: 0, weeklyTarget: 30, metric: .practiced,
                                                on: at(berlin, 2026, 7, 20, 9), calendar: berlin)
        let weekStart = london.startOfWeek(for: at(london, 2026, 7, 22, 12))
        XCTAssertEqual(h.latestEntry(inWeekStarting: weekStart, calendar: london)?.weeklyTarget, 30)
    }

    func testGoalStatsMatchesSnapshotAndActivityAfterTimezoneChange() {
        let berlin = calendar("Europe/Berlin"), london = calendar("Europe/London")
        let morning = at(berlin, 2026, 7, 23, 9)
        let h = GoalHistory().recordingSnapshot(dailyTarget: 10, weeklyTarget: 0, metric: .practiced,
                                                on: morning, calendar: berlin)
        var a = WeeklyActivity()
        for _ in 0 ..< 10 {
            a = a.recording(wordID: UUID(), becameLearned: false, correct: true, on: morning, calendar: berlin)
        }
        let stats = GoalStats(activity: a, history: h, currentDailyTarget: 3, currentWeeklyTarget: 0,
                              currentMetric: .practiced, calendar: london)
        let day23 = at(london, 2026, 7, 23, 15)
        XCTAssertEqual(stats.dailyTarget(on: day23), 10, "Snapshot des 23. bleibt am 23.")
        XCTAssertEqual(stats.value(on: day23), 10)
        XCTAssertEqual(stats.status(on: day23, asOf: day23), .reached)
        XCTAssertEqual(stats.dailyTarget(on: at(london, 2026, 7, 22, 15)), 3,
                       "Der Vortag übernimmt nicht das Ziel des 23.")
    }

    // MARK: - Migration & Duplikate (#199)

    private func legacyValue(_ zone: String, _ y: Int, _ m: Int, _ d: Int) -> Double {
        let c = calendar(zone)
        return c.startOfDay(for: at(c, y, m, d, 12)).timeIntervalSinceReferenceDate
    }

    private func decode(_ json: String, legacyZone: String) throws -> GoalHistory {
        let decoder = JSONDecoder()
        decoder.userInfo[DayLogCoding.legacyCalendarKey] = calendar(legacyZone)
        return try decoder.decode(GoalHistory.self, from: Data(json.utf8))
    }

    func testLegacyDuplicateSnapshotsKeepTheLatest() throws {
        // Vor #199: Ziel in Berlin auf 10, nach dem Flug in London auf 12 geändert.
        let json = """
        {"days":[
          {"day":\(legacyValue("Europe/Berlin", 2026, 7, 23)),"dailyTarget":10,"weeklyTarget":0},
          {"day":\(legacyValue("Europe/London", 2026, 7, 23)),"dailyTarget":12,"weeklyTarget":0}
        ]}
        """
        let h = try decode(json, legacyZone: "Europe/London")
        XCTAssertEqual(h.days.count, 1)
        XCTAssertEqual(h.days[0].day, CalendarDay(year: 2026, month: 7, day: 23))
        XCTAssertEqual(h.days[0].dailyTarget, 12, "der zuletzt geschriebene Snapshot gilt")
    }

    func testStoredDayKeyIgnoresLargeTimezoneJump() throws {
        // In Tokyo am 23. gesetzt, später in Honolulu (−19 h) gelesen: bleibt der 23.
        let tokyo = calendar("Asia/Tokyo")
        let h = GoalHistory().recordingSnapshot(dailyTarget: 5, weeklyTarget: 0, metric: .practiced,
                                                on: at(tokyo, 2026, 7, 23, 9), calendar: tokyo)
        let encoder = JSONEncoder()
        encoder.userInfo[DayLogCoding.legacyCalendarKey] = tokyo
        let json = try XCTUnwrap(String(bytes: encoder.encode(h), encoding: .utf8))
        let decoded = try decode(json, legacyZone: "Pacific/Honolulu")
        let honolulu = calendar("Pacific/Honolulu")
        XCTAssertEqual(decoded.entry(on: at(honolulu, 2026, 7, 23, 12), calendar: honolulu)?.dailyTarget, 5)
        XCTAssertNil(decoded.entry(on: at(honolulu, 2026, 7, 22, 12), calendar: honolulu))
    }

    func testInvalidSnapshotIsSkipped() throws {
        let json = """
        {"days":[{"dayKey":"kaputt","day":0,"dailyTarget":4},{"dayKey":"2026-07-23","day":0,"dailyTarget":6}]}
        """
        let h = try decode(json, legacyZone: "Europe/Berlin")
        XCTAssertEqual(h.days.map(\.dailyTarget), [6])
    }
}
