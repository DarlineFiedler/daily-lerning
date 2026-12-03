@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft, dass „Alles zurücksetzen" die Widget-Daten außerhalb des Stores abräumt (Issue #200):
/// leerer Snapshot, leere Antwort-Queue, zurückgesetzte Refresh-Marker. Getestet wird
/// `AppReset.clearTransientState(sessionStore:)` statt des vollen `factoryReset`, der im Test-Host auch
/// App-Group-Defaults, Erinnerungen und Badge abräumen würde.
@MainActor
final class AppResetTests: XCTestCase {

    override func setUp() {
        super.setUp()
        WidgetResultQueue.clear()
    }

    override func tearDown() {
        WidgetResultQueue.clear()
        WidgetSnapshot.empty.save()
        WidgetSnapshotWriter.resetCache()
        AppContentRefresh.lastActiveRefreshDay = nil
        super.tearDown()
    }

    /// Eine noch gehaltene „Heute"-Session wird freigegeben – sonst führte der Deep-Link
    /// `dailyhangul://session` nach dem Reset in eine Runde über gelöschte Vokabeln.
    func testReleasesActiveSession() {
        let container = PersistenceController.makeContainer(inMemory: true)
        let context = container.mainContext
        let vocab = Vocab(word: "단어", meaning: "Wort")
        context.insert(vocab)
        // Leere Nur-Lückentext-Runde: bei `total == 0` fordert der Store keine Live Activity an.
        let session = PracticeSession(vocabs: [vocab], distractorPool: [vocab],
                                      config: PracticeConfig(modes: [.cloze]), context: context)
        let store = ActiveSessionStore()
        store.begin(session, resumable: true)
        XCTAssertNotNil(store.active)

        AppReset.clearTransientState(sessionStore: store)

        XCTAssertNil(store.active)
    }

    /// Alte Wörter verschwinden aus dem Widget-Snapshot und alte Widget-Antworten aus der Queue.
    func testClearsSnapshotAndQueue() {
        let word = WidgetWord(id: UUID(), word: "가다", meaning: "gehen")
        WidgetSnapshot(words: [word], settings: WidgetSettings(), generatedAt: .now).save()
        WidgetResultQueue.append(PendingWidgetResult(wordID: word.id, correct: true, date: .now))
        XCTAssertFalse(WidgetSnapshot.load().words.isEmpty)
        XCTAssertFalse(WidgetResultQueue.load().isEmpty)

        AppReset.clearTransientState(sessionStore: ActiveSessionStore())

        XCTAssertTrue(WidgetSnapshot.load().words.isEmpty)
        XCTAssertTrue(WidgetResultQueue.load().isEmpty)
    }

    /// Der Vordergrund-Refresh-Marker wird vergessen, damit der nächste `onAppActive` voll auffrischt.
    func testResetsActiveRefreshDay() {
        AppContentRefresh.lastActiveRefreshDay = Calendar.current.startOfDay(for: .now)

        AppReset.clearTransientState(sessionStore: ActiveSessionStore())

        XCTAssertNil(AppContentRefresh.lastActiveRefreshDay)
    }

    /// Der Inhalts-Cache des Snapshot-Writers wird vergessen: Ein Refresh mit identischem
    /// Inhalt schreibt danach wieder, statt als redundant übersprungen zu werden.
    func testResetsSnapshotWriterCache() {
        WidgetSnapshotWriter.refresh(activeVocabs: [])
        XCTAssertFalse(WidgetSnapshotWriter.refresh(activeVocabs: []))

        AppReset.clearTransientState(sessionStore: ActiveSessionStore())

        XCTAssertTrue(WidgetSnapshotWriter.refresh(activeVocabs: []))
    }
}
