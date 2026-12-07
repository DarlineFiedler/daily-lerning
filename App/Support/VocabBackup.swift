import Foundation
import OSLog
import SwiftData

/// Vollständige, verlustfreie Sicherung aller Gruppen und Vokabeln als JSON.
/// Anders als der CSV-Export (`VocabCSV`, nur Wort/Bedeutung/Beispiel) enthält
/// die Sicherung ALLE Modellfelder inkl. Lernstand, SRS-Fälligkeit, Widget-Flags,
/// Gruppenfarbe/-reihenfolge und stabiler `id`s. Wird sowohl fürs manuelle
/// Backup/Wiederherstellen (SettingsView) als auch für die einmalige
/// Store-Migration ([[StoreMigration]]) verwendet.
struct VocabBackup: Codable {
    /// Höchste Schema-Version, die dieser App-Build lesen kann. Eine neuere Datei
    /// (aus einer späteren App-Version) könnte Felder anders interpretieren – lieber
    /// sauber ablehnen als still unvollständig wiederherstellen.
    static let currentSchemaVersion = 1

    /// Plausible Obergrenzen für eine Sicherungsdatei. Wer so viele Wörter/Gruppen
    /// hat, hat mit hoher Wahrscheinlichkeit keine von dieser App erzeugte Datei
    /// gewählt – lieber sauber ablehnen als bei einer riesigen (evtl. fremden)
    /// Datei Speicherdruck erzeugen. Großzügig gewählt, damit echte Nutzer-Backups
    /// nie anschlagen.
    static let maxVocabCount = 100_000
    static let maxGroupCount = 10_000

    /// Obergrenze für die Dateigröße, geprüft BEVOR die Datei überhaupt in den
    /// Speicher geladen wird. Nur so lässt sich der eingangs beschriebene Speicherdruck
    /// wirklich vermeiden – die Zähler-Prüfung greift erst nach dem vollständigen
    /// Decode (also nach der Allokation). 128 MB liegt weit über einem echten Backup
    /// (100k Wörter ≈ einige zehn MB), fängt aber Multi-GB-Dateien früh ab.
    static let maxFileBytes = 128 * 1024 * 1024

    var schemaVersion: Int = currentSchemaVersion
    /// Bewusst optional: der Inline-Default greift nur beim Erzeugen, nicht beim Decode.
    /// Fehlt der Schlüssel (z.B. hand-editierte Datei), würde ein non-optionales Feld
    /// `keyNotFound` werfen (vgl. Issue #189). Wird nur informativ geschrieben, nie gelesen.
    var exportedAt: Date? = .now
    var groups: [GroupDTO]
    var vocabs: [VocabDTO]

    /// Fehler beim Lesen einer Sicherungsdatei.
    enum BackupError: Error {
        /// Datei stammt aus einer neueren App-Version (`found` > unterstützte Version).
        case unsupportedVersion(found: Int)
        /// Datei überschreitet die plausiblen Obergrenzen (`maxVocabCount`/`maxGroupCount`).
        case tooLarge(vocabs: Int, groups: Int)
        /// Datei ist bereits vor dem Laden zu groß (`bytes` > `maxFileBytes`).
        case fileTooLarge(bytes: Int)
    }

    struct GroupDTO: Codable {
        var id: UUID
        var name: String
        var colorHex: String
        var sortOrder: Int
        var createdAt: Date
        /// Archiviert-Zustand der Gruppe. Bewusst optional: ältere Sicherungen (vor #46/#60)
        /// haben diesen Schlüssel nicht, und das synthetisierte `Codable` ignoriert Inline-
        /// Defaults beim Decode (→ `keyNotFound`, Issue #189). Als Optional liest es einen
        /// fehlenden Schlüssel per `decodeIfPresent` als `nil`; `apply` macht daraus `false`.
        var isArchived: Bool?
    }

    struct VocabDTO: Codable {
        var id: UUID
        var word: String
        var meaning: String
        /// Zusätzliche, sprachgetaggte Bedeutungen (Sprachcode → Bedeutung, Issue #29).
        /// Bewusst optional: das synthetisierte `Codable` liest einen fehlenden Schlüssel
        /// (ältere Sicherung ohne dieses Feld) über `decodeIfPresent` als `nil` – ein
        /// non-optionaler Default würde beim Decode `keyNotFound` werfen. Beim Anwenden
        /// wird `nil` zu `[:]` (siehe `apply`); ist die Map leer, wird sie als `nil`
        /// gesichert, damit die Datei kompakt bleibt.
        var meaningsByLanguage: [String: String]?
        var example: String?
        /// Optionale Emoji-Merkhilfe. Fehlt der Schlüssel in einer älteren Sicherung,
        /// decodiert das synthetisierte `Codable` ihn als `nil` (kein Versionssprung nötig).
        var emoji: String?
        /// Optionale TOPIK-Einstufung (siehe [[TopikLevel]]). Fehlt der Schlüssel in einer
        /// älteren Sicherung, decodiert das synthetisierte `Codable` ihn als `nil`.
        var topikRaw: Int?
        var statusRaw: Int
        var successCounter: Int
        var includeInWidget: Bool
        var timesPracticed: Int
        /// Lebenszeit-Fehleranzahl (siehe [[Vocab]] `totalWrongCount`). Bewusst optional:
        /// ältere Sicherungen (vor #42) haben diesen Schlüssel nicht; ein non-optionaler
        /// Inline-Default würde beim Decode `keyNotFound` werfen (Issue #189). `apply` macht
        /// aus `nil` eine 0.
        var totalWrongCount: Int?
        /// War die letzte Antwort falsch? (siehe [[Vocab]], Basis für `isProblemWord`).
        /// Bewusst optional: ältere Sicherungen (vor #194) haben diesen Schlüssel nicht;
        /// `apply` macht aus `nil` ein `false`.
        var lastAnswerWasWrong: Bool?
        /// Hat das Wort schon einmal „gelernt" erreicht? (siehe [[Vocab]], verhindert
        /// doppelt gezählte Erstaufstiege). Bewusst optional (Issue #194); fehlt der
        /// Schlüssel, leitet `apply` den Wert aus dem aktuellen Status ab.
        var everReachedLearned: Bool?
        var lastPracticedAt: Date?
        var nextReviewAt: Date?
        var lastCountedAt: Date?
        var createdAt: Date
        var groupID: UUID? // Beziehung über stabile id, nicht Objektgraph
    }
}

extension VocabBackup {

    /// Snapshot aus den lebenden Modellen.
    init(from groups: [VocabGroup], vocabs: [Vocab]) {
        self.groups = groups.map {
            GroupDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex,
                     sortOrder: $0.sortOrder, createdAt: $0.createdAt,
                     isArchived: $0.isArchived)
        }
        self.vocabs = vocabs.map {
            VocabDTO(id: $0.id, word: $0.word, meaning: $0.meaning,
                     meaningsByLanguage: $0.meaningsByLanguage.isEmpty ? nil : $0.meaningsByLanguage,
                     example: $0.example,
                     emoji: $0.emoji, topikRaw: $0.topikRaw,
                     statusRaw: $0.statusRaw, successCounter: $0.successCounter,
                     includeInWidget: $0.includeInWidget, timesPracticed: $0.timesPracticed,
                     totalWrongCount: $0.totalWrongCount,
                     lastAnswerWasWrong: $0.lastAnswerWasWrong,
                     everReachedLearned: $0.everReachedLearned,
                     lastPracticedAt: $0.lastPracticedAt, nextReviewAt: $0.nextReviewAt,
                     lastCountedAt: $0.lastCountedAt,
                     createdAt: $0.createdAt, groupID: $0.group?.id)
        }
    }

    // MARK: - Kodierung

    /// ISO8601 mit Millisekunden, damit Zeitstempel (z.B. `nextReviewAt`) den
    /// Round-Trip verlustarm überstehen und die Datei trotzdem lesbar bleibt.
    private static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(iso8601.string(from: date))
        }
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }

    private static var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = iso8601.date(from: string) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Ungültiges ISO8601-Datum: \(string)")
            }
            return date
        }
        return dec
    }

    /// Nur das `schemaVersion`-Feld – erlaubt die Versionsprüfung, BEVOR der volle
    /// (u.a. datumsbehaftete) Decode läuft, der bei fremdem Format sonst mit einem
    /// missverständlichen Fehler abbräche.
    private struct VersionHeader: Codable { var schemaVersion: Int }

    static func decode(_ data: Data) throws -> VocabBackup {
        let header = try JSONDecoder().decode(VersionHeader.self, from: data)
        guard header.schemaVersion <= currentSchemaVersion else {
            throw BackupError.unsupportedVersion(found: header.schemaVersion)
        }
        let backup = try decoder.decode(VocabBackup.self, from: data)
        try validateSize(vocabs: backup.vocabs.count, groups: backup.groups.count)
        return backup
    }

    /// Wirft `BackupError.tooLarge`, wenn eine Sicherung mehr Wörter/Gruppen enthält,
    /// als plausibel ist. Als eigene Funktion, damit die Grenze ohne riesige Testdaten
    /// prüfbar bleibt.
    static func validateSize(vocabs: Int, groups: Int) throws {
        guard vocabs <= maxVocabCount, groups <= maxGroupCount else {
            throw BackupError.tooLarge(vocabs: vocabs, groups: groups)
        }
    }

    /// Wirft `BackupError.fileTooLarge`, wenn die Datei größer als `maxFileBytes` ist.
    /// Muss VOR dem Einlesen der Datei aufgerufen werden, damit eine riesige (evtl.
    /// fremde) Datei gar nicht erst komplett in den Speicher geladen wird.
    static func validateFileSize(_ bytes: Int) throws {
        guard bytes <= maxFileBytes else {
            throw BackupError.fileTooLarge(bytes: bytes)
        }
    }

    /// Dateiname-Präfix der Sicherungs-Dateien im Temp-Verzeichnis.
    private static let exportPrefix = "DailyHangul-Backup-"

    /// Schreibt die Sicherung als `.json`-Datei ins temporäre Verzeichnis und gibt
    /// die URL zurück (zum Teilen via Share-Sheet → in Dateien/iCloud Drive sichern).
    /// Ältere Sicherungen werden vorher entfernt, damit die vollständigen (unverschlüsselten)
    /// Datenexporte sich nicht im Temp-Verzeichnis ansammeln (analog [[VocabCSV]]).
    static func exportFile(groups: [VocabGroup], vocabs: [Vocab]) throws -> URL {
        let backup = VocabBackup(from: groups, vocabs: vocabs)
        let data = try encoder.encode(backup)

        let tmp = FileManager.default.temporaryDirectory
        cleanupOldExports(in: tmp)

        let stamp = DateStamp.fileStamp()

        let url = tmp.appendingPathComponent("\(exportPrefix)\(stamp).json")
        // `.completeFileProtection`: der vollständige Datenexport bleibt auf dem Gerät
        // nur bei entsperrtem Zustand lesbar (auf dem Simulator ein No-Op).
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Entfernt zuvor erzeugte Sicherungs-Dateien (`DailyHangul-Backup-*.json`). Läuft
    /// vor dem Schreiben der neuen Datei, berührt also nie die gerade geteilte Datei.
    private static func cleanupOldExports(in dir: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(exportPrefix)
            && file.pathExtension == "json" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Wiederherstellen / Migration

    /// Idempotenter, id-basierter Upsert in den Kontext: fehlende Objekte werden
    /// eingefügt. Mehrfaches Anwenden derselben Sicherung führt zum gleichen Zustand
    /// (keine Duplikate). Objekte, deren id nicht in der Sicherung vorkommt, bleiben
    /// unberührt – außer bei `deleteMissing` (Ersetzen, Issue #132).
    ///
    /// - Parameter overwriteExisting: Steuert, was mit bereits vorhandenen ids passiert.
    ///   `true` (manuelle Wiederherstellung) → vorhandene Objekte werden mit den Werten
    ///   aus der Datei überschrieben (der Nutzer hat die Datei bewusst gewählt).
    ///   `false` ([[StoreMigration]]) → lokal vorhandene Objekte bleiben unangetastet,
    ///   nur fehlende werden ergänzt. So gewinnt beim Rescue aus dem alten App-Group-
    ///   Store der aktuelle lokale Lernstand statt evtl. veralteter App-Group-Daten.
    /// - Parameter deleteMissing: `true` = **Ersetzen**: lokale Gruppen/Wörter, deren id
    ///   NICHT in der Sicherung steht, werden gelöscht, sodass danach exakt der
    ///   Sicherungs-Stand vorliegt (älteren Stand zurückrollen). `false` (Default) =
    ///   **Zusammenführen**. Löscht Daten – nur nach ausdrücklicher Wahl im UI verwenden.
    /// - Parameter save: Speichert den Kontext am Ende (Test-Naht, um einen
    ///   fehlschlagenden Save zu simulieren).
    ///
    /// **Transaktional (Issue #195):** Entweder landet die ganze Sicherung auf der Platte
    /// oder nichts. Noch ungespeicherte, fremde Änderungen im Kontext werden VORHER
    /// gespeichert, damit ein späteres `rollback()` nur die Wiederherstellung verwirft und
    /// keine Nutzer-Bearbeitung mitreißt. Scheitert dieser Save oder der Fetch, wird nichts
    /// angefasst (sonst wären die id-Maps leer und jede id würde doppelt angelegt);
    /// scheitert der abschließende Save, werden die Änderungen der Wiederherstellung per
    /// `rollback()` verworfen. Fehler werden protokolliert und geworfen, damit das UI
    /// keinen Erfolg meldet.
    @MainActor @discardableResult
    func apply(into context: ModelContext, overwriteExisting: Bool = true,
               deleteMissing: Bool = false,
               save: (ModelContext) throws -> Void = { try $0.save() }) throws -> (vocabs: Int, groups: Int) {
        let localGroups: [VocabGroup]
        let localVocabs: [Vocab]
        do {
            if context.hasChanges { try save(context) }
            localGroups = try context.fetch(FetchDescriptor<VocabGroup>())
            localVocabs = try context.fetch(FetchDescriptor<Vocab>())
        } catch {
            persistenceLog.error("Backup apply aborted before changes: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        var groupByID: [UUID: VocabGroup] = [:]
        for g in localGroups {
            groupByID[g.id] = g
        }
        var vocabByID: [UUID: Vocab] = [:]
        for v in localVocabs {
            vocabByID[v.id] = v
        }
        let backupGroupIDs = Set(groups.map(\.id))

        for dto in groups {
            let existing = groupByID[dto.id]
            if existing != nil && !overwriteExisting { continue }
            let group = existing ?? {
                let new = VocabGroup(name: dto.name)
                new.id = dto.id
                context.insert(new)
                groupByID[dto.id] = new
                return new
            }()
            group.name = dto.name
            group.colorHex = dto.colorHex
            group.sortOrder = dto.sortOrder
            group.createdAt = dto.createdAt
            group.isArchived = dto.isArchived ?? false
        }

        for dto in vocabs {
            let existing = vocabByID[dto.id]
            if existing != nil && !overwriteExisting { continue }
            let vocab = existing ?? {
                let new = Vocab(word: dto.word, meaning: dto.meaning)
                new.id = dto.id
                context.insert(new)
                vocabByID[dto.id] = new
                return new
            }()
            dto.copyFields(to: vocab)
            // Beim Ersetzen nur gegen Sicherungs-Gruppen auflösen: eine lokale, nicht
            // gesicherte Gruppe wird gleich gelöscht und risse das Wort per Cascade mit.
            vocab.group = dto.groupID.flatMap {
                deleteMissing && !backupGroupIDs.contains($0) ? nil : groupByID[$0]
            }
        }

        var removed = (vocabs: 0, groups: 0)
        if deleteMissing {
            removed = deleteObjectsMissingFromBackup(
                localVocabs: localVocabs, localGroups: localGroups,
                vocabByID: vocabByID, groupByID: groupByID, context: context)
        }

        do {
            try save(context)
        } catch {
            // Nichts halb Angewendetes im Kontext lassen – ein späteres Autosave
            // schriebe sonst einen Teilstand. Fremde Änderungen sind oben schon gesichert.
            context.rollback()
            persistenceLog.error("Backup apply save failed, rolled back: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        return removed
    }

    /// Ersetzen-Schritt nach dem Upsert: löscht jedes lokale Objekt, dessen id nicht in
    /// der Sicherung steht, sowie überzählige Duplikate einer gesicherten id (es bleibt
    /// genau das Objekt, das der Upsert verwendet hat). Gibt die gelöschte Anzahl zurück.
    @MainActor
    private func deleteObjectsMissingFromBackup(
        localVocabs: [Vocab], localGroups: [VocabGroup],
        vocabByID: [UUID: Vocab], groupByID: [UUID: VocabGroup],
        context: ModelContext
    ) -> (vocabs: Int, groups: Int) {
        let keepVocabIDs = Set(vocabs.map(\.id))
        let keepGroupIDs = Set(groups.map(\.id))
        func keeps(_ vocab: Vocab) -> Bool {
            keepVocabIDs.contains(vocab.id) && vocabByID[vocab.id] === vocab
        }
        func keeps(_ group: VocabGroup) -> Bool {
            keepGroupIDs.contains(group.id) && groupByID[group.id] === group
        }

        let doomedVocabs = localVocabs.filter { !keeps($0) }
        let doomedGroups = localGroups.filter { !keeps($0) }
        // Verbleibende Wörter von zu löschenden Gruppen lösen (z.B. mit
        // `overwriteExisting: false` unverändert gebliebene), damit der Cascade sie
        // nicht mitnimmt. Wörter werden explizit gelöscht, nicht über den Cascade.
        for vocab in vocabByID.values {
            if let group = vocab.group, !keeps(group) {
                vocab.group = nil
            }
        }
        doomedVocabs.forEach { context.delete($0) }
        doomedGroups.forEach { context.delete($0) }
        return (doomedVocabs.count, doomedGroups.count)
    }

    /// Wie viele lokale Wörter/Gruppen beim **Ersetzen** (`apply(…, deleteMissing: true)`)
    /// gelöscht würden: alle, deren id nicht in der Sicherung steht, plus überzählige
    /// Duplikate einer gesicherten id. Für die konkrete Zahl im Bestätigungsdialog.
    @MainActor
    func removalCounts(in context: ModelContext) -> (vocabs: Int, groups: Int) {
        let backupVocabs = Set(vocabs.map(\.id))
        let backupGroups = Set(groups.map(\.id))
        let localVocabs = (try? context.fetch(FetchDescriptor<Vocab>())) ?? []
        let localGroups = (try? context.fetch(FetchDescriptor<VocabGroup>())) ?? []
        let keptVocabs = Set(localVocabs.map(\.id)).intersection(backupVocabs).count
        let keptGroups = Set(localGroups.map(\.id)).intersection(backupGroups).count
        return (localVocabs.count - keptVocabs, localGroups.count - keptGroups)
    }
}

extension VocabBackup.VocabDTO {
    /// Überträgt alle Skalarfelder (ohne `id`/`group`) auf ein Modell. Fehlende,
    /// optionale Felder älterer Sicherungen werden auf sinnvolle Defaults abgebildet.
    func copyFields(to vocab: Vocab) {
        vocab.word = word
        vocab.meaning = meaning
        vocab.meaningsByLanguage = meaningsByLanguage ?? [:]
        vocab.example = example
        vocab.emoji = emoji
        vocab.topikRaw = topikRaw
        vocab.statusRaw = statusRaw
        vocab.successCounter = successCounter
        vocab.includeInWidget = includeInWidget
        vocab.timesPracticed = timesPracticed
        vocab.totalWrongCount = totalWrongCount ?? 0
        // Alte Sicherung ohne Lernflags (vor #194): den lokalen Wert behalten statt ihn
        // zu überschreiben – ein frisch eingefügtes Wort hat hier noch `false`. Ein aktuell
        // „gelerntes" Wort hat den Status zudem sicher schon einmal erreicht, sonst zählte
        // es nach einem Lapse doppelt als „neu gelernt".
        vocab.lastAnswerWasWrong = lastAnswerWasWrong ?? vocab.lastAnswerWasWrong
        vocab.everReachedLearned = everReachedLearned
            ?? (vocab.everReachedLearned || statusRaw == LearningStatus.learned.rawValue)
        vocab.lastPracticedAt = lastPracticedAt
        vocab.nextReviewAt = nextReviewAt
        vocab.lastCountedAt = lastCountedAt
        vocab.createdAt = createdAt
    }
}
