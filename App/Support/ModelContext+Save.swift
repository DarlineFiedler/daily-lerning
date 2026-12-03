import Foundation
import OSLog
import SwiftData

/// Gemeinsamer Logger für Persistenz-Fehler (auch von [[VocabBackup]] genutzt).
let persistenceLog = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.darlinefiedler.DailyHangul",
    category: "persistence"
)

extension ModelContext {
    /// Speichert den Kontext und protokolliert Fehler, statt sie stumm zu verwerfen
    /// (wie es `try? save()` tut). In Debug-Builds schlägt ein Fehler zusätzlich auf,
    /// damit er beim Entwickeln nicht unbemerkt bleibt.
    ///
    /// - Returns: `true`, wenn nichts zu speichern war oder das Speichern geklappt hat.
    @discardableResult
    func saveOrLog(_ site: StaticString = #function) -> Bool {
        guard hasChanges else { return true }
        do {
            try save()
            return true
        } catch {
            persistenceLog.error("SwiftData save failed at \(site, privacy: .public): \(error.localizedDescription, privacy: .public)")
            assertionFailure("SwiftData save failed: \(error)")
            return false
        }
    }
}
