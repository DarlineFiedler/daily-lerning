@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft die „Fast richtig"-Synonyme (`SynonymIndex`) beim Aufgaben-Aufbau (#207).
@MainActor
final class PracticeSynonymTests: XCTestCase {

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

    /// Synonyme liest nur die Schreib-Ansicht – andere Modi berechnen sie gar nicht erst,
    /// auch nicht in Richtung Bedeutung→Wort (#207).
    func testSynonymWordsEmptyForNonWritingModes() {
        let a = Vocab(word: "고맙습니다", meaning: "Danke")
        let b = Vocab(word: "감사합니다", meaning: "Danke")
        context.insert(a)
        context.insert(b)
        let all = [a, b]
        let items = PracticeSession.buildItems(
            from: all, distractorPool: all,
            config: PracticeConfig(direction: .meaningToWord, modes: [.multipleChoice, .review])
        )
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.synonymWords.isEmpty })
    }

    /// Der Synonym-Index trifft wie `AnswerChecker.isCorrect` einzelne Varianten (ohne
    /// Groß-/Kleinschreibung und Diakritika), findet auch Pool-Wörter außerhalb der Session,
    /// liefert sie in Pool-Reihenfolge und schließt Nicht-Treffer aus (#207).
    func testSynonymWordsMatchVariantsAcrossSessionAndPool() throws {
        let target = Vocab(word: "고맙습니다", meaning: "Danke / Dankeschön")
        let inSession = Vocab(word: "감사합니다", meaning: "DANKE")
        let unrelated = Vocab(word: "개", meaning: "Hund")
        let inPool = Vocab(word: "땡큐", meaning: "Dankeschon; merci")
        let poolOnlyUnrelated = Vocab(word: "고양이", meaning: "Katze")
        [target, inSession, unrelated, inPool, poolOnlyUnrelated].forEach { context.insert($0) }
        let session = [target, inSession, unrelated]
        let items = PracticeSession.buildItems(
            from: session, distractorPool: session + [inPool, poolOnlyUnrelated],
            config: PracticeConfig(direction: .meaningToWord, modes: [.writing])
        )
        let targetItem = try XCTUnwrap(items.first { $0.vocab.id == target.id })
        XCTAssertEqual(targetItem.synonymWords, ["감사합니다", "땡큐"])
        let inSessionItem = try XCTUnwrap(items.first { $0.vocab.id == inSession.id })
        XCTAssertEqual(inSessionItem.synonymWords, ["고맙습니다"])
        let unrelatedItem = try XCTUnwrap(items.first { $0.vocab.id == unrelated.id })
        XCTAssertTrue(unrelatedItem.synonymWords.isEmpty)
    }

    /// Mit Bedeutungssprache vergleicht der Index die getaggten Bedeutungen (mit Fallback
    /// auf die Primärbedeutung) statt der Primärbedeutungen (#207).
    func testSynonymWordsUseSessionMeaningLanguage() throws {
        let a = Vocab(word: "고맙습니다", meaning: "Danke")
        a.meaningsByLanguage = ["en": "thanks"]
        let b = Vocab(word: "감사합니다", meaning: "Vielen Dank")
        b.meaningsByLanguage = ["en": "Thanks"]
        let c = Vocab(word: "땡큐", meaning: "Danke") // ohne EN → Fallback „Danke"
        [a, b, c].forEach { context.insert($0) }
        let all = [a, b, c]
        let items = PracticeSession.buildItems(
            from: all, distractorPool: all,
            config: PracticeConfig(direction: .meaningToWord, modes: [.writing], meaningLanguage: "en")
        )
        let itemA = try XCTUnwrap(items.first { $0.vocab.id == a.id })
        XCTAssertEqual(itemA.synonymWords, ["감사합니다"])
        let itemC = try XCTUnwrap(items.first { $0.vocab.id == c.id })
        XCTAssertTrue(itemC.synonymWords.isEmpty)
    }
}
