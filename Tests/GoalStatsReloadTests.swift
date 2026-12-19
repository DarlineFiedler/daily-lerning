@testable import DailyHangul
import XCTest

/// Regressionstest für #206: Ändert man das Ziel über das Zahnrad der Ziel-Statistik,
/// lädt `GoalStatsView` beim Schließen des Sheets `GoalStats.current()` neu. Das hilft
/// nur, wenn die Store-Kette (Einstellungen → `snapshotToday` → `current`) den neuen Wert
/// sofort liefert. Schreibt in `AppGroup.defaults`; die Keys werden je Test gesichert und
/// wiederhergestellt.
final class GoalStatsReloadTests: XCTestCase {
    private static let keys = [GoalKeys.daily, GoalKeys.weekly, GoalKeys.metric, GoalHistoryKeys.log]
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
        AppGroup.defaults.set(7, forKey: GoalKeys.daily)
        XCTAssertEqual(GoalStats.current().dailyTarget(on: .now), 0)
        XCTAssertNil(AppGroup.defaults.object(forKey: GoalHistoryKeys.log))
        GoalHistoryStore.snapshotToday()
        XCTAssertEqual(GoalStats.current().dailyTarget(on: .now), 7)
    }
}
