import Foundation

/// Gemeinsames Lesen/Schreiben der Tages-Logs (Wochen-Log, Ziel-Historie), die ihre
/// Tage als zeitzonenneutrale `CalendarDay`s führen (#199).
///
/// Format je Eintrag: `dayKey` (`yyyy-MM-dd`) ist maßgeblich. Zusätzlich wird das Alt-Feld
/// `day` (absoluter Tagesanfang als `Date`) mitgeschrieben, damit ältere Builds den Log
/// bei einem Downgrade weiter lesen können. Einträge ohne `dayKey` stammen von älteren
/// Builds; ihr `day` wird wie beim Streak (#190) auf die nächste lokale Mitternacht gerundet.
enum DayLogCoding {
    /// `userInfo`-Schlüssel für den Kalender, mit dem das Alt-Feld `day` gelesen bzw.
    /// geschrieben wird. Ohne Angabe gilt `.current`.
    static let legacyCalendarKey = CodingUserInfoKey(rawValue: "dayLog.legacyCalendar")!
    /// `userInfo`-Schlüssel für einen `Report`, der beim Decoding Auffälligkeiten sammelt.
    static let reportKey = CodingUserInfoKey(rawValue: "dayLog.report")!

    /// Sammelt beim Decoding, ob Alt-Einträge migriert oder kaputte Einträge übersprungen wurden.
    final class Report {
        var migratedLegacy = false
        var droppedEntries = 0
    }

    static func legacyCalendar(_ userInfo: [CodingUserInfoKey: Any]) -> Calendar {
        userInfo[legacyCalendarKey] as? Calendar ?? .current
    }

    static func report(_ userInfo: [CodingUserInfoKey: Any]) -> Report? {
        userInfo[reportKey] as? Report
    }

    /// Liest den Tag eines Eintrags: `dayKey`, sonst das gerundete Alt-Feld `day`.
    static func decodeDay<K: CodingKey>(from c: KeyedDecodingContainer<K>, dayKey: K, legacyKey: K,
                                        userInfo: [CodingUserInfoKey: Any]) throws -> CalendarDay {
        if let key = try c.decodeIfPresent(String.self, forKey: dayKey) {
            guard let parsed = CalendarDay(key: key) else {
                throw DecodingError.dataCorruptedError(forKey: dayKey, in: c, debugDescription: "Ungültiger Tag: \(key)")
            }
            return parsed
        }
        let legacy = try c.decode(Date.self, forKey: legacyKey)
        report(userInfo)?.migratedLegacy = true
        return CalendarDay(legacyTimestamp: legacy.timeIntervalSince1970, calendar: legacyCalendar(userInfo))
    }

    /// Schreibt `dayKey` und das Alt-Feld `day`.
    static func encodeDay<K: CodingKey>(_ day: CalendarDay, into c: inout KeyedEncodingContainer<K>,
                                        dayKey: K, legacyKey: K, userInfo: [CodingUserInfoKey: Any]) throws {
        try c.encode(day.key, forKey: dayKey)
        try c.encode(day.start(in: legacyCalendar(userInfo)), forKey: legacyKey)
    }

    /// Liest ein Array-Element, ohne bei einem kaputten Eintrag den ganzen Log zu verwerfen.
    /// Übersprungene Einträge werden im `Report` gezählt.
    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
            if value == nil { DayLogCoding.report(decoder.userInfo)?.droppedEntries += 1 }
        }
    }
}

extension UserDefaults {
    /// Lädt einen Tages-Log (siehe `DayLogCoding`).
    /// - Wurden kaputte Einträge übersprungen, wird der Rohwert als `.corrupt` gesichert
    ///   (wie bei einem ganz unlesbaren Blob), bevor ihn ein späteres Speichern überschreibt.
    /// - Wurden Alt-Einträge migriert, wird das Ergebnis sofort zurückgeschrieben. So wird
    ///   die ±12-h-Rundung genau einmal angewendet und hängt nicht von der Zeitzone
    ///   späterer Ladevorgänge ab.
    func loadDayLog<T: Codable>(_ type: T.Type, forKey key: String) -> T? {
        let report = DayLogCoding.Report()
        let decoder = JSONDecoder()
        decoder.userInfo[DayLogCoding.reportKey] = report
        guard let value = decodeJSONOrPreserve(type, forKey: key, decoder: decoder) else { return nil }
        if report.droppedEntries > 0, object(forKey: key + ".corrupt") == nil, let raw = data(forKey: key) {
            set(raw, forKey: key + ".corrupt")
        }
        if report.migratedLegacy { saveJSON(value, forKey: key) }
        return value
    }
}
