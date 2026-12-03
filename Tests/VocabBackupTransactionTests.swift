@testable import DailyHangul
import SwiftData
import XCTest

/// Issue #195: `VocabBackup.apply` ist transaktional – scheitert der Save, wird alles
/// zurückgerollt und der Fehler geworfen, statt einen Teilstand im Kontext zu lassen.
@MainActor
final class VocabBackupTransactionTests: XCTestCase {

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

    private struct SaveFailure: Error {}

    private func makeSampleData() throws -> (VocabGroup, Vocab) {
        let group = VocabGroup(name: "Verben")
        context.insert(group)
        let vocab = Vocab(word: "가다", meaning: "gehen", group: group)
        context.insert(vocab)
        try context.save()
        return (group, vocab)
    }

    /// Scheitert der Save beim Zusammenführen, wirft `apply` und verwirft alle Änderungen:
    /// Feldwerte und Anzahl bleiben auf dem lokalen Stand, nichts hängt mehr im Kontext.
    func testFailedSaveRollsBackMerge() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])
        vocab.meaning = "lokal geändert"
        try context.save()

        var newVocab = backup.vocabs[0]
        newVocab.id = UUID()
        var modified = backup
        modified.vocabs.append(newVocab)

        XCTAssertThrowsError(try modified.apply(into: context) { _ in throw SaveFailure() }) {
            XCTAssertTrue($0 is SaveFailure)
        }

        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Vocab>()), 1)
        let kept = try XCTUnwrap(try context.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(kept.meaning, "lokal geändert")
    }

    /// Scheitert der Save beim Ersetzen, bleiben lokale, nicht gesicherte Objekte erhalten.
    func testFailedSaveRollsBackReplace() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])
        let extraGroup = VocabGroup(name: "Neu")
        context.insert(extraGroup)
        context.insert(Vocab(word: "먹다", meaning: "essen", group: extraGroup))
        try context.save()

        XCTAssertThrowsError(
            try backup.apply(into: context, deleteMissing: true) { _ in throw SaveFailure() })

        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<VocabGroup>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Vocab>()), 2)
    }

    /// Erfolgreiches Anwenden speichert wirklich (keine offenen Änderungen im Kontext).
    func testSuccessfulApplyLeavesNoPendingChanges() throws {
        let (group, vocab) = try makeSampleData()
        let backup = VocabBackup(from: [group], vocabs: [vocab])
        let freshContainer = PersistenceController.makeContainer(inMemory: true)
        let freshContext = freshContainer.mainContext

        var saves = 0
        try backup.apply(into: freshContext) {
            saves += 1
            try $0.save()
        }

        XCTAssertEqual(saves, 1)
        XCTAssertFalse(freshContext.hasChanges)
        XCTAssertEqual(try freshContext.fetchCount(FetchDescriptor<Vocab>()), 1)
    }

    /// Eine noch ungespeicherte Nutzer-Bearbeitung darf ein gescheiterter Restore nicht
    /// mit zurückrollen: sie wird vorher gespeichert, nur die Wiederherstellung fällt weg.
    func testFailedSaveKeepsUnrelatedPendingEdit() throws {
        let (group, vocab) = try makeSampleData()
        var backup = VocabBackup(from: [group], vocabs: [vocab])
        backup.vocabs[0].meaning = "aus Sicherung"
        vocab.emoji = "✏️" // ungespeichert

        var calls = 0
        XCTAssertThrowsError(try backup.apply(into: context) { ctx in
            calls += 1
            if calls > 1 { throw SaveFailure() }
            try ctx.save()
        })

        XCTAssertEqual(calls, 2)
        XCTAssertFalse(context.hasChanges)
        let kept = try XCTUnwrap(try context.fetch(FetchDescriptor<Vocab>()).first)
        XCTAssertEqual(kept.emoji, "✏️")
        XCTAssertEqual(kept.meaning, "gehen")
    }

    /// Scheitert schon das Vorab-Speichern fremder Änderungen, wird die Sicherung gar
    /// nicht angewendet und die offene Änderung bleibt unangetastet im Kontext.
    func testFailedPreSaveAppliesNothing() throws {
        let (group, vocab) = try makeSampleData()
        var backup = VocabBackup(from: [group], vocabs: [vocab])
        backup.vocabs[0].meaning = "aus Sicherung"
        vocab.emoji = "✏️" // ungespeichert

        XCTAssertThrowsError(try backup.apply(into: context) { _ in throw SaveFailure() })

        XCTAssertEqual(vocab.emoji, "✏️")
        XCTAssertEqual(vocab.meaning, "gehen")
    }
}
