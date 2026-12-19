@testable import DailyHangul
import XCTest

/// Tests für `UserDefaults.loadDayLog` (#199): einmalige Migration mit sofortigem
/// Zurückschreiben und Sicherung des Rohwerts, wenn Einträge übersprungen wurden.
final class DayLogStoreTests: XCTestCase {
    private let suite = "DayLogStoreTests"
    private let key = "dayLog.test"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private func store(_ json: String) {
        defaults.set(Data(json.utf8), forKey: key)
    }

    private func storedEntries() throws -> [[String: Any]] {
        let data = try XCTUnwrap(defaults.data(forKey: key))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(object["days"] as? [[String: Any]])
    }

    func testLegacyLogIsMigratedAndWrittenBackOnce() throws {
        store(#"{"days":[{"day":0,"practicedIDs":[],"newlyLearned":1}]}"#)
        let log = try XCTUnwrap(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        XCTAssertEqual(log.days.count, 1)
        XCTAssertNotNil(try storedEntries().first?["dayKey"] as? String, "Migration wird sofort gespeichert")
        XCTAssertNil(defaults.object(forKey: key + ".corrupt"))
    }

    func testCurrentFormatIsNotRewritten() throws {
        let json = #"{"days":[{"dayKey":"2026-07-23","day":0,"practicedIDs":[],"newlyLearned":1}]}"#
        store(json)
        XCTAssertNotNil(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        XCTAssertEqual(defaults.data(forKey: key), Data(json.utf8))
    }

    func testSkippedEntryPreservesRawBlob() throws {
        let json = """
        {"days":[{"dayKey":"2026-02-31","day":0,"practicedIDs":[],"newlyLearned":0},\
        {"dayKey":"2026-07-23","day":0,"practicedIDs":[],"newlyLearned":2}]}
        """
        store(json)
        let log = try XCTUnwrap(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        XCTAssertEqual(log.days.map(\.newlyLearned), [2])
        XCTAssertEqual(defaults.data(forKey: key + ".corrupt"), Data(json.utf8), "Rohwert bleibt rekonstruierbar")
    }

    func testGoalHistoryUsesSameLoader() throws {
        store(#"{"days":[{"day":0,"dailyTarget":3}]}"#)
        let history = try XCTUnwrap(defaults.loadDayLog(GoalHistory.self, forKey: key))
        XCTAssertEqual(history.days.first?.dailyTarget, 3)
        XCTAssertNotNil(try storedEntries().first?["dayKey"] as? String)
    }
}
