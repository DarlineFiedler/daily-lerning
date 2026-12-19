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

    func testSnapshotRecordsGoalSwitchedOffOnLaterDay() {
        // Ziel am 20. aktiv, am 23. abgeschaltet → 0/0-Eintrag am 23., damit das alte
        // Ziel nicht über die Pause weiterläuft (#198).
        var h = snapshot(GoalHistory(), daily: 5, weekly: 30, on: day(2026, 7, 20))
        h = snapshot(h, daily: 0, weekly: 0, on: day(2026, 7, 23))
        XCTAssertEqual(h.days.count, 2)
        XCTAssertEqual(h.entry(on: day(2026, 7, 23), calendar: cal)?.dailyTarget, 0)
    }

    func testSnapshotSkipsZeroGoalWhenAlreadySwitchedOff() {
        // Nach dem Abschalten erzeugen weitere ziellose Tage keine neuen Null-Einträge.
        var h = snapshot(GoalHistory(), daily: 5, weekly: 0, on: day(2026, 7, 20))
        h = snapshot(h, daily: 0, weekly: 0, on: day(2026, 7, 21))
        h = snapshot(h, daily: 0, weekly: 0, on: day(2026, 7, 22))
        XCTAssertEqual(h.days.count, 2)
        XCTAssertNil(h.entry(on: day(2026, 7, 22), calendar: cal))
    }

    func testSnapshotMatchesSameDayAcrossTimeZones() {
        // Eintrag desselben Kalendertags mit anderem Zeitstempel (z.B. vor einem
        // Zeitzonenwechsel gespeichert) wird aktualisiert statt verdoppelt.
        var h = GoalHistory()
        let shifted = cal.startOfDay(for: day(2026, 7, 23)).addingTimeInterval(6 * 3600)
        h.days = [GoalHistory.Entry(day: shifted, dailyTarget: 5, weeklyTarget: 0,
                                    metricRaw: GoalMetric.practiced.rawValue)]
        h = snapshot(h, daily: 3, weekly: 0, on: day(2026, 7, 23))
        XCTAssertEqual(h.days.count, 1)
        XCTAssertEqual(h.days.first?.dailyTarget, 3)
    }

    // MARK: - Altdaten-Bereinigung

    private func legacy(_ entries: [(Int, Int)]) -> GoalHistory {
        var h = GoalHistory()
        h.days = entries.map { d, t in
            GoalHistory.Entry(day: cal.startOfDay(for: day(2026, 7, d)), dailyTarget: t,
                              weeklyTarget: 0, metricRaw: GoalMetric.practiced.rawValue)
        }
        return h
    }

    func testLegacyGapsBecomePausesAtFirstDayWithoutActivity() {
        // Altdaten: aktiv am 1. und 2., Ziel 2 am 10., heute = 23. Keine Aktivität danach.
        let h = legacy([(1, 3), (2, 3), (10, 2)])
        let migrated = h.closingLegacyGaps(activeDays: [], on: day(2026, 7, 23), calendar: cal)
        // Pause nach dem 2. (der 1. hat am 2. einen Folgeeintrag) und nach dem 10.
        XCTAssertEqual(migrated.days.count, 5)
        XCTAssertEqual(migrated.entry(on: day(2026, 7, 3), calendar: cal)?.dailyTarget, 0)
        XCTAssertEqual(migrated.entry(on: day(2026, 7, 11), calendar: cal)?.dailyTarget, 0)
        XCTAssertEqual(migrated.entry(on: day(2026, 7, 2), calendar: cal)?.dailyTarget, 3) // unverändert
    }

    func testLegacyGapsKeepGoalOnDaysWithActivity() {
        // Am 2. und 3. geübt (ohne Home-Snapshot) → Ziel läuft weiter, Pause erst am 4.
        let h = legacy([(1, 3), (10, 3)])
        let practiced: Set<Date> = [day(2026, 7, 2), day(2026, 7, 3)]
        let migrated = h.closingLegacyGaps(activeDays: practiced, on: day(2026, 7, 23), calendar: cal)
        XCTAssertNil(migrated.entry(on: day(2026, 7, 2), calendar: cal))
        XCTAssertNil(migrated.entry(on: day(2026, 7, 3), calendar: cal))
        XCTAssertEqual(migrated.entry(on: day(2026, 7, 4), calendar: cal)?.dailyTarget, 0)
        // Lückenlos geübt bis zum nächsten Eintrag → keine Pause.
        let allDays = Set((2 ... 9).map { day(2026, 7, $0) })
        let full = h.closingLegacyGaps(activeDays: allDays, on: day(2026, 7, 23), calendar: cal)
        XCTAssertEqual(full.days.filter { $0.day < cal.startOfDay(for: day(2026, 7, 10)) }.count, 1)
    }

    func testLegacyGapsIgnoresFutureAndInactiveEntries() {
        // Eintrag heute → Folgetag läge in der Zukunft; 0/0-Einträge erzeugen keine Pause.
        let today = snapshot(GoalHistory(), daily: 5, weekly: 0, on: day(2026, 7, 23))
        XCTAssertEqual(today.closingLegacyGaps(activeDays: [], on: day(2026, 7, 23), calendar: cal), today)
        let off = legacy([(5, 0)])
        XCTAssertEqual(off.closingLegacyGaps(activeDays: [], on: day(2026, 7, 23), calendar: cal), off)
    }

    func testSnapshotDropsEntriesAfterRecordedDay() {
        // Uhr zurückgestellt: Abschalten am 9. verwirft den späteren aktiven Eintrag vom 10.
        var h = snapshot(GoalHistory(), daily: 5, weekly: 0, on: day(2026, 7, 8))
        h = snapshot(h, daily: 5, weekly: 0, on: day(2026, 7, 10))
        h = snapshot(h, daily: 0, weekly: 0, on: day(2026, 7, 9))
        XCTAssertNil(h.entry(on: day(2026, 7, 10), calendar: cal))
        XCTAssertEqual(h.entry(on: day(2026, 7, 9), calendar: cal)?.dailyTarget, 0)
    }

    func testEntryMatchesCalendarDayAndPrefersNewestDuplicate() {
        var h = GoalHistory()
        let start = cal.startOfDay(for: day(2026, 7, 23))
        h.days = [GoalHistory.Entry(day: start, dailyTarget: 3, weeklyTarget: 0,
                                    metricRaw: GoalMetric.practiced.rawValue),
                  GoalHistory.Entry(day: start.addingTimeInterval(7200), dailyTarget: 6, weeklyTarget: 0,
                                    metricRaw: GoalMetric.practiced.rawValue)]
        XCTAssertEqual(h.entry(on: day(2026, 7, 23), calendar: cal)?.dailyTarget, 6)
    }

    func testSnapshotReplacesAllSameDayDuplicates() {
        var h = GoalHistory()
        let start = cal.startOfDay(for: day(2026, 7, 23))
        h.days = [3, 4].enumerated().map { i, t in
            GoalHistory.Entry(day: start.addingTimeInterval(Double(i) * 3600), dailyTarget: t,
                              weeklyTarget: 0, metricRaw: GoalMetric.practiced.rawValue)
        }
        h = snapshot(h, daily: 5, weekly: 0, on: day(2026, 7, 23))
        XCTAssertEqual(h.days.map(\.dailyTarget), [5])
    }

    // MARK: - Aufbewahrung

    func testOldEntriesArePrunedOnSnapshot() {
        let old = day(2026, 4, 1)
        var h = snapshot(GoalHistory(), daily: 1, weekly: 5, on: old)
        let recent = cal.date(byAdding: .day, value: GoalHistory.retentionDays + 1, to: old)!
        h = snapshot(h, daily: 1, weekly: 5, on: recent)
        XCTAssertFalse(h.days.contains { cal.isDate($0.day, inSameDayAs: old) })
    }

    func testPruningKeepsLatestOldEntryAsAnchorAtCutoff() {
        // Ein seit über `retentionDays` unverändertes Ziel darf nicht verloren gehen:
        // Der jüngste alte Eintrag wird auf den Stichtag umdatiert.
        let old = day(2026, 4, 1)
        var h = snapshot(GoalHistory(), daily: 4, weekly: 0, on: old)
        let recent = cal.date(byAdding: .day, value: GoalHistory.retentionDays + 10, to: old)!
        h = snapshot(h, daily: 4, weekly: 0, on: recent)
        let cutoff = cal.date(byAdding: .day, value: -GoalHistory.retentionDays,
                              to: cal.startOfDay(for: recent))!
        XCTAssertEqual(h.days.count, 2)
        XCTAssertEqual(h.days.map(\.day).min(), cutoff)
        XCTAssertEqual(h.entry(on: cutoff, calendar: cal)?.dailyTarget, 4)
    }

    func testPruningDropsSwitchedOffAnchor() {
        // Ein abgeschaltetes Ziel als Anker brächte nichts – es wird normal verworfen.
        let old = day(2026, 4, 1)
        var h = snapshot(GoalHistory(), daily: 4, weekly: 0, on: old)
        h = snapshot(h, daily: 0, weekly: 0, on: cal.date(byAdding: .day, value: 1, to: old)!)
        let recent = cal.date(byAdding: .day, value: GoalHistory.retentionDays + 10, to: old)!
        h = snapshot(h, daily: 3, weekly: 0, on: recent)
        XCTAssertEqual(h.days.count, 1)
        XCTAssertEqual(h.days.first?.dailyTarget, 3)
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
}
