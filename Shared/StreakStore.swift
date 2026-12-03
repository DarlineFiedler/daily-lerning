import Foundation

enum StreakKeys {
    static let current = "streak.current"
    static let longest = "streak.longest"
    static let lastActiveDay = "streak.lastActiveDay" // letzter aktiver Kalendertag (`yyyy-MM-dd`)
    static let jokers = "streak.jokers" // aktuell verfügbare Streak-Freeze-Joker
    static let weekAnchor = "streak.weekAnchor" // Wochenbeginn, für den zuletzt Joker vergeben wurden
    static let jokerUses = "streak.jokerUses" // [String] per Joker gerettete Tage (`yyyy-MM-dd`)
    static let activeDays = "streak.activeDays" // [String] alle Tage mit Aktivität (Kalender)
    // Bis Build 79 lagen alle Tage als `Double` (absoluter Tagesanfang) unter denselben Keys;
    // `StreakStore` liest beide Formate und schreibt beim nächsten Speichern das neue (#190).
}

/// Reiner, testbarer Zustand der Tages-Streak inklusive Streak-Freeze-Jokern.
/// Enthält keine Persistenz – `StreakStore` lädt/speichert ihn.
///
/// Alle Tage sind zeitzonenneutrale `CalendarDay`s: Ein Zeitzonenwechsel verschiebt
/// damit weder den letzten aktiven Tag noch den Joker-Wochenanker (#190, #216).
struct StreakState: Equatable {
    var current: Int = 0
    var longest: Int = 0
    var lastActiveDay: CalendarDay?
    var jokers: Int = 0
    /// Erster Tag der Woche, für die zuletzt der Wochenjoker vergeben wurde.
    var weekAnchor: CalendarDay?
    /// Tage, die per Joker gerettet wurden (für die Einsatz-Historie).
    var jokerUses: [CalendarDay] = []
    /// Alle Tage mit mindestens einer Aktivität – für den Kalender.
    var activeDays: [CalendarDay] = []

    /// Aufbewahrungsfenster (Tage) für den Verlauf (`activeDays`, `jokerUses`).
    /// Groß genug für die Kalenderansicht, verhindert aber unbegrenztes Wachstum
    /// im geteilten `UserDefaults`.
    static let historyRetentionDays = 400

    /// Vergibt fällige Wochenjoker: 1 pro angebrochener Kalenderwoche seit
    /// `weekAnchor`, gedeckelt bei `max`. Idempotent innerhalb derselben Woche.
    /// Beim allerersten Aufruf gibt es sofort einen Startjoker.
    func grantingJokers(asOf date: Date, calendar: Calendar, max: Int) -> StreakState {
        var s = self
        let weekStart = CalendarDay(calendar.startOfWeek(for: date), calendar: calendar)
        guard let anchor = weekAnchor else {
            s.jokers = Swift.min(max, s.jokers + 1)
            s.weekAnchor = weekStart
            return s
        }
        // Anker im *aktuellen* Kalender auf seinen Wochenbeginn normalisieren und in ganzen
        // Kalendertagen rechnen – so zählt ein Zeitzonenwechsel keine Woche zu wenig (#216).
        let anchorWeek = CalendarDay(calendar.startOfWeek(for: anchor.start(in: calendar)), calendar: calendar)
        let weeks = anchorWeek.days(to: weekStart) / 7
        if weeks > 0 {
            s.jokers = Swift.min(max, s.jokers + weeks)
            s.weekAnchor = weekStart
        }
        return s
    }

    /// Verbucht Aktivität an `date`. Vergibt zuerst fällige Joker, überbrückt dann
    /// verpasste Tage mit vorhandenen Jokern (statt die Streak zu resetten). Reicht
    /// der Joker-Vorrat nicht, startet die Streak neu bei 1. Idempotent pro Tag.
    func registeringActivity(on date: Date, calendar: Calendar, maxJokers: Int) -> StreakState {
        var s = grantingJokers(asOf: date, calendar: calendar, max: maxJokers)
        let today = CalendarDay(date, calendar: calendar)
        s.pruneHistory(before: today)
        if !s.activeDays.contains(today) { s.activeDays.append(today) }

        guard let last = s.lastActiveDay else {
            s.current = 1
            s.lastActiveDay = today
            s.longest = Swift.max(s.longest, 1)
            return s
        }

        let gap = last.days(to: today)

        if gap <= 0 {
            // Selber Tag (oder Uhr zurückgestellt) → keine Änderung an der Streak.
            s.current = Swift.max(s.current, 1)
            return s
        }

        if gap == 1 {
            s.current += 1
        } else {
            let missed = gap - 1
            if s.jokers >= missed {
                s.jokers -= missed
                for offset in 1 ... missed {
                    s.jokerUses.append(last.adding(days: offset))
                }
                s.current += 1
            } else {
                s.current = 1
            }
        }

        s.lastActiveDay = today
        s.longest = Swift.max(s.longest, s.current)
        return s
    }

    /// Sichtbarer Streak: der aktuelle Wert, solange er lebt (heute/gestern aktiv)
    /// oder die entstandene Lücke noch mit vorhandenen Jokern rettbar ist; sonst 0.
    func displayStreak(asOf date: Date, calendar: Calendar, maxJokers: Int) -> Int {
        let s = grantingJokers(asOf: date, calendar: calendar, max: maxJokers)
        guard let last = s.lastActiveDay else { return 0 }
        let gap = last.days(to: CalendarDay(date, calendar: calendar))
        if gap <= 1 { return s.current } // heute oder gestern aktiv
        let missed = gap - 1
        return s.jokers >= missed ? s.current : 0
    }

    /// Entfernt Verlaufseinträge, die älter als `historyRetentionDays` sind.
    private mutating func pruneHistory(before today: CalendarDay) {
        let cutoff = today.adding(days: -Self.historyRetentionDays)
        activeDays.removeAll { $0 < cutoff }
        jokerUses.removeAll { $0 < cutoff }
    }
}

/// Tages-Streak (aufeinanderfolgende Kalendertage mit mindestens einer geübten
/// Vokabel) mit Streak-Freeze-Jokern. Persistiert im geteilten App-Group-
/// `UserDefaults`, analog zu `WidgetSettingsStore`.
enum StreakStore {
    private static var d: UserDefaults { AppGroup.defaults }

    /// Obergrenze für ansammelbare Joker – verhindert unbegrenztes Horten.
    static let maxJokers = 3

    // MARK: - Persistierter Zustand (lesend)

    static var current: Int { d.integer(forKey: StreakKeys.current) }
    static var longest: Int { d.integer(forKey: StreakKeys.longest) }

    /// Tagesanfang (aktuelle Zeitzone) des zuletzt aktiven Tages, oder `nil` wenn noch nie aktiv.
    static var lastActiveDay: Date? { day(forKey: StreakKeys.lastActiveDay)?.start(in: .current) }

    /// Tage, die per Joker gerettet wurden (neueste zuletzt), für die Historie –
    /// als Tagesanfang in der aktuellen Zeitzone.
    static var jokerUses: [Date] {
        days(forKey: StreakKeys.jokerUses).map { $0.start(in: .current) }
    }

    /// Alle Tage mit Aktivität – für die Kalenderansicht (Tagesanfang, aktuelle Zeitzone).
    static var activeDays: [Date] {
        days(forKey: StreakKeys.activeDays).map { $0.start(in: .current) }
    }

    // MARK: - Öffentliche API

    /// Verbucht Aktivität für „heute". Idempotent pro Kalendertag. Verpasste Tage
    /// werden – soweit Joker vorhanden – automatisch überbrückt.
    /// - Returns: der aktuelle Streak nach dem Update.
    @discardableResult
    static func registerActivity(on date: Date = .now, calendar: Calendar = .current) -> Int {
        let s = load(calendar: calendar).registeringActivity(on: date, calendar: calendar, maxJokers: maxJokers)
        save(s)
        return s.current
    }

    /// Vergibt fällige Wochenjoker und persistiert sie. Beim App-Start bzw. beim
    /// Anzeigen des Home-Screens aufrufen, damit der Joker-Stand aktuell ist.
    static func settle(on date: Date = .now, calendar: Calendar = .current) {
        let state = load(calendar: calendar)
        let granted = state.grantingJokers(asOf: date, calendar: calendar, max: maxJokers)
        if granted != state { save(granted) } // nur schreiben, wenn sich etwas ändert
    }

    /// Aktueller Streak, aber 0, wenn abgelaufen und nicht mehr per Joker rettbar.
    static func displayStreak(asOf date: Date = .now, calendar: Calendar = .current) -> Int {
        // Reiner Lese-Pfad: ohne die Verlaufs-Arrays laden (kein `save()`).
        loadLight(calendar: calendar).displayStreak(asOf: date, calendar: calendar, maxJokers: maxJokers)
    }

    /// Aktuell verfügbare Joker, inklusive noch nicht persistierter Wochenvergabe.
    static func availableJokers(asOf date: Date = .now, calendar: Calendar = .current) -> Int {
        // Reiner Lese-Pfad: ohne die Verlaufs-Arrays laden (kein `save()`).
        loadLight(calendar: calendar).grantingJokers(asOf: date, calendar: calendar, max: maxJokers).jokers
    }

    // MARK: - Laden / Speichern

    private static func load(calendar: Calendar) -> StreakState {
        var s = loadLight(calendar: calendar)
        s.jokerUses = days(forKey: StreakKeys.jokerUses, calendar: calendar)
        s.activeDays = days(forKey: StreakKeys.activeDays, calendar: calendar)
        return s
    }

    /// Wie `load()`, aber OHNE die (bis zu `historyRetentionDays` langen) Verlaufs-Arrays
    /// `jokerUses`/`activeDays`. Nur für reine Lese-Pfade (`displayStreak`/`availableJokers`),
    /// die die Arrays nicht brauchen – NIEMALS als Basis für ein `save()`, sonst würde der
    /// gesamte Verlauf mit leeren Arrays überschrieben.
    private static func loadLight(calendar: Calendar) -> StreakState {
        StreakState(
            current: current,
            longest: longest,
            lastActiveDay: day(forKey: StreakKeys.lastActiveDay, calendar: calendar),
            jokers: d.integer(forKey: StreakKeys.jokers),
            weekAnchor: day(forKey: StreakKeys.weekAnchor, calendar: calendar)
        )
    }

    private static func save(_ s: StreakState) {
        d.set(s.current, forKey: StreakKeys.current)
        d.set(s.longest, forKey: StreakKeys.longest)
        d.set(s.jokers, forKey: StreakKeys.jokers)
        setDay(s.lastActiveDay, forKey: StreakKeys.lastActiveDay)
        setDay(s.weekAnchor, forKey: StreakKeys.weekAnchor)
        d.set(s.jokerUses.map(\.key), forKey: StreakKeys.jokerUses)
        d.set(s.activeDays.map(\.key), forKey: StreakKeys.activeDays)
    }

    /// Liest einen Tag – neues Format (`yyyy-MM-dd`) oder Legacy-`Double` (absoluter
    /// Tagesanfang bis Build 79), der in den Kalendertag migriert wird.
    private static func day(forKey key: String, calendar: Calendar = .current) -> CalendarDay? {
        switch d.object(forKey: key) {
        case let string as String:
            return CalendarDay(key: string)
        case let number as NSNumber where number.doubleValue != 0:
            return CalendarDay(legacyTimestamp: number.doubleValue, calendar: calendar)
        default:
            return nil
        }
    }

    /// Liest eine Tagesliste in beiden Formaten (siehe `day(forKey:)`). Dedupliziert, weil
    /// im alten Format derselbe Kalendertag nach einem Zonenwechsel am selben Tag als zwei
    /// verschiedene Zeitstempel gespeichert sein kann.
    private static func days(forKey key: String, calendar: Calendar = .current) -> [CalendarDay] {
        var seen = Set<CalendarDay>()
        return (d.array(forKey: key) ?? []).compactMap { value -> CalendarDay? in
            switch value {
            case let string as String: CalendarDay(key: string)
            case let number as NSNumber: CalendarDay(legacyTimestamp: number.doubleValue, calendar: calendar)
            default: nil
            }
        }
        .filter { seen.insert($0).inserted }
    }

    private static func setDay(_ value: CalendarDay?, forKey key: String) {
        if let value {
            d.set(value.key, forKey: key)
        } else {
            d.removeObject(forKey: key)
        }
    }
}

extension Calendar {
    /// Start der Kalenderwoche, die `date` enthält (respektiert `firstWeekday`).
    func startOfWeek(for date: Date) -> Date {
        dateInterval(of: .weekOfYear, for: date)?.start ?? startOfDay(for: date)
    }
}
