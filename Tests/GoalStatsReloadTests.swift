@testable import DailyHangul
import XCTest

/// Regressionstest für #206: Ändert man das Ziel über das Zahnrad der Ziel-Statistik,
/// lädt `GoalStatsView` beim Schließen des Sheets `GoalStats.current()` neu. Das hilft
/// nur, wenn die Store-Kette (Einstellungen → `snapshotToday` → `current`) den neuen Wert
/// sofort liefert. Schreibt in `AppGroup.defaults`; die Keys werden je Test gesichert und
/// wiederhergestellt.
final class GoalStatsReloadTests: XCTestCase {
    private static let keys = [GoalKeys.daily, GoalKeys.weekly, GoalKeys.metric, GoalHistoryKeys.log,
                                GoalHistoryKeys.switchOffMigrated]
    private var saved: [String: Any?] = [:]

    override func setUp() {
        super.setUp()
        let d = AppGroup.defaults
        for key in Self.keys {
            saved[key] = d.object(forKey: key)
            d.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        let d = AppGroup.defaults
        for key in Self.keys {
            if let value = saved[key], let value { d.set(value, forKey: key) } else { d.removeObject(forKey: key) }
        }
        saved = [:]
        super.tearDown()
    }

    func testCurrentReflectsGoalChangedAfterOpening() {
        let d = AppGroup.defaults
        let today = Date.now
        d.set(10, forKey: GoalKeys.daily)
        GoalHistoryStore.snapshotToday(on: today)
        XCTAssertEqual(GoalStats.current().dailyTarget(on: today), 10)

        // Zahnrad → Tagesziel 10 → 3 (GoalSettingsView.goalDidChange).
        d.set(3, forKey: GoalKeys.daily)
        GoalHistoryStore.snapshotToday(on: today)

        XCTAssertEqual(GoalStats.current().dailyTarget(on: today), 3)
    }

    func testCurrentDoesNotWriteSnapshot() {
        // `current()` ist rein lesend (wird aus dem `@State`-Startwert aufgerufen); den
        // heutigen Snapshot schreibt `GoalStatsView.onAppear` über `snapshotToday`.
        let today = Date.now
        AppGroup.defaults.set(7, forKey: GoalKeys.daily)
        XCTAssertEqual(GoalStats.current().dailyTarget(on: today), 0)
        XCTAssertNil(AppGroup.defaults.object(forKey: GoalHistoryKeys.log))
        GoalHistoryStore.snapshotToday(on: today)
        XCTAssertEqual(GoalStats.current().dailyTarget(on: today), 7)
    }

    func testSnapshotTodayRunsLegacyMigrationOnce() {
        // Altdaten: letzter Eintrag aktiv (vor 10 Tagen), Ziel inzwischen aus, ohne dass das
        // Abschalten aufgezeichnet wurde → einmalig 0/0 am Folgetag nachtragen.
        let cal = Calendar.current
        let today = Date.now
        let tenDaysAgo = cal.date(byAdding: .day, value: -10, to: today)!
        var legacy = GoalHistory()
        legacy.days = [GoalHistory.Entry(day: cal.startOfDay(for: tenDaysAgo), dailyTarget: 5,
                                         weeklyTarget: 0, metricRaw: GoalMetric.practiced.rawValue)]
        AppGroup.defaults.saveJSON(legacy, forKey: GoalHistoryKeys.log)
        GoalHistoryStore.snapshotToday(on: today, calendar: cal)
        let stats = GoalStats.current(calendar: cal)
        XCTAssertEqual(stats.dailyTarget(on: cal.date(byAdding: .day, value: -5, to: today)!), 0)
        XCTAssertTrue(AppGroup.defaults.bool(forKey: GoalHistoryKeys.switchOffMigrated))
    }
}
