import Foundation

/// Liest eine vom Nutzer gewählte CSV/TXT-Datei für den Vokabel-Import ein – mit Obergrenzen
/// für Dateigröße und Zeilenzahl (Issue #209). Der Inhalt landet bewusst **nicht** im
/// `TextEditor` des Import-Sheets (ein 16-MB-Text friert ihn ein), sondern nur als geparste
/// Zeilen. Läuft synchron und ist für einen Hintergrund-Task gedacht.
enum VocabImportFile {

    /// Obergrenze für importierte CSV/TXT-Dateien. Deutlich kleiner als das Backup-Limit
    /// (eine Wortliste ist nie hunderte MB groß) – verhindert, dass eine versehentlich/absichtlich
    /// riesige fremde Datei komplett in den Speicher gelesen und geparst wird (OOM-Schutz).
    static let maxFileBytes = 16 * 1024 * 1024

    /// Höchstzahl an Vokabeln pro Import. Die Zeilen werden synchron im Main-Context eingefügt;
    /// ohne Grenze führen hunderttausende Inserts zu Watchdog-Kill/Speicherdruck. Eine echte
    /// Wortliste (komplette TOPIK-Liste ≈ 6.000 Wörter) bleibt deutlich darunter.
    static let maxRows = 10_000

    enum LoadError: Error, Equatable {
        /// Datei größer als `maxFileBytes`.
        case tooLarge
        /// Datei nicht lesbar oder kein gültiges UTF-8.
        case unreadable
        /// Mehr als `maxRows` Vokabeln erkannt.
        case tooManyRows
    }

    /// Überschreitet `count` Vokabeln die Import-Obergrenze?
    static func exceedsRowLimit(_ count: Int) -> Bool {
        count > maxRows
    }

    /// Liest und parst die Datei. Die Größe wird **vor** dem Einlesen geprüft (zwei Quellen,
    /// da manche Provider `.fileSizeKey` nicht liefern) und nach dem Einlesen nochmals anhand
    /// der tatsächlichen Bytes – so greift das Limit auch, wenn keine Größe bekannt war.
    static func load(from url: URL) throws -> [VocabCSV.Row] {
        let sizeViaURL = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let sizeViaFM = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
        if let size = sizeViaURL ?? sizeViaFM, size > maxFileBytes { throw LoadError.tooLarge }

        guard let data = try? Data(contentsOf: url) else { throw LoadError.unreadable }
        guard data.count <= maxFileBytes else { throw LoadError.tooLarge }
        guard var text = String(data: data, encoding: .utf8) else { throw LoadError.unreadable }
        // Byte-Order-Mark (Excel „CSV UTF-8“) entfernen – sonst wird die Kopfzeile nicht
        // erkannt bzw. das erste Wort beginnt mit U+FEFF.
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        let rows = VocabCSV.parse(text)
        guard !exceedsRowLimit(rows.count) else { throw LoadError.tooManyRows }
        return rows
    }
}
