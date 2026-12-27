import Foundation

enum GoalHistoryKeys {
    static let log = "goal.history" // JSON-kodierte GoalHistory
    /// Einmal-Flag: Altdaten-Bereinigung (`closingLegacySwitchOff`) erledigt (#198).
    static let switchOffMigrated = "goal.history.switchOffMigrated"
}

/// Persistenz-Keys eines `GoalHistory.Entry`. Auf Dateiebene statt verschachtelt, weil der
/// synthetisierte `GoalHistory.CodingKeys` sonst die Namenssuche gewinnt.
private enum GoalEntryKeys: String, CodingKey {
    case day, dayKey, dailyTarget, weeklyTarget, metricRaw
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
        var day: CalendarDay // gespeichert als `dayKey` plus Alt-Feld `day` (siehe `DayLogCoding`)
        var dailyTarget: Int // an dem Tag geltendes Tagesziel (0 = aus)
        var weeklyTarget: Int // an dem Tag geltendes Wochenziel (0 = aus)
        var metricRaw: String // GoalMetric.rawValue an dem Tag

        /// Galt an dem Tag ein Tages- oder Wochenziel?
        var isActive: Bool { dailyTarget > 0 || weeklyTarget > 0 }

        init(day: CalendarDay, dailyTarget: Int, weeklyTarget: Int, metricRaw: String) {
            self.day = day
            self.dailyTarget = dailyTarget
            self.weeklyTarget = weeklyTarget
            self.metricRaw = metricRaw
        }

        // Migrationssicher: fehlende Felder in Alt-Logs fallen auf neutrale Werte
        // zurück, statt die gesamte Historie beim Decodieren zu verwerfen.
        // Der Tag ist wie im Wochen-Log ein zeitzonenneutraler `CalendarDay` (#199).
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: GoalEntryKeys.self)
            day = try DayLogCoding.decodeDay(from: c, dayKey: .dayKey, legacyKey: .day, userInfo: decoder.userInfo)
            dailyTarget = try c.decodeIfPresent(Int.self, forKey: .dailyTarget) ?? 0
            weeklyTarget = try c.decodeIfPresent(Int.self, forKey: .weeklyTarget) ?? 0
            metricRaw = try c.decodeIfPresent(String.self, forKey: .metricRaw) ?? GoalMetric.practiced.rawValue
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: GoalEntryKeys.self)
            try DayLogCoding.encodeDay(day, into: &c, dayKey: .dayKey, legacyKey: .day, userInfo: encoder.userInfo)
            try c.encode(dailyTarget, forKey: .dailyTarget)
            try c.encode(weeklyTarget, forKey: .weeklyTarget)
            try c.encode(metricRaw, forKey: .metricRaw)
        }
    }

    var days: [Entry] = []

    init(days: [Entry] = []) {
        self.days = days
    }

    private enum HistoryKeys: String, CodingKey { case days }

    /// Unlesbare Einträge werden übersprungen (`GoalHistoryStore.load` sichert dann den
    /// Rohwert). Vor #199 konnte ein Zeitzonenwechsel zwei Snapshots für denselben
    /// Kalendertag erzeugen; nach der Migration fallen beide auf denselben Tag. Es gilt der
    /// zuletzt geschriebene – er spiegelt, wie bei `recordingSnapshot`, den Endstand des Tages.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: HistoryKeys.self)
        let decoded = try c.decode([DayLogCoding.Lossy<Entry>].self, forKey: .days).compactMap(\.value)
        var unique: [Entry] = []
        var indexByDay: [CalendarDay: Int] = [:]
        for entry in decoded {
            if let index = indexByDay[entry.day] {
                unique[index] = entry
            } else {
                indexByDay[entry.day] = unique.count
                unique.append(entry)
            }
        }
        days = unique
    }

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
        let day = CalendarDay(date, calendar: calendar)
        let existingIndex = copy.days.firstIndex { $0.day == day }
        let previousWasActive = copy.latestEntry(onOrBefore: day.adding(days: -1))?.isActive ?? false
        // Aufzeichnen, wenn ein Ziel aktiv ist, der Tag schon einen Eintrag hat (der dann
        // aktualisiert wird) oder ein zuvor aktives Ziel jetzt abgeschaltet wurde.
        if dailyTarget > 0 || weeklyTarget > 0 || existingIndex != nil || previousWasActive {
            let entry = Entry(day: day, dailyTarget: dailyTarget,
                              weeklyTarget: weeklyTarget, metricRaw: metric.rawValue)
            if let existingIndex {
                copy.days[existingIndex] = entry
            } else {
                copy.days.append(entry)
            }
        }
        copy.pruneHistory(before: date, calendar: calendar)
        return copy
    }

    /// Ziel-Snapshot eines Tages, oder `nil` wenn für den Tag keiner existiert.
    /// Bei doppelten Tagen gewinnt wie überall der zuletzt angehängte Eintrag.
    func entry(on date: Date, calendar: Calendar) -> Entry? {
        let day = CalendarDay(date, calendar: calendar)
        return days.last { $0.day == day }
    }

    /// Jüngster Eintrag am oder vor `day`, oder `nil`. Je Kalendertag gibt es höchstens
    /// einen Eintrag (`recordingSnapshot` ist idempotent, Alt-Duplikate führt das Laden
    /// zusammen); bei von Hand gebauten Duplikaten gewinnt der zuletzt angehängte.
    private func latestEntry(onOrBefore day: CalendarDay) -> Entry? {
        var result: Entry?
        for entry in days where entry.day <= day {
            if let current = result, entry.day < current.day { continue }
            result = entry
        }
        return result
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
        let today = CalendarDay(date, calendar: calendar)
        guard let last = latestEntry(onOrBefore: today), last.isActive else { return self }
        let offDay = last.day.adding(days: 1)
        guard offDay <= today else { return self }
        var copy = self
        copy.days.append(Entry(day: offDay, dailyTarget: 0, weeklyTarget: 0, metricRaw: last.metricRaw))
        return copy
    }

    /// Entfernt Einträge, die älter als `retentionDays` sind. Der jüngste Eintrag vor dem
    /// Stichtag bleibt als Anker erhalten und wird auf den Stichtag umdatiert (sofern dort
    /// kein Eintrag liegt) – sonst ginge ein seit über `retentionDays` unverändertes Ziel
    /// verloren, und alle Tage danach würden als „kein Ziel" gewertet.
    private mutating func pruneHistory(before date: Date, calendar: Calendar) {
        let cutoff = CalendarDay(date, calendar: calendar).adding(days: -Self.retentionDays)
        let anchor = latestEntry(onOrBefore: cutoff.adding(days: -1))
        days.removeAll { $0.day < cutoff }
        // Ein abgeschaltetes Ziel (0/0) als Anker wäre gleichbedeutend mit „kein Eintrag";
        // ein echter Eintrag am Stichtag geht vor.
        if var anchor, anchor.isActive, !days.contains(where: { $0.day == cutoff }) {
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

    /// Ziel-Historie nach Tag aufsteigend sortiert, je Kalendertag ein Eintrag. Grundlage
    /// für den „jüngster Eintrag am oder vor dem Tag"-Lookup per Binärsuche (O(log n)
    /// statt eines linearen Scans pro Tag in den Tages-Schleifen).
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

        // Beide Logs führen je `CalendarDay` höchstens einen Eintrag – `recordingSnapshot`/
        // `recording` sind idempotent pro Kalendertag, und beim Laden werden Alt-Duplikate
        // zusammengeführt (#199). Bei von Hand gebauten Duplikaten (Tests) gewinnt wie beim
        // Laden der zuletzt angehängte Eintrag.
        sortedEntries = Dictionary(history.days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
            .values.sorted { $0.day < $1.day }
        totalsByDay = Dictionary(
            activity.days.map {
                ($0.day.start(in: calendar), ($0.practicedIDs.count, $0.newlyLearned))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Ältester Tag mit aktivem Ziel-Snapshot (Tages- oder Wochenziel > 0) – vorher galt
    /// nie ein Ziel. Untergrenze für den Ziel-Kalender. Reine Abschalt-Einträge (0/0)
    /// zählen nicht. `nil`, wenn nie ein Ziel aktiv war.
    var firstTrackedDay: Date? {
        sortedEntries.first(where: \.isActive)?.day.start(in: calendar)
    }

    // MARK: - Tageswerte

    /// Jüngster Ziel-Snapshot mit `day < bound` (Binärsuche), oder `nil`.
    private func latestEntry(before bound: CalendarDay) -> GoalHistory.Entry? {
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
        latestEntry(before: CalendarDay(day, calendar: calendar).adding(days: 1))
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
        let activityDays = activity.days.map { $0.day.start(in: calendar) }
        let snapshotDays = history.days.map { $0.day.start(in: calendar) }
        let earliest = (activityDays + snapshotDays).min()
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
    /// gegen den Nutzer). `nil`, wenn in der Woche nie ein Wochenziel galt.
    private func weekEntry(weekStarting weekStart: Date) -> GoalHistory.Entry? {
        let start = CalendarDay(weekStart, calendar: calendar)
        let weekEnd = start.adding(days: 7)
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
        d.loadDayLog(GoalHistory.self, forKey: GoalHistoryKeys.log) ?? GoalHistory()
    }

    private static func save(_ history: GoalHistory) {
        d.saveJSON(history, forKey: GoalHistoryKeys.log)
    }
}
