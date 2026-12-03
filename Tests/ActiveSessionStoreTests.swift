@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft, dass der app-weite Session-Speicher Runden beim Schließen bzw. Wegwischen
/// wieder freigibt (Issue #191: leere Nur-Lückentext-Runde; Issue #193: Sheet wegwischen)
/// und nach „Neu starten" die Live Activity wieder aufnimmt (Issue #211).
/// Im Test-Simulator schlägt die Live-Activity-Anfrage ggf. fehl (`try?`); die
/// Freigabe-Logik des Stores ist davon unabhängig.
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

    /// Runde über ein Wort im Karteikarten-Modus → genau eine abfragbare Karte.
    private func makeSingleCardSession() -> PracticeSession {
        let vocab = Vocab(word: "나무", meaning: "Baum")
        context.insert(vocab)
        return PracticeSession(vocabs: [vocab], distractorPool: [vocab],
                               config: PracticeConfig(modes: [.review]), context: context)
    }

    // MARK: - leave (Issue #193)

    func testLeaveReleasesEmptyResumableSession() {
        let store = ActiveSessionStore()
        let session = makeEmptyClozeSession()
        store.begin(session, resumable: true)

        store.leave(session, resumable: true)
        XCTAssertNil(store.active)
    }

    func testLeaveReleasesFinishedResumableSession() {
        let store = ActiveSessionStore()
        let session = makeSingleCardSession()
        store.begin(session, resumable: true)
        session.submit(correct: true)
        XCTAssertTrue(session.isFinished)
        store.complete(session)

        store.leave(session, resumable: true)
        XCTAssertNil(store.active, "Weggewischte Zusammenfassung darf „Heute“ nicht am nächsten Tag wieder öffnen")
    }

    func testLeaveKeepsRunningResumableSession() {
        let store = ActiveSessionStore()
        let session = makeSingleCardSession()
        store.begin(session, resumable: true)
        XCTAssertFalse(session.isFinished)

        store.leave(session, resumable: true)
        XCTAssertTrue(store.active === session, "Laufende „Heute“-Runde bleibt über die Live Activity erreichbar")
        XCTAssertTrue(store.isTracking(session))
    }

    func testLeaveEndsRunningNonResumableSession() {
        let store = ActiveSessionStore()
        let session = makeSingleCardSession()
        store.begin(session, resumable: false)
        XCTAssertTrue(store.isTracking(session))

        store.leave(session, resumable: false)
        XCTAssertFalse(store.isTracking(session), "Live Activity einer weggewischten FAB-Runde muss enden")
        XCTAssertNil(store.active)
    }

    func testLeaveOfOtherSessionKeepsActiveSession() {
        let store = ActiveSessionStore()
        let session = makeSingleCardSession()
        store.begin(session, resumable: true)

        store.leave(makeEmptyClozeSession(), resumable: true)
        XCTAssertTrue(store.active === session)
        XCTAssertTrue(store.isTracking(session))
    }

    // MARK: - Neu starten (Issue #211)

    func testBeginAfterCompleteTracksRestartedSessionAgain() {
        let store = ActiveSessionStore()
        let session = makeSingleCardSession()
        store.begin(session, resumable: true)
        session.submit(correct: true)
        store.complete(session)
        XCTAssertFalse(store.isTracking(session))

        session.restart()
        store.begin(session, resumable: true)
        XCTAssertTrue(store.isTracking(session))
        XCTAssertTrue(store.active === session)
    }

    func testEndOrphanedActivitiesKeepsStoreState() {
        let store = ActiveSessionStore()
        let session = makeSingleCardSession()
        store.begin(session, resumable: true)

        store.endOrphanedActivities()
        XCTAssertTrue(store.active === session)
        XCTAssertTrue(store.isTracking(session))
    }

    /// Review-Fund zu #193: Eine weggewischte FAB-Runde darf eine pausierte „Heute"-Runde
    /// nicht mit freigeben.
    func testLeaveOfGroupRoundKeepsPausedResumableSession() {
        let store = ActiveSessionStore()
        let today = makeSingleCardSession()
        store.begin(today, resumable: true)
        store.leave(today, resumable: true) // mitten drin weggewischt → bleibt aktiv

        let group = makeSingleCardSession()
        store.begin(group, resumable: false)
        store.leave(group, resumable: false)

        XCTAssertTrue(store.active === today, "Pausierte „Heute“-Runde muss erhalten bleiben")
        XCTAssertFalse(store.isTracking(group))
    }

    func testFinishOfActiveSessionKeepsOtherTrackedSession() {
        let store = ActiveSessionStore()
        let today = makeSingleCardSession()
        store.begin(today, resumable: true)
        let group = makeSingleCardSession()
        store.begin(group, resumable: false)

        store.finish(today)
        XCTAssertNil(store.active)
        XCTAssertTrue(store.isTracking(group), "Live Activity der laufenden Gruppen-Runde bleibt")
    }
}
