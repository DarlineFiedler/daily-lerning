import ActivityKit
import Foundation
import SwiftData
import WidgetKit

/// „Alles zurücksetzen": versetzt die App vollständig in den Auslieferungszustand –
/// wie beim allerersten Start. Löscht alle Vokabeln & Beete, verwirft sämtliche
/// Einstellungen und Fortschritte (Ziel, Streak, XP, Erfolge, Tages-Challenge, Ziel-
/// Historie, Widget-Einstellungen, Erinnerung/Badge, Sprache) und springt über das
/// zurückgesetzte Onboarding-Flag zurück zur Begrüßung.
enum AppReset {
    @MainActor
    static func factoryReset(context: ModelContext, sessionStore: ActiveSessionStore) {
        // 0) Laufende Session, Widget-Daten & Live Activity abräumen (Issue #200) – VOR dem
        //    Löschen, damit keine Session mehr auf die gleich gelöschten Vokabeln zeigt.
        clearTransientState(sessionStore: sessionStore)

        // 1) Alle Modelldaten löschen (lokaler SwiftData-Store).
        try? context.delete(model: Vocab.self)
        try? context.delete(model: VocabGroup.self)
        context.saveOrLog()

        // 2) App-Einstellungen & Fortschritte (App-Group-Suite) komplett verwerfen.
        //    Name über `defaultsSuiteName`: im Unit-Test die isolierte Test-Suite (Issue #239).
        AppGroup.defaults.removePersistentDomain(forName: AppGroup.defaultsSuiteName)

        // 3) App-lokale Standard-Defaults (Presets + „Heute"-Auswahl). Der Migrations-
        //    Marker in UserDefaults.standard bleibt bewusst erhalten, damit gelöschte
        //    Daten nicht aus dem alten App-Group-Store zurückwandern (siehe StoreMigration).
        //    Ebenso bleibt das Seed-Flag (`SeedData.removedFlagKey`) erhalten, sonst löschte
        //    die Alt-Seed-Bereinigung später eigene Gruppen „Verben"/„Essen" (Issue #204).
        PracticePresetStore.resetAll()
        ["reviewDirection", "reviewModes", "reviewWordLimit", "reviewMeaningLanguage"]
            .forEach { UserDefaults.standard.removeObject(forKey: $0) }

        // 4) Geplante Erinnerungen abbestellen und App-Icon-Badge löschen.
        NotificationScheduler.cancel()
        BadgeUpdater.setBadge(0)

        // 5) Begrüßung erzwingen: Onboarding-Flag explizit auf „nicht abgeschlossen".
        //    Das feuert die KVO-Änderung, sodass RootView sofort zur OnboardingView
        //    wechselt (removePersistentDomain allein löst @AppStorage nicht zuverlässig aus).
        AppGroup.defaults.set(false, forKey: OnboardingState.completedKey)

        // 6) Widgets in den leeren Zustand neu laden.
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Räumt alles ab, was außerhalb des SwiftData-Stores noch Wortinhalte trägt (Issue #200):
    /// - gibt die app-weite Session frei (`finish`), damit der Deep-Link `dailyhangul://session`
    ///   keine Runde über gelöschte Vokabeln mehr wieder-präsentiert;
    /// - schreibt einen **leeren** Widget-Snapshot – sonst zeigt das Sperrbildschirm-Widget
    ///   gelöschte Wörter samt Bedeutung weiter (Datenschutz). Bewusst direkt und NICHT über
    ///   [[AppContentRefresh]] `afterVocabChange`, das bei flüchtigem Store nichts schreibt;
    /// - verwirft die Widget-Antwort-Queue, damit alte Tipps nicht nach dem Reset verbucht werden;
    /// - setzt die prozess-lokalen Refresh-Marker zurück, sodass der nächste Refresh sicher schreibt;
    /// - beendet alle laufenden Live Activities (auch „hängende" aus früheren Sessions).
    @MainActor
    static func clearTransientState(sessionStore: ActiveSessionStore) {
        sessionStore.finish()
        WidgetResultQueue.clear()
        // Frisch statt `WidgetSnapshot.empty` (statisch, `generatedAt` vom ersten Zugriff).
        WidgetSnapshot(words: [], settings: WidgetSettings(), generatedAt: .now).save()
        WidgetSnapshotWriter.resetCache()
        AppContentRefresh.lastActiveRefreshDay = nil
        for activity in Activity<PracticeActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
