import Foundation

/// Gemeinsames Lesen/Schreiben der Tages-Logs (Wochen-Log, Ziel-Historie), die ihre
/// Tage als zeitzonenneutrale `CalendarDay`s führen (#199).
///
/// Format je Eintrag: `dayKey` (`yyyy-MM-dd`) ist maßgeblich. Zusätzlich wird das Alt-Feld
/// `day` (absoluter Tagesanfang als `Date`) mitgeschrieben, damit ältere Builds den Log
/// bei einem Downgrade weiter lesen können. Einträge ohne (lesbaren) `dayKey` stammen von
/// älteren Builds; ihr `day` wird wie beim Streak (#190) auf die nächste lokale Mitternacht
/// gerundet. Gespeichert wird das neue Format erst beim nächsten regulären Schreiben
/// (load → ändern → save) – ein Laden schreibt nie, weil der Log mehrere Schreiber hat
/// (App, Widget-Reconciler) und ein Zurückschreiben aus einem Lesepfad deren frische
/// Buchungen überschreiben könnte (#175).
enum DayLogCoding {
    /// `userInfo`-Schlüssel für den Kalender, mit dem das Alt-Feld `day` gelesen bzw.
    /// geschrieben wird. Ohne Angabe gilt `.current`.
    static let legacyCalendarKey = CodingUserInfoKey(rawValue: "dayLog.legacyCalendar")!
    /// `userInfo`-Schlüssel für einen `Report`, der beim Decoding Auffälligkeiten sammelt.
    static let reportKey = CodingUserInfoKey(rawValue: "dayLog.report")!

    /// Sammelt beim Decoding, wie viele kaputte Einträge übersprungen wurden.
    final class Report {
        var droppedEntries = 0
    }

    static func legacyCalendar(_ userInfo: [CodingUserInfoKey: Any]) -> Calendar {
        userInfo[legacyCalendarKey] as? Calendar ?? .current
    }

    static func report(_ userInfo: [CodingUserInfoKey: Any]) -> Report? {
        userInfo[reportKey] as? Report
    }

    /// Liest den Tag eines Eintrags: `dayKey`, sonst (fehlend oder unlesbar) das gerundete
    /// Alt-Feld `day`. Wirft nur, wenn beides nicht lesbar ist.
    static func decodeDay<K: CodingKey>(from c: KeyedDecodingContainer<K>, dayKey: K, legacyKey: K,
                                        userInfo: [CodingUserInfoKey: Any]) throws -> CalendarDay {
        if let key = try? c.decodeIfPresent(String.self, forKey: dayKey), let parsed = CalendarDay(key: key) {
            return parsed
        }
        let legacy = try c.decode(Date.self, forKey: legacyKey)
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
    /// Lädt einen Tages-Log (siehe `DayLogCoding`). Schreibt den Log selbst nie.
    ///
    /// Ist der ganze Blob unlesbar, sichert `decodeJSONOrPreserve` ihn als `.corrupt`. Wurden
    /// nur einzelne Einträge übersprungen, wird der Rohwert unter `.dropped` gesichert –
    /// getrennt von `.corrupt`, damit eine ältere Sicherung ihn nicht blockiert. Je Key
    /// gewinnt die erste Sicherung.
    ///
    /// Der `Report` braucht einen eigenen `JSONDecoder` je Aufruf (der geteilte
    /// `AppGroup.jsonDecoder` darf keinen veränderlichen `userInfo`-Zustand tragen). Das
    /// kostet eine kleine Allokation je Laden – gegenüber Lesen und JSON-Parsing des Blobs
    /// vernachlässigbar.
    func loadDayLog<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        let report = DayLogCoding.Report()
        let decoder = JSONDecoder()
        decoder.userInfo[DayLogCoding.reportKey] = report
        guard let value = decodeJSONOrPreserve(type, forKey: key, decoder: decoder) else { return nil }
        if report.droppedEntries > 0, object(forKey: key + ".dropped") == nil, let raw = data(forKey: key) {
            set(raw, forKey: key + ".dropped")
        }
        return value
    }
}
