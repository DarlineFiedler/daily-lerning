import Foundation

enum GoalHistoryKeys {
    static let log = "goal.history" // JSON-kodierte GoalHistory
    /// Einmal-Flag: Altdaten-Bereinigung (`closingLegacySwitchOff`) erledigt (#198).
    static let switchOffMigrated = "goal.history.switchOffMigrated"
}

/// Reine, testbare Historie des selbst gesetzten Tages-/Wochenziels: pro Kalendertag
/// ein Snapshot der an dem Tag geltenden Zielwerte (Tages-/Wochenziel + Metrik).
/// Enthält keine Persistenz – `GoalHistoryStore` lädt/speichert sie (analog zu
/// [[WeeklyReviewStore]] / [[StreakStore]]).
///
/// Nötig, weil das aktuelle Ziel (`GoalKeys`) nur als Einzelwert gespeichert wird – ohne
/// diese Historie ließe sich später nicht mehr rekonstruieren, welches Ziel an einem
/// bestimmten Tag galt (der Nutzer kann die Anzahl jederzeit ändern).
struct GoalHistory: Codable, Equatable {

    /// Ziel-Snapshot eines einzelnen Kalendertags.
    struct Entry: Codable, Equatable {
        var day: Date // Tagesanfang
        var dailyTarget: Int // an dem Tag geltendes Tagesziel (0 = aus)
        var weeklyTarget: Int // an dem Tag geltendes Wochenziel (0 = aus)
        var metricRaw: String // GoalMetric.rawValue an dem Tag

        init(day: Date, dailyTarget: Int, weeklyTarget: Int, metricRaw: String) {
            self.day = day
            self.dailyTarget = dailyTarget
            self.weeklyTarget = weeklyTarget
            self.metricRaw = metricRaw
        }

        // Migrationssicher: fehlende Felder in Alt-Logs fallen auf neutrale Werte
        // zurück, statt die gesamte Historie beim Decodieren zu verwerfen.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            day = try c.decode(Date.self, forKey: .day)
            dailyTarget = try c.decodeIfPresent(Int.self, forKey: .dailyTarget) ?? 0
            weeklyTarget = try c.decodeIfPresent(Int.self, forKey: .weeklyTarget) ?? 0
            metricRaw = try c.decodeIfPresent(String.self, forKey: .metricRaw) ?? GoalMetric.practiced.rawValue
        }
    }

    var days: [Entry] = []

    /// Aufbewahrungsfenster (Tage) – deckungsgleich mit dem Aktivitäts-Log, damit
    /// Kalender/Statistik über denselben Zeitraum auswertbar bleiben.
    static let retentionDays = 91

    /// Schreibt den heute geltenden Ziel-Snapshot. Idempotent pro Kalendertag –
    /// mehrfache Aufrufe am selben Tag überschreiben den Eintrag, damit er den
    /// aktuellen Endstand (z.B. nach einer Ziel-Änderung) widerspiegelt.
    ///
    /// Ein Eintrag gilt ab seinem Tag bis zum nächsten Eintrag (siehe `GoalStats`).
    /// Deshalb wird ein abgeschaltetes Ziel (0/0) nur dann aufgezeichnet, wenn davor ein
    /// aktives Ziel galt – sonst liefe das alte Ziel über die Pause weiter (#198). Ohne
    /// vorheriges aktives Ziel entsteht kein reiner Null-Eintrag. Immutable + selbst-prunend.
    func recordingSnapshot(dailyTarget: Int, weeklyTarget: Int, metric: GoalMetric,
                           on date: Date, calendar: Calendar) -> GoalHistory {
        var copy = self
        let day = calendar.startOfDay(for: date)
        // Tagesvergleich per Kalender statt exakt – nach einem Zeitzonenwechsel liegt ein
        // Eintrag desselben Tages sonst auf einem anderen Zeitstempel und würde verdoppelt.
        let hasSameDayEntry = copy.days.contains { calendar.isDate($0.day, inSameDayAs: day) }
        let previous = copy.days
            .filter { $0.day < day && !calendar.isDate($0.day, inSameDayAs: day) }
            .max { $0.day < $1.day }
        let previousWasActive = previous.map { $0.dailyTarget > 0 || $0.weeklyTarget > 0 } ?? false
        // Aufzeichnen, wenn ein Ziel aktiv ist, der Tag schon einen Eintrag hat (der dann
        // aktualisiert wird) oder ein zuvor aktives Ziel jetzt abgeschaltet wurde.
        if dailyTarget > 0 || weeklyTarget > 0 || hasSameDayEntry || previousWasActive {
            // Alle Einträge desselben Tages ersetzen (Altdaten können Duplikate enthalten),
            // damit `GoalStats` garantiert den neuen Stand sieht.
            copy.days.removeAll { calendar.isDate($0.day, inSameDayAs: day) }
            copy.days.append(Entry(day: day, dailyTarget: dailyTarget,
                                   weeklyTarget: weeklyTarget, metricRaw: metric.rawValue))
        }
        copy.pruneHistory(before: date, calendar: calendar)
        return copy
    }

    /// Ziel-Snapshot eines Tages, oder `nil` wenn für den Tag keiner existiert. Vergleicht
    /// per Kalendertag und liefert bei Duplikaten den zuletzt angehängten – wie `GoalStats`.
    func entry(on date: Date, calendar: Calendar) -> Entry? {
        days.last { calendar.isDate($0.day, inSameDayAs: date) }
    }

    /// Einmalige Bereinigung von Altdaten (#198). Früher wurde das Abschalten eines Ziels
    /// nur aufgezeichnet, wenn der Tag schon einen Eintrag hatte. Seit Einträge bis zur
    /// nächsten Änderung weitergelten, liefe ein aktiver letzter Eintrag sonst bis heute
    /// weiter. Bereinigt wird nur bei sicherem Signal: Ist das Ziel aktuell aus (0/0), der
    /// jüngste Eintrag aber aktiv, wurde es danach abgeschaltet – die Pause beginnt am
    /// Folgetag des letzten aktiven Eintrags (an aktiven Tagen schrieb Home in der Regel
    /// einen Eintrag). Andere Lücken in Altdaten lassen sich nicht von Tagen ohne App-Start
    /// unterscheiden; dort gilt das Ziel bewusst weiter.
    func closingLegacySwitchOff(dailyTarget: Int, weeklyTarget: Int,
                                on date: Date, calendar: Calendar) -> GoalHistory {
        guard dailyTarget == 0, weeklyTarget == 0 else { return self }
        let today = calendar.startOfDay(for: date)
        guard let last = latestEntry(onOrBefore: today, calendar: calendar),
              last.dailyTarget > 0 || last.weeklyTarget > 0,
            let offDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last.day)),
            offDay <= today else { return self }
        var copy = self
        copy.days.append(Entry(day: offDay, dailyTarget: 0, weeklyTarget: 0, metricRaw: last.metricRaw))
        return copy
    }

    /// Jüngster Eintrag am oder vor `date` (per Kalendertag). Bei mehreren Einträgen desselben
    /// Tages gewinnt der zuletzt angehängte – dieselbe Regel wie in `GoalStats` und `entry(on:)`.
    private func latestEntry(onOrBefore date: Date, calendar: Calendar) -> Entry? {
        let limit = calendar.startOfDay(for: date)
        var result: (day: Date, entry: Entry)?
        for entry in days {
            let day = calendar.startOfDay(for: entry.day)
            if day <= limit, day >= (result?.day ?? .distantPast) { result = (day, entry) }
        }
        return result?.entry
    }

    /// Entfernt Einträge, die älter als `retentionDays` sind. Der jüngste Eintrag vor dem
    /// Stichtag bleibt als Anker erhalten und wird auf den Stichtag umdatiert (sofern dort
    /// kein Eintrag liegt) – sonst ginge ein seit über `retentionDays` unverändertes Ziel
    /// verloren, und alle Tage danach würden als „kein Ziel" gewertet.
    private mutating func pruneHistory(before date: Date, calendar: Calendar) {
        let start = calendar.startOfDay(for: date)
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.retentionDays, to: start) else { return }
        // Per Kalendertag vergleichen (wie überall sonst), damit ein Eintrag des Stichtags
        // mit verschobenem Zeitstempel (Zeitzonenwechsel) nicht als „alt" gelöscht wird.
        guard let dayBeforeCutoff = calendar.date(byAdding: .day, value: -1, to: cutoff) else { return }
        let anchor = latestEntry(onOrBefore: dayBeforeCutoff, calendar: calendar)
        days.removeAll { calendar.startOfDay(for: $0.day) < cutoff }
        // Ein abgeschaltetes Ziel (0/0) als Anker wäre gleichbedeutend mit „kein Eintrag".
        // Nur wenn der Stichtag selbst keinen Eintrag hat – ein echter Eintrag dort geht vor.
        if var anchor, anchor.dailyTarget > 0 || anchor.weeklyTarget > 0,
           !days.contains(where: { calendar.isDate($0.day, inSameDayAs: cutoff) }) {
            anchor.day = cutoff
            days.append(anchor)
        }
    }
}

/// Rein abgeleitete Ziel-Statistik: kombiniert die Tages-Aktivität ([[WeeklyReviewStore]])
/// mit der Ziel-Historie (`GoalHistory`) zu den Kennzahlen für den Ziel-Statistik-Screen
/// (Kalender-Färbung, Ziel-Streak, Erfüllungsquote, Wochen-Stern). Testbar durch injizierte
/// Daten; für die App via `GoalStats.current()` aus den Stores geladen.
struct GoalStats {
    let activity: WeeklyActivity
    let history: GoalHistory
    /// Aktuell eingestellte Metrik – nur noch Anzeige-Rückfall für Tage ohne geltenden
    /// Ziel-Snapshot (an denen ohnehin kein Ziel gewertet wird).
    let currentMetric: GoalMetric
    let calendar: Calendar

    /// Ziel-Historie nach Tag aufsteigend sortiert, je `startOfDay` höchstens ein Eintrag.
    /// Grundlage für den „jüngster Eintrag am oder vor dem Tag"-Lookup per Binärsuche
    /// (O(log n) statt eines linearen Scans pro Tag in den Tages-Schleifen).
    private let sortedEntries: [GoalHistory.Entry]
    /// Vorberechneter Tages-Index der Aktivität (`startOfDay → Tageswerte`).
    private let totalsByDay: [Date: (practiced: Int, learned: Int)]

    /// Erreichungs-Status eines Kalendertags gegen sein Tagesziel.
    enum DayStatus {
        case reached // Tageswert ≥ Tagesziel
        case partial // Aktivität vorhanden, aber Ziel nicht erreicht
        case missed // kein/zu wenig – Ziel galt, wurde aber verfehlt
        case noGoal // an dem Tag war kein Tagesziel gesetzt
        case upcoming // Tag liegt in der Zukunft
    }

    init(activity: WeeklyActivity, history: GoalHistory,
         currentMetric: GoalMetric, calendar: Calendar = .current) {
        self.activity = activity
        self.history = history
        self.currentMetric = currentMetric
        self.calendar = calendar

        // `recordingSnapshot` ist idempotent pro Kalendertag, es gibt also je `startOfDay`
        // höchstens einen Eintrag. Bei doch kollidierenden Tagen (Altdaten, z.B. nach einem
        // Zeitzonenwechsel) gewinnt der zuletzt angehängte, also neueste Stand – weil
        // Einträge weitergelten, würde ein veralteter Wert sonst alle Folgetage prägen.
        var byDay: [Date: GoalHistory.Entry] = [:]
        for entry in history.days {
            let day = calendar.startOfDay(for: entry.day)
            var normalized = entry
            normalized.day = day
            byDay[day] = normalized
        }
        sortedEntries = byDay.values.sorted { $0.day < $1.day }
        totalsByDay = Dictionary(
            activity.days.map {
                (calendar.startOfDay(for: $0.day), ($0.practicedIDs.count, $0.newlyLearned))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Ältester Tag mit aktivem Ziel-Snapshot (Tages- oder Wochenziel > 0) – vorher galt
    /// nie ein Ziel. Untergrenze für den Ziel-Kalender. Reine Abschalt-Einträge (0/0)
    /// zählen nicht. `nil`, wenn nie ein Ziel aktiv war.
    var firstTrackedDay: Date? {
        sortedEntries.first { $0.dailyTarget > 0 || $0.weeklyTarget > 0 }?.day
    }

    // MARK: - Tageswerte

    /// Jüngster Ziel-Snapshot mit `day < bound` (Binärsuche), oder `nil`.
    private func latestEntry(before bound: Date) -> GoalHistory.Entry? {
        var low = 0
        var high = sortedEntries.count
        while low < high {
            let mid = (low + high) / 2
            if sortedEntries[mid].day < bound { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? sortedEntries[low - 1] : nil
    }

    /// Der an dem Tag geltende Ziel-Snapshot: jüngster Eintrag am oder vor dem Tag. Ein
    /// Ziel gilt ab seinem Tag bis zur nächsten Änderung; vor dem ersten Eintrag `nil`
    /// (es galt noch kein Ziel – #198).
    private func entry(on day: Date) -> GoalHistory.Entry? {
        let start = calendar.startOfDay(for: day)
        guard let next = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return latestEntry(before: next)
    }

    /// Tageswerte eines Tages aus dem vorberechneten Index (O(1)). `0/0`, wenn für den
    /// Tag kein Eintrag existiert.
    private func dayTotals(on day: Date) -> (practiced: Int, learned: Int) {
        totalsByDay[calendar.startOfDay(for: day)] ?? (0, 0)
    }

    /// An dem Tag geltendes Tagesziel; `0`, wenn an dem Tag (noch) kein Ziel galt. Kein
    /// Rückfall auf das aktuelle Ziel – sonst würde die Vergangenheit rückwirkend gegen
    /// ein später gesetztes Ziel gewertet (#198).
    func dailyTarget(on day: Date) -> Int {
        entry(on: day)?.dailyTarget ?? 0
    }

    /// An dem Tag geltende Metrik (geübte vs. neu gelernte Wörter).
    func metric(on day: Date) -> GoalMetric {
        guard let raw = entry(on: day)?.metricRaw,
              let metric = GoalMetric(rawValue: raw) else { return currentMetric }
        return metric
    }

    /// Erreichter Tageswert gemäß der an dem Tag geltenden Metrik.
    func value(on day: Date) -> Int {
        let totals = dayTotals(on: day)
        return metric(on: day) == .practiced ? totals.practiced : totals.learned
    }

    /// Erreichungs-Status eines Tages relativ zu `today`.
    func status(on day: Date, asOf today: Date = .now) -> DayStatus {
        let d = calendar.startOfDay(for: day)
        let start = calendar.startOfDay(for: today)
        if d > start { return .upcoming }
        let target = dailyTarget(on: d)
        guard target > 0 else { return .noGoal }
        let value = value(on: d)
        if value >= target { return .reached }
        return value > 0 ? .partial : .missed
    }

    private func isReached(on day: Date) -> Bool {
        let target = dailyTarget(on: day)
        return target > 0 && value(on: day) >= target
    }

    // MARK: - Ziel-Streak

    /// Tage in Folge mit erreichtem Tagesziel, gezählt ab `today` rückwärts. Der heutige
    /// Tag darf noch „offen" sein: ist er (noch) nicht erreicht, beginnt die Zählung bei
    /// gestern – analog zum Lern-Streak.
    func goalStreak(asOf today: Date = .now) -> Int {
        var day = calendar.startOfDay(for: today)
        if !isReached(on: day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var streak = 0
        while isReached(on: day) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return streak
    }

    /// Längste je erreichte Tages-Ziel-Serie im aufgezeichneten Fenster.
    func bestGoalStreak(asOf today: Date = .now) -> Int {
        let end = calendar.startOfDay(for: today)
        // Frühester relevanter Tag: der älteste mit Aktivität oder Ziel-Snapshot.
        let earliest = (activity.days.map(\.day) + history.days.map(\.day)).min()
        guard let start = earliest.map({ calendar.startOfDay(for: $0) }) else { return 0 }
        var best = 0
        var run = 0
        var day = start
        while day <= end {
            if isReached(on: day) {
                run += 1
                best = max(best, run)
            } else {
                run = 0
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return best
    }

    // MARK: - Erfüllungsquote

    /// Anteil der Tage mit gesetztem Tagesziel im Monat von `date`, an denen es erreicht
    /// wurde (`0…1`). `nil`, wenn es im betrachteten Zeitraum keinen Tag mit Ziel gab.
    /// Zukünftige Tage bleiben unberücksichtigt; der heutige Tag zählt erst mit, sobald
    /// sein Ziel erreicht ist (solange „offen" weder Treffer noch Fehlschlag).
    func completionRate(inMonthOf date: Date, asOf today: Date = .now) -> Double? {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
        let end = calendar.startOfDay(for: today)
        var withGoal = 0
        var reached = 0
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            if day > end { break }
            if dailyTarget(on: day) > 0 {
                let reachedDay = isReached(on: day)
                // Der heutige Tag darf noch „offen" sein (analog zum Ziel-Streak): ein
                // noch nicht erreichtes Ziel zählt heute weder als Treffer noch als
                // Fehlschlag – sonst bräche die Monatsquote jeden Morgen ein.
                if day != end || reachedDay {
                    withGoal += 1
                    if reachedDay { reached += 1 }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return withGoal == 0 ? nil : Double(reached) / Double(withGoal)
    }

    // MARK: - Wochenziel

    /// Für die Woche ab `weekStart` maßgeblicher Snapshot: unter dem zu Wochenbeginn
    /// geltenden Eintrag (ggf. aus einer Vorwoche) und allen Einträgen der Woche der jüngste
    /// mit aktivem Wochenziel. Ein gesenktes oder erhöhtes Ziel gilt so für die ganze Woche
    /// (wie auf Home), ein späteres Abschalten nimmt einer bereits erreichten Woche den
    /// Stern aber nicht rückwirkend weg – es wirkt erst ab der Folgewoche (bewusst auch
    /// dann, wenn am Wochenanfang abgeschaltet wird; ein Stern ist nur Lob, keine Wertung
    /// gegen den Nutzer). `nil`, wenn in
    /// der Woche nie ein Wochenziel galt.
    private func weekEntry(weekStarting weekStart: Date) -> GoalHistory.Entry? {
        let start = calendar.startOfDay(for: weekStart)
        guard let weekEnd = calendar.date(byAdding: .day, value: 7, to: start) else { return nil }
        let inWeek = sortedEntries.filter { $0.day >= start && $0.day < weekEnd }
        let candidates = [latestEntry(before: start)].compactMap { $0 } + inWeek
        return candidates.last { $0.weeklyTarget > 0 }
    }

    /// An der Woche ab `weekStart` geltendes Wochenziel; `0` ohne geltendes Ziel.
    func weeklyTarget(forWeekStarting weekStart: Date) -> Int {
        weekEntry(weekStarting: weekStart)?.weeklyTarget ?? 0
    }

    /// An der Woche ab `weekStart` geltende Metrik.
    func metric(forWeekStarting weekStart: Date) -> GoalMetric {
        guard let raw = weekEntry(weekStarting: weekStart)?.metricRaw,
              let metric = GoalMetric(rawValue: raw) else { return currentMetric }
        return metric
    }

    /// Wurde das Wochenziel der Kalenderwoche ab `weekStart` erreicht? `false`, wenn kein
    /// Wochenziel galt. Nutzt dieselbe Wochen-Aggregation wie Home/Wochenziel.
    func weekReached(weekStarting weekStart: Date) -> Bool {
        let target = weeklyTarget(forWeekStarting: weekStart)
        guard target > 0 else { return false }
        let totals = activity.currentWeekTotals(asOf: weekStart, calendar: calendar)
        let value = metric(forWeekStarting: weekStart) == .practiced ? totals.practiced : totals.learned
        return value >= target
    }

    /// Anzahl der Kalenderwochen (der letzten `weeks`, aktuelle inklusive), in denen das
    /// jeweilige Wochenziel erreicht wurde.
    func weeklyGoalsReachedCount(weeks: Int, asOf today: Date = .now) -> Int {
        guard weeks > 0 else { return 0 }
        let currentWeekStart = calendar.startOfWeek(for: today)
        return (0 ..< weeks).reduce(into: 0) { count, offset in
            guard let start = calendar.date(byAdding: .day, value: -7 * offset, to: currentWeekStart) else { return }
            if weekReached(weekStarting: start) { count += 1 }
        }
    }
}

extension GoalStats {
    /// Baut die Ziel-Statistik aus den persistierten Stores – die Bezugsquelle für den
    /// Statistik-Screen. Rein lesend; den heutigen Snapshot schreibt der Aufrufer vorher
    /// (`GoalHistoryStore.snapshotToday`, z.B. in `GoalStatsView.onAppear`).
    static func current(calendar: Calendar = .current) -> GoalStats {
        let d = AppGroup.defaults
        let metric = GoalMetric(rawValue: d.string(forKey: GoalKeys.metric) ?? "") ?? .practiced
        return GoalStats(
            activity: WeeklyReviewStore.loadActivity(),
            history: GoalHistoryStore.history(),
            currentMetric: metric,
            calendar: calendar
        )
    }
}

/// Persistiert die Ziel-Historie im geteilten App-Group-`UserDefaults` (JSON), analog zu
/// [[WeeklyReviewStore]]. Kein SwiftData nötig – die Snapshots leben, wie Streak/Aktivität,
/// in den Defaults.
enum GoalHistoryStore {
    private static var d: UserDefaults { AppGroup.defaults }

    /// Schreibt den heute geltenden Ziel-Snapshot aus den aktuellen `GoalKeys`-Werten.
    /// Beim App-Start/Home-Erscheinen sowie nach jeder Ziel-Änderung aufrufen. Schreibt
    /// nur, wenn sich der Tageseintrag tatsächlich ändert.
    static func snapshotToday(on date: Date = .now, calendar: Calendar = .current) {
        let metric = GoalMetric(rawValue: d.string(forKey: GoalKeys.metric) ?? "") ?? .practiced
        let daily = d.integer(forKey: GoalKeys.daily)
        let weekly = d.integer(forKey: GoalKeys.weekly)
        let current = load()
        var updated = current
        if !d.bool(forKey: GoalHistoryKeys.switchOffMigrated) {
            updated = updated.closingLegacySwitchOff(dailyTarget: daily, weeklyTarget: weekly,
                                                     on: date, calendar: calendar)
            // Flag nur setzen, wenn die Historie wirklich gelesen wurde – liefert ein nicht
            // decodierbarer Blob eine leere Historie, soll die Bereinigung später nachholen.
            if d.object(forKey: GoalHistoryKeys.log) == nil || !current.days.isEmpty {
                d.set(true, forKey: GoalHistoryKeys.switchOffMigrated)
            }
        }
        updated = updated.recordingSnapshot(dailyTarget: daily, weeklyTarget: weekly,
                                            metric: metric, on: date, calendar: calendar)
        if updated != current { save(updated) }
    }

    /// Lädt die aufgezeichnete Ziel-Historie (leer, falls noch keine existiert).
    static func history() -> GoalHistory { load() }

    // MARK: - Laden / Speichern

    private static func load() -> GoalHistory {
        // Bei korruptem Blob den Rohwert sichern, statt ihn beim nächsten save() zu verlieren.
        d.decodeJSONOrPreserve(GoalHistory.self, forKey: GoalHistoryKeys.log) ?? GoalHistory()
    }

    private static func save(_ history: GoalHistory) {
        d.saveJSON(history, forKey: GoalHistoryKeys.log)
    }
}
