import Foundation
import SwiftData

/// Einmalige Entfernung der früheren, hartcodierten Beispieldaten. Beim ersten Start
/// werden KEINE Vokabeln mehr angelegt – Inhalte kommen jetzt ausschließlich aus den
/// mitgelieferten CSV-Wortpaketen (siehe `WordPack`) bzw. eigenen Importen.
enum SeedData {

    // MARK: - Alt-Beispieldaten entfernen

    /// Die ursprünglich geseedeten Beispielgruppen: Name → (Farbe, Beispielwörter).
    /// Farbe und Wörter stammen aus dem alten `SeedData.insert` und machen die Gruppe
    /// eindeutig erkennbar – eine selbst angelegte gleichnamige Gruppe hat (fast immer)
    /// eine andere Farbe oder andere Wörter.
    private static let legacyGroups: [String: (colorHex: String, words: Set<String>)] = [
        "Verben": ("#22C55E", ["가다", "먹다", "마시다", "보다"]),
        "Essen": ("#F97316", ["사과", "밥", "물", "김치"])
    ]

    /// Der Alt-Seed wurde am 17.07.2026 entfernt (4ffd062). Beispielwörter sind daher
    /// immer älter als dieser Stichtag (mit einem Tag Puffer). Später angelegte Wörter sind
    /// garantiert eigene, auch wenn Gruppe, Farbe und Wort zufällig passen (Issue #204).
    static let legacySeedCutoff = Date(timeIntervalSince1970: 1_784_332_800) // 2026-07-18 00:00 UTC

    /// Flag: Alt-Seed wurde bereits einmalig entfernt. Liegt in `UserDefaults.standard`,
    /// damit es „Alles zurücksetzen" (löscht die App-Group-Suite) und einen Wechsel der
    /// App-Group-Suite überlebt – sonst liefe die Bereinigung erneut (Issue #204).
    static let removedFlagKey = "didRemoveLegacySeed"

    /// Entfernt einmalig die alten Beispieldaten („Verben"/„Essen" in Originalfarbe mit
    /// ausschließlich den bekannten Beispielwörtern). Leere oder veränderte Gruppen bleiben
    /// erhalten. Danach wird ein Flag gesetzt, damit später selbst angelegte gleichnamige
    /// Gruppen nie angetastet werden.
    ///
    /// - Parameters:
    ///   - defaults: Ablage des Flags (Standard: `UserDefaults.standard`).
    ///   - legacyDefaults: Frühere Ablage des Flags (App-Group-Suite). Ist es dort noch
    ///     gesetzt, gilt die Bereinigung als erledigt und das Flag wird übernommen.
    @MainActor
    static func removeLegacySeedIfNeeded(
        from context: ModelContext,
        defaults: UserDefaults = .standard,
        legacyDefaults: UserDefaults = AppGroup.defaults
    ) {
        guard !defaults.bool(forKey: removedFlagKey) else { return }
        if legacyDefaults.bool(forKey: removedFlagKey) {
            defaults.set(true, forKey: removedFlagKey)
            return
        }

        let groups = (try? context.fetch(FetchDescriptor<VocabGroup>())) ?? []
        for group in groups where isLegacySeedGroup(group) {
            context.delete(group) // cascade löscht die zugehörigen Vokabeln
        }
        // Flag nur nach erfolgreichem Speichern setzen – sonst beim nächsten Start erneut versuchen.
        guard context.saveOrLog() else {
            context.rollback()
            return
        }
        defaults.set(true, forKey: removedFlagKey)
    }

    /// `true`, wenn die Gruppe unverändert eine der alten Beispielgruppen ist: gleicher Name,
    /// Originalfarbe, nicht leer und nur Beispielwörter dieser Gruppe, die alle vor dem
    /// Stichtag `legacySeedCutoff` angelegt wurden.
    static func isLegacySeedGroup(_ group: VocabGroup) -> Bool {
        guard let legacy = legacyGroups[group.name],
              group.colorHex.caseInsensitiveCompare(legacy.colorHex) == .orderedSame,
              !group.vocabs.isEmpty
        else { return false }
        return group.vocabs.allSatisfy {
            legacy.words.contains($0.word) && $0.createdAt < legacySeedCutoff
        }
    }
}
