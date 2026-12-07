@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft die vollständige Sicherung/Wiederherstellung (`VocabBackup`): Round-Trip
/// aller Felder, id-erhaltende Idempotenz (keine Duplikate) und Merge-Verhalten.
@MainActor
final class VocabBackupTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() {
        super.setUp()
        container = PersistenceController.makeContainer(inMemory: true)
        context = container.mainContext
    }

    override func tearDown() {
        context = nil
        container = nil
        super.tearDown()
    }

    private func vocabCount() throws -> Int {
        try context.fetchCount(FetchDescriptor<Vocab>())
    }

    private func groupCount() throws -> Int {
        try context.fetchCount(FetchDescriptor<VocabGroup>())
    }

    private func makeSampleData() throws -> (VocabGroup, Vocab) {
        let group = VocabGroup(name: "Verben", colorHex: "#22CC88", sortOrder: 3)
        context.insert(group)
        let vocab = Vocab(word: "가다", meaning: "gehen", example: "학교에 가다", group: group)
        vocab.emoji = "🚶"
        vocab.includeInWidget = true
        vocab.setStatusManually(.almostLearned) // setzt statusRaw, counter, nextReviewAt
        vocab.timesPracticed = 5
        vocab.totalWrongCount = 4
        vocab.lastCountedAt = .now
        vocab.lastAnswerWasWrong = true
        vocab.everReachedLearned = true // trotz `.almostLearned` → nur aus der Datei ableitbar
        context.insert(vocab)
        try context.save()
        return (group, vocab)
    }

    /// export → decode → apply auf leeren Kontext stellt ALLE Felder wieder her.
    func testRoundTripRestoresAllFields() throws {
        let (group, vocab) = try makeSampleData()
        let data = try Data(contentsOf:
            VocabBackup.exportFile(groups: [group], vocabs: [vocab]))
        let backup = try VocabBackup.decode(data)

        // Frischer, leerer Store.
        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)

        let groups = try freshContext.fetch(FetchDescriptor<VocabGroup>())
        let vocabs = try freshContext.fetch(FetchDescriptor<Vocab>())
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(vocabs.count, 1)

        let g = try XCTUnwrap(groups.first)
        XCTAssertEqual(g.id, group.id)
        XCTAssertEqual(g.name, "Verben")
        XCTAssertEqual(g.colorHex, "#22CC88")
        XCTAssertEqual(g.sortOrder, 3)

        let v = try XCTUnwrap(vocabs.first)
        XCTAssertEqual(v.id, vocab.id)
        XCTAssertEqual(v.word, "가다")
        XCTAssertEqual(v.meaning, "gehen")
        XCTAssertEqual(v.example, "학교에 가다")
        XCTAssertEqual(v.emoji, "🚶")
        XCTAssertTrue(v.includeInWidget)
        XCTAssertEqual(v.status, .almostLearned)
        XCTAssertEqual(v.successCounter, vocab.successCounter)
        XCTAssertEqual(v.timesPracticed, 5)
        XCTAssertEqual(v.totalWrongCount, 4)
        XCTAssertTrue(v.lastAnswerWasWrong) // Issue #194
        XCTAssertTrue(v.everReachedLearned) // Issue #194
        XCTAssertTrue(v.isProblemWord) // Problemwort übersteht den Restore
        // Datum via ISO8601 (ms-genau) → mit kleiner Toleranz vergleichen.
        let expectedDue = try XCTUnwrap(vocab.nextReviewAt).timeIntervalSinceReferenceDate
        let actualDue = try XCTUnwrap(v.nextReviewAt).timeIntervalSinceReferenceDate
        XCTAssertEqual(actualDue, expectedDue, accuracy: 0.01)
        let expectedCounted = try XCTUnwrap(vocab.lastCountedAt).timeIntervalSinceReferenceDate
        let actualCounted = try XCTUnwrap(v.lastCountedAt).timeIntervalSinceReferenceDate
        XCTAssertEqual(actualCounted, expectedCounted, accuracy: 0.01)
        // Beziehung über groupID rekonstruiert.
        XCTAssertEqual(v.group?.id, group.id)
    }

    /// Der Archiviert-Zustand einer Gruppe übersteht den Sicherungs-Round-Trip.
    func testRoundTripPreservesArchivedFlag() throws {
        let active = VocabGroup(name: "Aktiv", isArchived: false)
        let archived = VocabGroup(name: "Archiv", isArchived: true)
        context.insert(active)
        context.insert(archived)
        try context.save()

        let backup = VocabBackup(from: [active, archived], vocabs: [])
        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)

        let restored = try freshContext.fetch(FetchDescriptor<VocabGroup>())
        XCTAssertEqual(restored.first { $0.name == "Aktiv" }?.isArchived, false)
        XCTAssertEqual(restored.first { $0.name == "Archiv" }?.isArchived, true)
    }

    /// Zweimaliges Anwenden derselben Sicherung erzeugt keine Duplikate (Upsert).
    func testApplyIsIdempotent() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])

        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)
        try backup.apply(into: freshContext) // erneut

        XCTAssertEqual(try freshContext.fetchCount(FetchDescriptor<VocabGroup>()), 1)
        XCTAssertEqual(try freshContext.fetchCount(FetchDescriptor<Vocab>()), 1)
    }

    /// Wiederherstellen aktualisiert vorhandene Objekte per id und fügt fehlende hinzu,
    /// ohne nicht enthaltene Objekte zu berühren.
    func testApplyMergesAndUpdatesById() throws {
        let (group, vocab) = try makeSampleData()

        // Sicherung mit geänderter Bedeutung + zusätzlicher Vokabel derselben Gruppe.
        var backup = VocabBackup(from: [group], vocabs: [vocab])
        backup.vocabs[0].meaning = "geändert"
        let extraID = UUID()
        backup.vocabs.append(VocabBackup.VocabDTO(
            id: extraID, word: "오다", meaning: "kommen", example: nil, emoji: nil,
            statusRaw: 0, successCounter: 0, includeInWidget: false,
            timesPracticed: 0, lastPracticedAt: nil, nextReviewAt: nil,
            lastCountedAt: nil, createdAt: .now, groupID: group.id))

        try backup.apply(into: context)

        XCTAssertEqual(try groupCount(), 1)
        XCTAssertEqual(try vocabCount(), 2) // kein Duplikat der vorhandenen Vokabel
        let updated = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Vocab>()).first { $0.id == vocab.id })
        XCTAssertEqual(updated.meaning, "geändert")
        let added = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Vocab>()).first { $0.id == extraID })
        XCTAssertEqual(added.group?.id, group.id)
    }

    /// `overwriteExisting: false` (Migrations-Pfad) lässt lokal vorhandene Objekte
    /// unangetastet und ergänzt nur fehlende – lokaler Lernstand gewinnt.
    func testApplyWithoutOverwriteKeepsLocalAndAddsMissing() throws {
        let (group, vocab) = try makeSampleData()

        // Sicherung mit abweichender Bedeutung (dürfte NICHT übernommen werden)
        // + zusätzlicher Vokabel (soll ergänzt werden).
        var backup = VocabBackup(from: [group], vocabs: [vocab])
        backup.vocabs[0].meaning = "sollte-ignoriert-werden"
        let extraID = UUID()
        backup.vocabs.append(VocabBackup.VocabDTO(
            id: extraID, word: "오다", meaning: "kommen", example: nil, emoji: nil,
            statusRaw: 0, successCounter: 0, includeInWidget: false,
            timesPracticed: 0, lastPracticedAt: nil, nextReviewAt: nil,
            lastCountedAt: nil, createdAt: .now, groupID: group.id))

        try backup.apply(into: context, overwriteExisting: false)

        XCTAssertEqual(try vocabCount(), 2) // fehlende ergänzt
        let kept = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Vocab>()).first { $0.id == vocab.id })
        XCTAssertEqual(kept.meaning, "gehen") // lokaler Wert blieb erhalten
    }

    // MARK: - Ersetzen vs. Zusammenführen (Issue #132)

    /// Ersetzen (`deleteMissing: true`) löscht lokale Gruppen/Wörter, die nicht in der
    /// Sicherung stehen – danach liegt exakt der Sicherungs-Stand vor.
    func testApplyReplaceDeletesLocalObjectsMissingFromBackup() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])

        // Nach der Sicherung lokal hinzugekommen: eigene Gruppe + Wort darin + loses Wort.
        let extraGroup = VocabGroup(name: "Neu")
        context.insert(extraGroup)
        context.insert(Vocab(word: "먹다", meaning: "essen", group: extraGroup))
        context.insert(Vocab(word: "자다", meaning: "schlafen"))
        try context.save()

        try backup.apply(into: context, deleteMissing: true)

        XCTAssertEqual(try context.fetch(FetchDescriptor<VocabGroup>()).map(\.id), [group.id])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Vocab>()).map(\.id), [vocab.id])
    }

    /// Ein Sicherungs-Wort, das lokal in eine (nicht gesicherte) Gruppe verschoben wurde,
    /// darf beim Ersetzen nicht über den Cascade der gelöschten Gruppe verloren gehen.
    func testApplyReplaceKeepsBackupVocabMovedOutOfDeletedGroup() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])

        let localGroup = VocabGroup(name: "Lokal")
        context.insert(localGroup)
        vocab.group = localGroup
        try context.save()

        try backup.apply(into: context, deleteMissing: true)

        let kept = try XCTUnwrap(try context.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(kept.id, vocab.id)
        XCTAssertEqual(kept.group?.id, group.id) // zurück in der Sicherungs-Gruppe
        XCTAssertEqual(try context.fetch(FetchDescriptor<VocabGroup>()).map(\.id), [group.id])
    }

    /// Ohne `deleteMissing` bleibt die Wiederherstellung ein Merge (Regressionsschutz):
    /// lokale Extras überleben.
    func testApplyMergeDefaultKeepsLocalObjects() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])
        context.insert(VocabGroup(name: "Neu"))
        context.insert(Vocab(word: "자다", meaning: "schlafen"))
        try context.save()

        try backup.apply(into: context)

        XCTAssertEqual(try groupCount(), 2)
        XCTAssertEqual(try vocabCount(), 2)
    }

    /// Zeigt die `groupID` eines Sicherungs-Worts auf eine lokale Gruppe, die NICHT in der
    /// Sicherung steht (inkonsistente/handbearbeitete Datei), darf das Wort beim Ersetzen
    /// nicht über den Cascade dieser Gruppe verschwinden.
    func testApplyReplaceKeepsVocabWhoseGroupIsMissingFromBackup() throws {
        let (_, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [], vocabs: [vocab]) // groupID zeigt auf die lokale Gruppe

        XCTAssertEqual(backup.removalCounts(in: context).vocabs, 0)
        let removed = try backup.apply(into: context, deleteMissing: true)

        XCTAssertEqual(removed.vocabs, 0)
        XCTAssertEqual(removed.groups, 1)
        let kept = try XCTUnwrap(try context.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(kept.id, vocab.id)
        XCTAssertNil(kept.group)
        XCTAssertEqual(try groupCount(), 0)
    }

    /// Mit `overwriteExisting: false` bleiben vorhandene Wörter unverändert – auch in einer
    /// lokalen Gruppe, die beim Ersetzen gelöscht wird. Sie müssen trotzdem überleben.
    func testApplyReplaceWithoutOverwriteDetachesKeptVocab() throws {
        let (_, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [], vocabs: [vocab])

        try backup.apply(into: context, overwriteExisting: false, deleteMissing: true)

        XCTAssertEqual(try context.fetch(FetchDescriptor<Vocab>()).map(\.id), [vocab.id])
        XCTAssertEqual(try groupCount(), 0)
    }

    /// Lokale Duplikate derselben id (kein Unique-Constraint) werden beim Ersetzen
    /// vollständig entfernt; Vorschau und tatsächlich gelöschte Anzahl stimmen überein.
    func testApplyReplaceRemovesDuplicateIDs() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])

        let dupID = UUID()
        for word in ["먹다", "먹다"] {
            let dup = Vocab(word: word, meaning: "essen")
            dup.id = dupID
            context.insert(dup)
        }
        let backupDup = Vocab(word: "가다", meaning: "Duplikat")
        backupDup.id = vocab.id
        context.insert(backupDup)
        try context.save()

        let preview = backup.removalCounts(in: context)
        let removed = try backup.apply(into: context, deleteMissing: true)

        XCTAssertEqual(preview.vocabs, 3)
        XCTAssertEqual(removed.vocabs, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Vocab>()).map(\.id), [vocab.id])
    }

    /// `removalCounts` zählt genau die lokalen Objekte, die beim Ersetzen wegfielen.
    func testRemovalCountsReportsLocalOnlyObjects() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])

        let empty = backup.removalCounts(in: context)
        XCTAssertEqual(empty.vocabs, 0)
        XCTAssertEqual(empty.groups, 0)

        let extraGroup = VocabGroup(name: "Neu")
        context.insert(extraGroup)
        context.insert(Vocab(word: "먹다", meaning: "essen", group: extraGroup))
        context.insert(Vocab(word: "자다", meaning: "schlafen"))
        try context.save()

        let counts = backup.removalCounts(in: context)
        XCTAssertEqual(counts.vocabs, 2)
        XCTAssertEqual(counts.groups, 1)
    }

    /// Vor dem Schreiben einer neuen Sicherung werden ältere Sicherungs-Dateien
    /// (`DailyHangul-Backup-*.json`) im Temp-Verzeichnis entfernt, damit sich die
    /// vollständigen Datenexporte dort nicht ansammeln.
    func testExportFileRemovesStaleBackups() throws {
        // Simulierte Sicherung eines früheren Tages im selben Temp-Verzeichnis.
        let stale = FileManager.default.temporaryDirectory
            .appendingPathComponent("DailyHangul-Backup-2000-01-01.json")
        try "alt".write(to: stale, atomically: true, encoding: .utf8)

        let (group, vocab) = try makeSampleData()
        let url = try VocabBackup.exportFile(groups: [group], vocabs: [vocab])
        defer { try? FileManager.default.removeItem(at: url) }

        // Die alte Datei wurde aufgeräumt, die neue existiert.
        XCTAssertEqual(url.pathExtension, "json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    /// Eine unplausibel große Anzahl Vokabeln wird abgelehnt (Robustheit gegen
    /// riesige/fremde Dateien) – ohne dafür 100k Objekte bauen zu müssen.
    func testValidateSizeRejectsTooManyVocabs() {
        XCTAssertThrowsError(try VocabBackup.validateSize(
            vocabs: VocabBackup.maxVocabCount + 1, groups: 0)) { error in
            guard case VocabBackup.BackupError.tooLarge = error else {
                return XCTFail("Erwartete tooLarge, bekam \(error)")
            }
        }
    }

    /// Analog für eine unplausibel große Anzahl Gruppen.
    func testValidateSizeRejectsTooManyGroups() {
        XCTAssertThrowsError(try VocabBackup.validateSize(
            vocabs: 0, groups: VocabBackup.maxGroupCount + 1)) { error in
            guard case VocabBackup.BackupError.tooLarge = error else {
                return XCTFail("Erwartete tooLarge, bekam \(error)")
            }
        }
    }

    /// Plausible Mengen (echte Nutzer-Backups) werden nicht abgelehnt.
    func testValidateSizeAcceptsPlausibleCounts() {
        XCTAssertNoThrow(try VocabBackup.validateSize(vocabs: 1000, groups: 50))
    }

    /// Eine zu große Datei wird schon anhand der Byte-Größe abgelehnt – bevor sie
    /// überhaupt in den Speicher geladen wird.
    func testValidateFileSizeRejectsHugeFile() {
        XCTAssertThrowsError(try VocabBackup.validateFileSize(VocabBackup.maxFileBytes + 1)) { error in
            guard case VocabBackup.BackupError.fileTooLarge = error else {
                return XCTFail("Erwartete fileTooLarge, bekam \(error)")
            }
        }
    }

    /// Eine Datei plausibler Größe (echtes Nutzer-Backup) wird nicht abgelehnt.
    func testValidateFileSizeAcceptsPlausibleFile() {
        XCTAssertNoThrow(try VocabBackup.validateFileSize(1_000_000))
    }

    /// Eine Sicherung aus einer neueren App-Version wird beim Decodieren abgelehnt,
    /// statt sie unvollständig zu interpretieren.
    func testDecodeRejectsNewerSchemaVersion() throws {
        let (group, vocab) = try makeSampleData()
        var backup = VocabBackup(from: [group], vocabs: [vocab])
        backup.schemaVersion = VocabBackup.currentSchemaVersion + 1
        let data = try JSONEncoder().encode(backup)

        XCTAssertThrowsError(try VocabBackup.decode(data)) { error in
            guard case VocabBackup.BackupError.unsupportedVersion = error else {
                return XCTFail("Erwartete unsupportedVersion, bekam \(error)")
            }
        }
    }

    // MARK: - Mehrsprachige Bedeutungen (Issue #29)

    /// export → decode → apply stellt getaggte Bedeutungen verlustfrei wieder her.
    func testRoundTripRestoresTaggedMeanings() throws {
        let group = VocabGroup(name: "Tiere")
        context.insert(group)
        let dog = Vocab(word: "개", meaning: "Hund", group: group)
        dog.meaningsByLanguage = ["en": "dog", "fr": "chien"]
        context.insert(dog)
        try context.save()

        let data = try Data(contentsOf:
            VocabBackup.exportFile(groups: [group], vocabs: [dog]))
        let backup = try VocabBackup.decode(data)

        // Container festhalten – sonst wird der frische Store sofort wieder freigegeben.
        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)

        let restored = try XCTUnwrap(try freshContext.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(restored.meaningsByLanguage, ["en": "dog", "fr": "chien"])
    }

    /// Eine Sicherung aus der Version *vor* #29 (mit allen damaligen Feldern, aber ohne
    /// `meaningsByLanguage`) bleibt lesbar: das optionale Feld wird als `nil` decodiert und
    /// beim Anwenden zu `[:]`. `schemaVersion` bleibt 1 (kein Versionssprung).
    func testDecodesOldBackupWithoutTaggedMeanings() throws {
        let json = """
        {
          "schemaVersion": 1,
          "exportedAt": "2024-01-01T00:00:00.000Z",
          "groups": [],
          "vocabs": [
            {
              "id": "\(UUID().uuidString)",
              "word": "개",
              "meaning": "Hund",
              "statusRaw": 0,
              "successCounter": 0,
              "includeInWidget": false,
              "timesPracticed": 0,
              "totalWrongCount": 0,
              "createdAt": "2024-01-01T00:00:00.000Z"
            }
          ]
        }
        """
        let backup = try VocabBackup.decode(Data(json.utf8))
        XCTAssertEqual(backup.schemaVersion, 1)
        XCTAssertNil(backup.vocabs.first?.meaningsByLanguage) // fehlender Schlüssel → nil

        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)
        let restored = try XCTUnwrap(try freshContext.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(restored.meaningsByLanguage, [:]) // nil → [:] beim Anwenden
    }

    /// Regression #189: Sicherungen von vor #42/#46/#60 enthalten weder `isArchived`
    /// (Gruppe) noch `totalWrongCount` (Vokabel). Sie müssen sich trotzdem decodieren
    /// lassen und mit den Defaults `false`/`0` wiederhergestellt werden.
    func testDecodesOldBackupWithoutArchivedAndWrongCount() throws {
        let groupID = UUID()
        let json = """
        {
          "schemaVersion": 1,
          "groups": [
            {
              "id": "\(groupID.uuidString)",
              "name": "Tiere",
              "colorHex": "#FF0000",
              "sortOrder": 0,
              "createdAt": "2024-01-01T00:00:00.000Z"
            }
          ],
          "vocabs": [
            {
              "id": "\(UUID().uuidString)",
              "word": "개",
              "meaning": "Hund",
              "statusRaw": 0,
              "successCounter": 0,
              "includeInWidget": false,
              "timesPracticed": 3,
              "createdAt": "2024-01-01T00:00:00.000Z",
              "groupID": "\(groupID.uuidString)"
            }
          ]
        }
        """
        let backup = try VocabBackup.decode(Data(json.utf8))
        XCTAssertNil(backup.exportedAt) // fehlender Schlüssel → nil statt keyNotFound
        XCTAssertNil(backup.groups.first?.isArchived)
        XCTAssertNil(backup.vocabs.first?.totalWrongCount)

        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)
        let group = try XCTUnwrap(try freshContext.fetch(FetchDescriptor<VocabGroup>()).first)
        XCTAssertFalse(group.isArchived)
        let vocab = try XCTUnwrap(try freshContext.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(vocab.totalWrongCount, 0)
        XCTAssertEqual(vocab.timesPracticed, 3)
        XCTAssertEqual(vocab.group?.id, groupID)
    }

    /// Issue #194: Beim Merge-Überschreiben übernimmt ein vorhandenes Wort die Lernflags
    /// aus der Sicherung, statt lokale (abweichende) Werte stehen zu lassen.
    func testApplyOverwritesLearningFlags() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])
        vocab.lastAnswerWasWrong = false
        vocab.everReachedLearned = false
        try context.save()

        try backup.apply(into: context)

        XCTAssertTrue(vocab.lastAnswerWasWrong)
        XCTAssertTrue(vocab.everReachedLearned)
    }

    /// Issue #194: Ältere Sicherungen ohne die Lernflags decodieren (`nil`) und
    /// stellen sinnvolle Defaults her – `everReachedLearned` folgt dem Status.
    func testDecodesOldBackupWithoutLearningFlags() throws {
        let learnedID = UUID()
        let newID = UUID()
        let learnedRaw = LearningStatus.learned.rawValue
        func entry(_ id: UUID, status: Int) -> String {
            """
            {"id": "\(id.uuidString)", "word": "개", "meaning": "Hund",
             "statusRaw": \(status), "successCounter": 0, "includeInWidget": false,
             "timesPracticed": 0, "createdAt": "2024-01-01T00:00:00.000Z"}
            """
        }
        let json = """
        {"schemaVersion": 1, "groups": [],
         "vocabs": [\(entry(learnedID, status: learnedRaw)), \(entry(newID, status: 0))]}
        """
        let backup = try VocabBackup.decode(Data(json.utf8))
        XCTAssertNil(backup.vocabs.first?.lastAnswerWasWrong)
        XCTAssertNil(backup.vocabs.first?.everReachedLearned)

        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext
        try backup.apply(into: freshContext)
        let vocabs = try freshContext.fetch(FetchDescriptor<Vocab>())
        let learned = try XCTUnwrap(vocabs.first { $0.id == learnedID })
        let fresh = try XCTUnwrap(vocabs.first { $0.id == newID })
        XCTAssertFalse(learned.lastAnswerWasWrong)
        XCTAssertTrue(learned.everReachedLearned)
        XCTAssertFalse(fresh.lastAnswerWasWrong)
        XCTAssertFalse(fresh.everReachedLearned)
    }
}
