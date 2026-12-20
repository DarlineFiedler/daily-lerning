@testable import DailyHangul
import XCTest

/// Tests für `UserDefaults.loadDayLog` (#199): Laden ist rein lesend, übersprungene
/// Einträge sichern den Rohwert, das neue Format entsteht beim regulären Speichern.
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

    func testLoadingNeverWritesBackEvenForLegacyLog() throws {
        // Mehrere Schreiber (#175): Ein Lesepfad (z. B. Widget) darf nie zurückschreiben.
        let json = #"{"days":[{"day":0,"practicedIDs":[],"newlyLearned":1}]}"#
        store(json)
        let log = try XCTUnwrap(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        XCTAssertEqual(log.days.count, 1)
        XCTAssertEqual(defaults.data(forKey: key), Data(json.utf8))
        XCTAssertNil(defaults.object(forKey: key + ".dropped"))
    }

    func testUnreadableDayKeyFallsBackToLegacyDay() throws {
        let berlin = CalendarDay(year: 2026, month: 7, day: 23)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let legacy = berlin.start(in: cal).timeIntervalSinceReferenceDate
        let json = #"{"days":[{"dayKey":"2026-02-31","day":"# + "\(legacy)" + #","practicedIDs":[],"newlyLearned":4}]}"#
        let decoder = JSONDecoder()
        decoder.userInfo[DayLogCoding.legacyCalendarKey] = cal
        let log = try decoder.decode(WeeklyActivity.self, from: Data(json.utf8))
        XCTAssertEqual(log.days.map(\.day), [berlin])
        XCTAssertEqual(log.days.first?.newlyLearned, 4)
    }

    func testSkippedEntryPreservesRawBlobEvenWithOlderCorruptBackup() throws {
        defaults.set(Data("alt".utf8), forKey: key + ".corrupt")
        let json = """
        {"days":[{"dayKey":"2026-02-31","practicedIDs":[],"newlyLearned":0},\
        {"dayKey":"2026-07-23","day":0,"practicedIDs":[],"newlyLearned":2}]}
        """
        store(json)
        let log = try XCTUnwrap(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        XCTAssertEqual(log.days.map(\.newlyLearned), [2])
        XCTAssertEqual(defaults.data(forKey: key + ".dropped"), Data(json.utf8), "Rohwert bleibt rekonstruierbar")
        XCTAssertEqual(defaults.data(forKey: key + ".corrupt"), Data("alt".utf8))
        XCTAssertEqual(defaults.data(forKey: key), Data(json.utf8), "Laden schreibt nicht")
    }

    func testGoalHistoryUsesSameLoader() throws {
        store(#"{"days":[{"day":0,"dailyTarget":3}]}"#)
        let history = try XCTUnwrap(defaults.loadDayLog(GoalHistory.self, forKey: key))
        XCTAssertEqual(history.days.first?.dailyTarget, 3)
    }

    func testSavingWritesNewFormat() throws {
        store(#"{"days":[{"day":0,"practicedIDs":[],"newlyLearned":1}]}"#)
        let log = try XCTUnwrap(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        defaults.saveJSON(log, forKey: key)
        XCTAssertNotNil(try storedEntries().first?["dayKey"] as? String)
        XCTAssertNotNil(try storedEntries().first?["day"] as? Double, "Alt-Feld bleibt für ältere Builds")
    }

    func testBlobWithoutDaysCountsAsCorrupt() {
        // Falsche Form (z. B. fremdes Top-Level-Feld) ist kein leerer Log, sondern kaputt.
        let json = #"{"eintraege":[]}"#
        store(json)
        XCTAssertNil(defaults.loadDayLog(WeeklyActivity.self, forKey: key))
        XCTAssertNil(defaults.loadDayLog(GoalHistory.self, forKey: key))
        XCTAssertEqual(defaults.data(forKey: key + ".corrupt"), Data(json.utf8))
    }
}
