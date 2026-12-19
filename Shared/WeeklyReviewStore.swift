import Foundation

enum WeeklyReviewKeys {
    static let log = "weeklyReview.log" // JSON-kodiertes WeeklyActivity
}

/// Persistenz-Keys für das selbst gesetzte Tages-/Wochenziel (in `AppGroup.defaults`).
enum GoalKeys {
    static let metric = "goal.metric" // GoalMetric.rawValue
    static let weekly = "goal.weekly" // Zielwert pro Woche (0 = aus)
    static let daily = "goal.daily" // Zielwert pro Tag (0 = aus)
}

/// Zielart des persönlichen Lernziels: entweder *geübte* oder *neu gelernte* Wörter.
/// Wird gemeinsam für Tages- und Wochenziel verwendet.
enum GoalMetric: String, CaseIterable, Identifiable {
    case practiced
    case learned

    var id: String { rawValue }
    /// Localization-Key für das Label im Einstellungs-Picker.
    var labelKey: String { "settings.goal.metric.\(rawValue)" }
}

/// Vordefinierte Zielwert-Optionen für die Einstellungs-Picker (jeweils inkl. `0` = aus).
enum GoalOptions {
    static let weekly = [0, 5, 10, 15, 20, 30, 50, 75, 100, 150, 200, 300]
    static let daily = [0, 1, 2, 3, 5, 8, 10, 15, 20, 30, 50]

    /// Obergrenze für frei eingegebene Zielwerte – schützt vor versehentlich
    /// riesigen Eingaben, die Fortschrittsringe/Badges unsinnig machen würden.
    static let maxCustom = 9999
    /// Standard: kein Ziel gesetzt – die Ziel-Karte erscheint erst, wenn der Nutzer
    /// bewusst einen Wert wählt (verhindert ungefragte Karten/Badges nach Update).
    static let defaultWeekly = 0
    static let defaultDaily = 0

    /// Normalisiert eine Freitext-Eingabe zu einem gültigen Zielwert.
    /// Gültig sind ganze Zahlen `0…maxCustom` (0 = Ziel aus); zu große Werte werden
    /// auf `maxCustom` gekappt. Leere, negative oder nicht-numerische Eingaben liefern
    /// `nil` – der Aufrufer lässt den Wert dann unverändert.
    static func normalizedCustom(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nur reine ASCII-Ziffernfolgen sind gültig (schließt leer, negativ, Dezimal
        // und Nicht-Zahlen aus). Eine so lange Folge, dass sie `Int` überschreitet, ist
        // eindeutig „viel zu groß" → auf `maxCustom` kappen statt verwerfen.
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        guard let entered = Int(trimmed) else { return maxCustom }
        return min(entered, maxCustom)
    }
}

/// Zusammenfassung einer abgeschlossenen Kalenderwoche – rein abgeleitet, für die
/// Home-Karte. `deltaPercent` vergleicht die geübten Wörter mit der Vorwoche
/// (`nil`, wenn es keine Vorwochen-Daten gibt, z.B. nach Neuinstallation).
struct WeeklyReview: Equatable {
    let weekStart: Date
    let practicedCount: Int
    let newlyLearnedCount: Int
    let streak: Int
    let deltaPercent: Int?

    /// Gab es in der betrachteten Woche überhaupt Aktivität? Steuert, ob die
    /// Home-Karte gezeigt wird (kein leerer Rückblick bei Neuinstallation).
    var hasActivity: Bool { practicedCount > 0 || newlyLearnedCount > 0 }
}

/// Ein Wochen-Aggregat für die Lernkurve (#40): geübte/neu gelernte Wörter sowie
/// richtige/falsche Antworten der Kalenderwoche ab `weekStart`. Rein abgeleitet.
struct WeekBucket: Equatable {
    let weekStart: Date
    let practiced: Int
    let newlyLearned: Int
    let correct: Int
    let wrong: Int

    /// Trefferquote in Prozent (gerundet); `nil`, wenn in der Woche nicht
    /// beantwortet wurde (verhindert eine irreführende 0 %-Linie).
    var accuracy: Int? {
        let answered = correct + wrong
        return answered == 0 ? nil : Int(round(Double(correct) / Double(answered) * 100))
    }

    /// Gab es in der Woche überhaupt Aktivität?
    var hasActivity: Bool { practiced > 0 || newlyLearned > 0 || correct + wrong > 0 }
}

/// Persistenz-Keys eines `WeeklyActivity.DayEntry`. Auf Dateiebene statt verschachtelt,
/// weil der synthetisierte `WeeklyActivity.CodingKeys` sonst die Namenssuche gewinnt.
private enum DayEntryKeys: String, CodingKey {
    case day, dayKey, practicedIDs, newlyLearned, correctCount, wrongCount
}

/// Reiner, testbarer Aktivitäts-Log für den Wochenrückblick: pro Kalendertag ein
/// Aggregat aus den *distinct* geübten Wort-IDs, der Anzahl neu auf „Gelernt"
/// gestiegener Wörter sowie richtigen/falschen Antworten. Enthält keine Persistenz –
/// `WeeklyReviewStore` lädt/speichert ihn (analog zu [[StreakStore]] / `StreakState`).
///
/// Tage sind zeitzonenneutrale `CalendarDay`s: Nach einem Zeitzonenwechsel trifft das
/// Verbuchen weiter den Eintrag desselben Kalendertags, statt einen zweiten anzulegen (#199).
struct WeeklyActivity: Codable, Equatable {

    /// `userInfo`-Schlüssel für den Kalender, mit dem das Alt-Feld `day` (absoluter
    /// Tagesanfang) gelesen bzw. geschrieben wird. Ohne Angabe gilt `.current`.
    static let legacyCalendarKey = CodingUserInfoKey(rawValue: "weeklyActivity.legacyCalendar")!

    /// Aggregat eines einzelnen Kalendertags.
    struct DayEntry: Codable, Equatable {
        var day: CalendarDay // gespeichert als `dayKey` (`yyyy-MM-dd`) plus Alt-Feld `day`
        var practicedIDs: Set<UUID> // eindeutige geübte Wörter → keine Doppelzählung
        var newlyLearned: Int // Wörter, die an diesem Tag erstmals „Gelernt" wurden
        var correctCount: Int // richtig beantwortete Antworten (für Trefferquote)
        var wrongCount: Int // falsch beantwortete Antworten (für Trefferquote)

        init(day: CalendarDay, practicedIDs: Set<UUID>, newlyLearned: Int,
             correctCount: Int = 0, wrongCount: Int = 0) {
            self.day = day
            self.practicedIDs = practicedIDs
            self.newlyLearned = newlyLearned
            self.correctCount = correctCount
            self.wrongCount = wrongCount
        }

        // Migrationssicher: alte Logs (vor der Trefferquote) haben keine
        // `correctCount`/`wrongCount`-Keys – ohne dieses eigene Decoding würde der
        // synthetisierte Decoder scheitern und die gesamte Historie verwerfen.
        // Maßgeblich ist `dayKey` (#199). Fehlt er (Einträge von Build ≤ 100), wird `day` –
        // ein absoluter Tagesanfang – wie beim Streak (#190) auf die nächste lokale
        // Mitternacht gerundet.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: DayEntryKeys.self)
            if let key = try c.decodeIfPresent(String.self, forKey: .dayKey) {
                guard let parsed = CalendarDay(key: key) else {
                    throw DecodingError.dataCorruptedError(forKey: .dayKey, in: c,
                                                           debugDescription: "Ungültiger Tag: \(key)")
                }
                day = parsed
            } else {
                let legacy = try c.decode(Date.self, forKey: .day)
                day = CalendarDay(legacyTimestamp: legacy.timeIntervalSince1970,
                                  calendar: WeeklyActivity.legacyCalendar(decoder.userInfo))
            }
            practicedIDs = try c.decode(Set<UUID>.self, forKey: .practicedIDs)
            newlyLearned = try c.decode(Int.self, forKey: .newlyLearned)
            correctCount = try c.decodeIfPresent(Int.self, forKey: .correctCount) ?? 0
            wrongCount = try c.decodeIfPresent(Int.self, forKey: .wrongCount) ?? 0
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: DayEntryKeys.self)
            try c.encode(day.key, forKey: .dayKey)
            // Alt-Feld weiter mitschreiben: Ältere Builds lesen `day` als `Date` und würden
            // ohne es den ganzen Log verwerfen (Downgrade, z. B. TestFlight-Rollback).
            try c.encode(day.start(in: WeeklyActivity.legacyCalendar(encoder.userInfo)), forKey: .day)
            try c.encode(practicedIDs, forKey: .practicedIDs)
            try c.encode(newlyLearned, forKey: .newlyLearned)
            try c.encode(correctCount, forKey: .correctCount)
            try c.encode(wrongCount, forKey: .wrongCount)
        }

        /// Fasst einen zweiten Eintrag desselben Tags in diesen zusammen.
        mutating func absorb(_ other: DayEntry) {
            practicedIDs.formUnion(other.practicedIDs)
            newlyLearned += other.newlyLearned
            correctCount += other.correctCount
            wrongCount += other.wrongCount
        }
    }

    var days: [DayEntry] = []

    init(days: [DayEntry] = []) {
        self.days = days
    }

    private enum ActivityKeys: String, CodingKey { case days }

    fileprivate static func legacyCalendar(_ userInfo: [CodingUserInfoKey: Any]) -> Calendar {
        userInfo[legacyCalendarKey] as? Calendar ?? .current
    }

    /// Liest einen Tageseintrag, ohne bei einem kaputten Eintrag den ganzen Log zu verwerfen.
    private struct LossyDayEntry: Decodable {
        let entry: DayEntry?
        init(from decoder: Decoder) throws {
            entry = try? DayEntry(from: decoder)
        }
    }

    /// Unlesbare Einträge werden übersprungen, die übrigen Tage bleiben erhalten.
    ///
    /// Vor #199 konnte ein Zeitzonenwechsel zwei Einträge für denselben Kalendertag
    /// erzeugen (Wörter doppelt gezählt). Nach der Migration fallen beide auf denselben
    /// `CalendarDay` – sie werden hier zu einem Eintrag zusammengeführt.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: ActivityKeys.self)
        let decoded = try (c.decodeIfPresent([LossyDayEntry].self, forKey: .days) ?? []).compactMap(\.entry)
        var merged: [DayEntry] = []
        var indexByDay: [CalendarDay: Int] = [:]
        for entry in decoded {
            if let index = indexByDay[entry.day] {
                merged[index].absorb(entry)
            } else {
                indexByDay[entry.day] = merged.count
                merged.append(entry)
            }
        }
        days = merged
    }

    /// Aufbewahrungsfenster (Tage). Deckt neben dem Wochenrückblick (letzte + Vorwoche)
    /// auch die ~13 Wochen der Lernkurve (#40) und die 3-Monats-Heatmap (#54) ab.
    static let retentionDays = 91

    /// Verbucht ein geübtes Wort am `date`. `becameLearned` = das Wort ist mit
    /// dieser Antwort erstmals auf „Gelernt" gestiegen; `correct` = die Antwort war
    /// richtig (für die Trefferquote). Immutable + selbst-prunend.
    func recording(wordID: UUID, becameLearned: Bool, correct: Bool,
                   on date: Date, calendar: Calendar) -> WeeklyActivity {
        var copy = self
        let day = CalendarDay(date, calendar: calendar)
        if let index = copy.days.firstIndex(where: { $0.day == day }) {
            copy.days[index].practicedIDs.insert(wordID)
            if becameLearned { copy.days[index].newlyLearned += 1 }
            if correct { copy.days[index].correctCount += 1 } else { copy.days[index].wrongCount += 1 }
        } else {
            copy.days.append(DayEntry(day: day,
                                      practicedIDs: [wordID],
                                      newlyLearned: becameLearned ? 1 : 0,
                                      correctCount: correct ? 1 : 0,
                                      wrongCount: correct ? 0 : 1))
        }
        copy.pruneHistory(before: day)
        return copy
    }

    /// Rückblick auf die letzte ABGESCHLOSSENE Kalenderwoche (die Woche vor der,
    /// die `date` enthält). `streak` wird von außen (StreakStore) hereingereicht.
    func lastCompletedWeekReview(asOf date: Date, calendar: Calendar, streak: Int) -> WeeklyReview {
        let currentWeekStart = calendar.startOfWeek(for: date)
        let lastWeekStart = calendar.date(byAdding: .day, value: -7, to: currentWeekStart) ?? currentWeekStart
        let prevWeekStart = calendar.date(byAdding: .day, value: -14, to: currentWeekStart) ?? currentWeekStart

        let last = totals(forWeekStarting: lastWeekStart, calendar: calendar)
        let prev = totals(forWeekStarting: prevWeekStart, calendar: calendar)

        var delta: Int?
        if prev.practiced > 0 {
            let change = Double(last.practiced - prev.practiced) / Double(prev.practiced) * 100
            delta = Int(change.rounded())
        }

        return WeeklyReview(weekStart: lastWeekStart,
                            practicedCount: last.practiced,
                            newlyLearnedCount: last.newlyLearned,
                            streak: streak,
                            deltaPercent: delta)
    }

    /// Zwischenstand der LAUFENDEN Kalenderwoche (die Woche, die `date` enthält) –
    /// Basis für das Wochenziel. Nutzt dieselbe Aggregation wie der Rückblick.
    func currentWeekTotals(asOf date: Date, calendar: Calendar) -> (practiced: Int, learned: Int) {
        let t = totals(forWeekStarting: calendar.startOfWeek(for: date), calendar: calendar)
        return (t.practiced, t.newlyLearned)
    }

    /// Zwischenstand des HEUTIGEN Tages – Basis für das Tagesziel. `0/0`, wenn für den
    /// Tag noch kein Eintrag existiert.
    func dayTotals(on date: Date, calendar: Calendar) -> (practiced: Int, learned: Int) {
        let day = CalendarDay(date, calendar: calendar)
        guard let entry = days.first(where: { $0.day == day }) else { return (0, 0) }
        return (entry.practicedIDs.count, entry.newlyLearned)
    }

    // MARK: - Serien für Statistik (Lernkurve / Heatmap)

    /// Wochenserie für die Lernkurve (#40): die letzten `weeks` Kalenderwochen
    /// (älteste zuerst), inklusive Wochen ohne Aktivität (als Nullwerte). `asOf`
    /// bestimmt die aktuelle Woche.
    func weeklySeries(weeks: Int, asOf date: Date, calendar: Calendar) -> [WeekBucket] {
        guard weeks > 0 else { return [] }
        let currentWeekStart = calendar.startOfWeek(for: date)
        return (0 ..< weeks).reversed().compactMap { offset in
            guard let start = calendar.date(byAdding: .day, value: -7 * offset, to: currentWeekStart) else { return nil }
            return totals(forWeekStarting: start, calendar: calendar)
        }
    }

    /// Tages-Übungsmengen für die Heatmap (#54): `startOfDay → Anzahl distinct
    /// geübter Wörter` für die letzten `days` Tage. Tage ohne Eintrag fehlen im
    /// Dict (der Aufrufer wertet sie als 0).
    func dailyPracticed(days count: Int, asOf date: Date, calendar: Calendar) -> [Date: Int] {
        guard count > 0 else { return [:] }
        let today = CalendarDay(date, calendar: calendar)
        let cutoff = today.adding(days: -(count - 1))
        var result: [Date: Int] = [:]
        for entry in days where entry.day >= cutoff && entry.day <= today {
            result[entry.day.start(in: calendar)] = entry.practicedIDs.count
        }
        return result
    }

    // MARK: - Intern

    /// Aggregiert die Kalenderwoche `[weekStart, weekStart+7)` zu einem `WeekBucket`.
    ///
    /// `practiced` summiert die **pro Tag** eindeutig geübten Wörter über die Woche
    /// auf (nicht wochenweit dedupliziert). So trägt jeder Übungstag bei – auch wenn
    /// dasselbe Wort an mehreren Tagen wiederholt wird –, konsistent zum Tagesziel.
    private func totals(forWeekStarting weekStart: Date, calendar: Calendar) -> WeekBucket {
        let firstDay = CalendarDay(weekStart, calendar: calendar)
        let weekEnd = firstDay.adding(days: 7)
        var practiced = 0
        var learned = 0
        var correct = 0
        var wrong = 0
        for entry in days where entry.day >= firstDay && entry.day < weekEnd {
            practiced += entry.practicedIDs.count // Summe der je Tag distinct geübten Wörter
            learned += entry.newlyLearned
            correct += entry.correctCount
            wrong += entry.wrongCount
        }
        return WeekBucket(weekStart: weekStart, practiced: practiced, newlyLearned: learned,
                          correct: correct, wrong: wrong)
    }

    /// Entfernt Tageseinträge, die älter als `retentionDays` sind.
    private mutating func pruneHistory(before today: CalendarDay) {
        let cutoff = today.adding(days: -Self.retentionDays)
        days.removeAll { $0.day < cutoff }
    }
}

/// Persistiert den Wochen-Aktivitäts-Log im geteilten App-Group-`UserDefaults`
/// (JSON), analog zu [[StreakStore]]. Kein SwiftData-Modell/Migration nötig –
/// die Tages-Aggregate leben, wie der Streak-Verlauf, in den Defaults.
enum WeeklyReviewStore {
    private static var d: UserDefaults { AppGroup.defaults }

    /// Verbucht ein geübtes Wort. Bei jeder Übungsantwort aufrufen (idempotent
    /// bzgl. distinct Wörtern pro Tag). `becameLearned` markiert den Erstaufstieg
    /// auf „Gelernt".
    static func record(wordID: UUID, becameLearned: Bool, correct: Bool,
                       on date: Date = .now, calendar: Calendar = .current) {
        save(load().recording(wordID: wordID, becameLearned: becameLearned, correct: correct,
                              on: date, calendar: calendar))
    }

    /// Rückblick auf die letzte abgeschlossene Woche inkl. aktuellem Streak.
    static func currentReview(asOf date: Date = .now, calendar: Calendar = .current) -> WeeklyReview {
        load().lastCompletedWeekReview(
            asOf: date,
            calendar: calendar,
            streak: StreakStore.displayStreak(asOf: date, calendar: calendar)
        )
    }

    /// Fortschritt der laufenden Woche gegen das Wochenziel (Anzahl gemäß `metric`).
    static func weekProgress(for metric: GoalMetric, asOf date: Date = .now, calendar: Calendar = .current) -> Int {
        value(of: metric, in: load().currentWeekTotals(asOf: date, calendar: calendar))
    }

    /// Fortschritt des heutigen Tages gegen das Tagesziel (Anzahl gemäß `metric`).
    static func dayProgress(for metric: GoalMetric, asOf date: Date = .now, calendar: Calendar = .current) -> Int {
        value(of: metric, in: load().dayTotals(on: date, calendar: calendar))
    }

    /// Wochenserie für die Lernkurve (#40) – die letzten `weeks` Kalenderwochen.
    static func weeklySeries(weeks: Int, asOf date: Date = .now, calendar: Calendar = .current) -> [WeekBucket] {
        load().weeklySeries(weeks: weeks, asOf: date, calendar: calendar)
    }

    /// Tages-Übungsmengen für die Heatmap (#54) – die letzten `days` Tage.
    static func dailyPracticed(days: Int, asOf date: Date = .now, calendar: Calendar = .current) -> [Date: Int] {
        load().dailyPracticed(days: days, asOf: date, calendar: calendar)
    }

    private static func value(of metric: GoalMetric, in totals: (practiced: Int, learned: Int)) -> Int {
        switch metric {
        case .practiced: return totals.practiced
        case .learned: return totals.learned
        }
    }

    // MARK: - Batch (Übungs-Hotpath)

    /// Lädt den persistierten Log für Aufrufer, die mehrere Buchungen im Speicher
    /// sammeln und gebündelt via `saveActivity(_:)` zurückschreiben – so entfällt der
    /// volle JSON-Decode/Encode je Übungsantwort.
    ///
    /// Es gibt mehrere Schreiber (Übungssession, Widget-Reconciler). Deshalb nie einen
    /// geladenen Vollstand über längere Zeit cachen und später zurückschreiben – das
    /// überschreibt zwischenzeitliche Buchungen (#175). Stattdessen unmittelbar vor dem
    /// Schreiben laden, Änderungen anwenden und sofort speichern (load → merge → save),
    /// wie `PracticeSession.flushProgress()` mit seinen gesammelten Deltas.
    static func loadActivity() -> WeeklyActivity { load() }

    /// Schreibt einen im Speicher gesammelten Log gebündelt zurück.
    static func saveActivity(_ activity: WeeklyActivity) { save(activity) }

    // MARK: - Laden / Speichern

    private static func load() -> WeeklyActivity {
        // Bei korruptem Blob den Rohwert sichern, statt ihn beim nächsten save() zu verlieren.
        d.decodeJSONOrPreserve(WeeklyActivity.self, forKey: WeeklyReviewKeys.log) ?? WeeklyActivity()
    }

    private static func save(_ activity: WeeklyActivity) {
        d.saveJSON(activity, forKey: WeeklyReviewKeys.log)
    }
}
