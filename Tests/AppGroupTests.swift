@testable import DailyHangul
import XCTest

/// Issue #239: Im Unit-Test-Prozess dürfen `AppGroup.defaults` und `AppGroup.containerURL`
/// nie auf die echte App-Group zeigen – sonst löscht ein Testlauf bei einem signierten Build
/// echte Widget-Queue, Streak und Wochen-Log auf dem Simulator.
final class AppGroupTests: XCTestCase {

    func testRunsAsUnitTestProcess() {
        XCTAssertTrue(AppGroup.isUnitTestProcess)
    }

    func testDefaultsUseIsolatedSuite() {
        XCTAssertNotEqual(AppGroup.defaultsSuiteName, AppGroup.identifier)
        XCTAssertEqual(AppGroup.defaultsSuiteName, AppGroup.identifier + ".unittests")
    }

    /// Ein Schreibvorgang in `AppGroup.defaults` landet nicht in der echten App-Group-Suite.
    func testWritesDoNotReachRealAppGroupSuite() throws {
        let key = "appGroupTests.isolation.\(UUID().uuidString)"
        defer { AppGroup.defaults.removeObject(forKey: key) }
        let real = try XCTUnwrap(UserDefaults(suiteName: AppGroup.identifier))

        AppGroup.defaults.set(true, forKey: key)

        XCTAssertTrue(AppGroup.defaults.bool(forKey: key))
        XCTAssertNil(real.object(forKey: key))
    }

    func testContainerIsIsolatedTempDirectory() {
        let container = AppGroup.containerURL.standardizedFileURL
        XCTAssertTrue(container.path.hasPrefix(URL.temporaryDirectory.standardizedFileURL.path))
        XCTAssertEqual(container.lastPathComponent, "AppGroupUnitTests")
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        if let real = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier) {
            XCTAssertFalse(container.path.hasPrefix(real.standardizedFileURL.path))
        }
    }

    func testSnapshotLivesInIsolatedContainer() {
        XCTAssertEqual(AppGroup.snapshotURL.deletingLastPathComponent().standardizedFileURL,
                       AppGroup.containerURL.standardizedFileURL)
    }

    /// `TestStores.resetStreakAndWeekly` räumt auch die `<key>.corrupt`-Sicherungen ab.
    func testResetRemovesCorruptBackups() {
        let key = StreakKeys.activeDays
        let extra = "appGroupTests.extra"
        AppGroup.defaults.set(Data([0xFF]), forKey: key + ".corrupt")
        AppGroup.defaults.set(Data([0xFF]), forKey: extra + ".corrupt")

        TestStores.resetStreakAndWeekly(plus: [extra])

        XCTAssertNil(AppGroup.defaults.object(forKey: key + ".corrupt"))
        XCTAssertNil(AppGroup.defaults.object(forKey: extra + ".corrupt"))
    }
}
