import Foundation

/// Zeitzonenneutraler Kalendertag (Jahr/Monat/Tag).
///
/// Ein als absoluter Zeitpunkt gespeicherter Tagesanfang („Mitternacht in Berlin")
/// rutscht nach einem Zeitzonenwechsel nach Westen auf den Vorabend (#190). Ein
/// `CalendarDay` merkt sich dagegen nur *welcher* Tag es war – Tagesabstände werden
/// in einem festen UTC-Kalender gerechnet und hängen damit nicht von der aktuellen
/// Zeitzone ab. Persistiert wird er als `yyyy-MM-dd`-String (`key`).
struct CalendarDay: Hashable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Der Kalendertag, in den `date` in der Zeitzone des übergebenen Kalenders fällt.
    /// Jahr/Monat/Tag sind immer gregorianisch – auch wenn das Gerät z. B. den
    /// buddhistischen, japanischen oder islamischen Kalender nutzt –, damit Key und
    /// Tagesarithmetik zueinander passen.
    init(_ date: Date, calendar: Calendar) {
        let c = Self.gregorian(in: calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Migration alter Werte: Früher wurde der Tagesanfang als absoluter Zeitpunkt
    /// (`timeIntervalSince1970`) in der Zone gespeichert, in der geübt wurde. Der Wert
    /// ist also immer eine lokale Mitternacht – auf die *nächstgelegene* Mitternacht im
    /// aktuellen Kalender gerundet, ergibt das den gemeinten Tag, solange sich die
    /// Zeitzone seitdem um weniger als 12 Stunden verschoben hat. Bei größeren Sprüngen
    /// (z. B. Tokyo → Hawaii) ist die Speicherzone nicht mehr rekonstruierbar.
    /// Streak (#190): Die Migration läuft beim ersten Start nach dem Update, also fast immer
    /// in derselben Zone, in der zuletzt geübt wurde. Wochen-Log und Ziel-Historie (#199):
    /// Alt-Einträge werden bei jedem Laden neu gerundet, bis der Log das nächste Mal regulär
    /// gespeichert wird (Laden schreibt dort nie, siehe `DayLogCoding`). Bekanntes Restrisiko:
    /// Ein Sprung von ≥ 12 Stunden zwischen Update und erstem Speichern verschiebt diese
    /// Alt-Tage um einen Tag.
    init(legacyTimestamp: Double, calendar: Calendar) {
        self.init(Date(timeIntervalSince1970: legacyTimestamp + 12 * 3600), calendar: calendar)
    }

    /// Fester Rechenkalender (gregorianisch, UTC) für Tagesarithmetik.
    private static let utc = gregorian(in: TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current)

    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    private var components: DateComponents {
        DateComponents(year: year, month: month, day: day)
    }

    /// Mitternacht dieses Tages in UTC – nur für die interne Arithmetik.
    private var utcStart: Date {
        Self.utc.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    /// Tagesanfang dieses Kalendertags in der Zeitzone des übergebenen Kalenders (für die Anzeige).
    func start(in calendar: Calendar) -> Date {
        let local = Self.gregorian(in: calendar.timeZone)
        return local.date(from: components).map { local.startOfDay(for: $0) } ?? utcStart
    }

    /// Anzahl Kalendertage von `self` bis `other` (negativ, wenn `other` davor liegt).
    func days(to other: CalendarDay) -> Int {
        Self.utc.dateComponents([.day], from: utcStart, to: other.utcStart).day ?? 0
    }

    /// Der Kalendertag `days` Tage später (bzw. früher bei negativem Wert).
    func adding(days: Int) -> CalendarDay {
        let date = Self.utc.date(byAdding: .day, value: days, to: utcStart) ?? utcStart
        return CalendarDay(date, calendar: Self.utc)
    }

    // MARK: - Persistenz

    /// Maschinen-Schlüssel `yyyy-MM-dd`.
    var key: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Parst einen `yyyy-MM-dd`-Schlüssel; `nil` bei ungültigem Format oder Datum.
    init?(key: String) {
        let pieces = key.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.map(\.count) == [4, 2, 2], pieces.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let parts = pieces.compactMap { Int($0) }
        guard parts.count == 3, (1 ... 12).contains(parts[1]), (1 ... 31).contains(parts[2]) else { return nil }
        let candidate = CalendarDay(year: parts[0], month: parts[1], day: parts[2])
        // Ungültige Tage wie 31.02. würden vom Kalender still auf den 03.03. verschoben.
        guard CalendarDay(candidate.utcStart, calendar: Self.utc) == candidate else { return nil }
        self = candidate
    }

    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}
