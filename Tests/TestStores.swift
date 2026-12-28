@testable import DailyHangul
import Foundation

/// Gemeinsame Testhilfe zum Zurücksetzen der prozess-geteilten Streak- und Wochen-Stores in
/// `AppGroup.defaults`. Eine einzige Schlüsselliste statt Kopien pro Testklasse: kommt ein
/// neuer `StreakKeys`-/`WeeklyReviewKeys`-Schlüssel dazu, reicht eine Stelle, und kein Test
/// schleppt Zustand aus vorherigen Tests mit.
enum TestStores {

    /// Alle Schlüssel, die Streak (`StreakStore`) und Wochenrückblick (`WeeklyReviewStore`)
    /// in `AppGroup.defaults` beschreiben.
    static let streakAndWeeklyKeys = [
        StreakKeys.current, StreakKeys.longest, StreakKeys.lastActiveDay,
        StreakKeys.jokers, StreakKeys.weekAnchor, StreakKeys.jokerUses,
        StreakKeys.activeDays, WeeklyReviewKeys.log
    ]

    /// Entfernt die Streak- und Wochen-Schlüssel plus optionale weitere Schlüssel – jeweils
    /// samt der `<key>.corrupt`-Sicherung aus `decodeJSONOrPreserve`, damit auch die keinen
    /// Zustand in den nächsten Test trägt (Issue #239).
    static func resetStreakAndWeekly(plus extraKeys: [String] = []) {
        for key in streakAndWeeklyKeys + extraKeys {
            AppGroup.defaults.removeObject(forKey: key)
            AppGroup.defaults.removeObject(forKey: key + ".corrupt")
        }
    }
}
