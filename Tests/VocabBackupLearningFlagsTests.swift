@testable import DailyHangul
import SwiftData
import XCTest

/// Issue #194: Die Lernflags `lastAnswerWasWrong`/`everReachedLearned` überstehen
/// Sicherung und Wiederherstellung – inkl. alter Sicherungen ohne diese Schlüssel.
@MainActor
final class VocabBackupLearningFlagsTests: XCTestCase {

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

    /// Gelapstes Wort: aktuell „fast gelernt", war aber schon gelernt und zuletzt falsch.
    private func makeSampleData() throws -> (VocabGroup, Vocab) {
        let group = VocabGroup(name: "Verben")
        context.insert(group)
        let vocab = Vocab(word: "가다", meaning: "gehen", group: group)
        vocab.setStatusManually(.almostLearned)
        vocab.timesPracticed = 5
        vocab.totalWrongCount = 4
        vocab.lastAnswerWasWrong = true
        vocab.everReachedLearned = true
        context.insert(vocab)
        try context.save()
        return (group, vocab)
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

    /// Issue #194 (Review): Eine alte Sicherung ohne Lernflags darf beim Überschreiben
    /// eines vorhandenen Worts dessen lokale Flags nicht auf `false` zurücksetzen.
    func testOldBackupKeepsLocalLearningFlagsOnOverwrite() throws {
        let (group, vocab) = try makeSampleData() // .almostLearned, beide Flags true
        var backup = VocabBackup(from: [group], vocabs: [vocab])
        backup.vocabs[0].lastAnswerWasWrong = nil
        backup.vocabs[0].everReachedLearned = nil

        try backup.apply(into: context)

        XCTAssertTrue(vocab.lastAnswerWasWrong)
        XCTAssertTrue(vocab.everReachedLearned)
        XCTAssertTrue(vocab.isProblemWord)
    }
}
