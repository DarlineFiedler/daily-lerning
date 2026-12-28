import Foundation
import XCTest

/// Sichert die Privacy Manifests von App und Widget ab (Issue #196, ITMS-91053): Beide müssen im
/// gebauten Bundle liegen und die genutzten Required-Reason-APIs mit Grund deklarieren. Fällt eine
/// Datei aus der Resources-Phase oder geht ein Grund verloren, lehnt App Store Connect den Upload ab.
final class PrivacyManifestTests: XCTestCase {

    private static let manifestName = "PrivacyInfo.xcprivacy"

    /// Die Unit-Tests laufen im App-Prozess → `Bundle.main` ist die App.
    private var appManifestURL: URL {
        Bundle.main.bundleURL.appendingPathComponent(Self.manifestName)
    }

    private var widgetManifestURL: URL? {
        Bundle.main.builtInPlugInsURL?
            .appendingPathComponent("DailyHangulWidget.appex")
            .appendingPathComponent(Self.manifestName)
    }

    func testAppManifestDeclaresNoTrackingAndNoCollectedData() throws {
        try assertNoTrackingAndNoCollectedData(loadManifest(at: appManifestURL))
    }

    func testAppManifestDeclaresUserDefaultsAndFileTimestampReasons() throws {
        let reasons = try accessedAPIReasons(loadManifest(at: appManifestURL))
        // CA92.1: eigene `UserDefaults.standard`-Werte; 1C8F.1: geteilte App-Group-Suite.
        XCTAssertEqual(reasons["NSPrivacyAccessedAPICategoryUserDefaults"], ["CA92.1", "1C8F.1"])
        // 3B52.1: Dateigröße von Dateien, die die Nutzerin per Dokument-Picker wählt – an ZWEI Stellen:
        // CSV-Import (`VocabImportFile.load`, `.fileSizeKey` + `attributesOfItem`) und Backup-Restore
        // (`SettingsView.restoreBackup`, `.fileSizeKey`). Der Grund bleibt nötig, solange eine davon existiert.
        XCTAssertEqual(reasons["NSPrivacyAccessedAPICategoryFileTimestamp"], ["3B52.1"])
    }

    func testWidgetManifestIsBundledAndDeclaresUserDefaultsReasons() throws {
        let url = try XCTUnwrap(widgetManifestURL, "App hat keinen PlugIns-Ordner")
        let manifest = try loadManifest(at: url)
        try assertNoTrackingAndNoCollectedData(manifest)
        let reasons = try accessedAPIReasons(manifest)
        XCTAssertEqual(reasons["NSPrivacyAccessedAPICategoryUserDefaults"], ["CA92.1", "1C8F.1"])
        XCTAssertNil(reasons["NSPrivacyAccessedAPICategoryFileTimestamp"])
    }

    // MARK: - Helpers

    private func loadManifest(at url: URL) throws -> [String: Any] {
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Manifest fehlt: \(url.path)")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    private func assertNoTrackingAndNoCollectedData(_ manifest: [String: Any]) throws {
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual(try XCTUnwrap(manifest["NSPrivacyTrackingDomains"] as? [String]), [])
        XCTAssertEqual(try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [Any]).count, 0)
    }

    /// Gründe je API-Kategorie als Menge – die Reihenfolge im Manifest ist für Apple egal, ein
    /// Umsortieren (z. B. durch Xcodes Plist-Editor) darf den Test nicht rot machen.
    private func accessedAPIReasons(_ manifest: [String: Any]) throws -> [String: Set<String>] {
        let entries = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var result: [String: Set<String>] = [:]
        for entry in entries {
            let type = try XCTUnwrap(entry["NSPrivacyAccessedAPIType"] as? String)
            result[type] = try Set(XCTUnwrap(entry["NSPrivacyAccessedAPITypeReasons"] as? [String]))
        }
        return result
    }
}
