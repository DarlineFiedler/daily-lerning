@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft, dass der app-weite Session-Speicher eine leere „Heute"-Runde beim Schließen
/// wieder freigibt (Issue #191: Nur-Lückentext ohne passende Sätze war eine Sackgasse).
/// Nur leere Sessions verwenden: bei `total == 0` fordert der Store keine Live Activity an.
@MainActor
final class ActiveSessionStoreTests: XCTestCase {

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

    /// Nur-Lückentext-Runde über ein Wort ohne Beispielsatz → keine abfragbare Karte.
    private func makeEmptyClozeSession() -> PracticeSession {
        let vocab = Vocab(word: "단어", meaning: "Wort")
        context.insert(vocab)
        return PracticeSession(vocabs: [vocab], distractorPool: [vocab],
                               config: PracticeConfig(modes: [.cloze]), context: context)
    }

    func testEmptyClozeSessionHasNoItems() {
        let session = makeEmptyClozeSession()
        XCTAssertTrue(session.isClozeOnly)
        XCTAssertEqual(session.total, 0)
    }

    func testFinishReleasesEmptyResumableSession() {
        let store = ActiveSessionStore()
        let session = makeEmptyClozeSession()
        store.begin(session, resumable: true)
        XCTAssertTrue(store.active === session)

        store.finish(session)
        XCTAssertNil(store.active, "Nach dem Schließen darf „Heute“ nicht wieder im Leerzustand landen")
    }

    func testNonResumableSessionIsNotActive() {
        let store = ActiveSessionStore()
        store.begin(makeEmptyClozeSession(), resumable: false)
        XCTAssertNil(store.active)
    }

    func testFinishOfOtherSessionKeepsActiveSession() {
        let store = ActiveSessionStore()
        let session = makeEmptyClozeSession()
        store.begin(session, resumable: true)

        store.finish(makeEmptyClozeSession())
        XCTAssertTrue(store.active === session)
    }

    func testFinishWithoutArgumentReleasesActiveSession() {
        let store = ActiveSessionStore()
        store.begin(makeEmptyClozeSession(), resumable: true)
        store.finish()
        XCTAssertNil(store.active)
    }
}
