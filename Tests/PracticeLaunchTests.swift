@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft die Runden-Factory, mit der `PracticeConfigView` die Session genau einmal
/// beim Start baut (Issue #208): richtiger Fall je Modus und stabile Identität.
@MainActor
final class PracticeLaunchTests: XCTestCase {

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

    private func makeVocabs(_ count: Int) -> [Vocab] {
        (0 ..< count).map { i in
            let v = Vocab(word: "단어\(i)", meaning: "Wort \(i)")
            context.insert(v)
            return v
        }
    }

    private func launch(_ config: PracticeConfig, level: TopikLevel? = nil, count: Int = 4) -> PracticeLaunch {
        let vocabs = makeVocabs(count)
        return .make(vocabs: vocabs, distractorPool: vocabs, config: config, examLevel: level, context: context)
    }

    /// Ohne Modus-Flag entsteht eine reguläre Übungsrunde mit den übergebenen Wörtern.
    func testDefaultBuildsPracticeSession() {
        guard case let .practice(session) = launch(PracticeConfig(modes: [.review])) else {
            return XCTFail("erwartet .practice")
        }
        XCTAssertEqual(session.total, 4)
    }

    /// Prüfungsmodus liefert `.exam` und reicht das TOPIK-Niveau durch.
    func testExamModeBuildsExamWithLevel() {
        guard case let .exam(session, level) = launch(PracticeConfig(modes: [.review], examMode: true),
                                                       level: .two) else {
            return XCTFail("erwartet .exam")
        }
        XCTAssertEqual(level, .two)
        XCTAssertEqual(session.total, 4)
    }

    /// Endgegner-Modus liefert einen Boss-Kampf über alle Wörter.
    func testBossModeBuildsBossSession() {
        guard case let .boss(session) = launch(PracticeConfig(modes: [.review], bossMode: true)) else {
            return XCTFail("erwartet .boss")
        }
        XCTAssertEqual(session.totalWords, 4)
    }

    /// Die Prüfung hat Vorrang vor dem Endgegner-Modus (wie bisher in der View).
    func testExamTakesPrecedenceOverBoss() {
        guard case .exam = launch(PracticeConfig(modes: [.review], bossMode: true, examMode: true)) else {
            return XCTFail("erwartet .exam")
        }
    }

    /// Die Identität hängt an der Session-Instanz: stabil für dieselbe Runde, neu je Start.
    func testIdentityFollowsSessionInstance() {
        let config = PracticeConfig(modes: [.review])
        let first = launch(config)
        let second = launch(config)
        XCTAssertEqual(first.id, first.id)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first, first)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, first, second]).count, 2)
        if case let .practice(session) = first {
            XCTAssertEqual(first.id, ObjectIdentifier(session))
        }
        guard case let .boss(boss) = launch(PracticeConfig(modes: [.review], bossMode: true)) else {
            return XCTFail("erwartet .boss")
        }
        XCTAssertEqual(PracticeLaunch.boss(boss).id, ObjectIdentifier(boss))
    }
}
