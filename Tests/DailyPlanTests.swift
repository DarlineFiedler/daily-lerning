@testable import DailyHangul
import XCTest

final class DailyPlanTests: XCTestCase {

    /// Erzeugt ein Wort mit gesetztem Status; optional als „heute bereits bearbeitet".
    private func word(_ status: LearningStatus, handledToday: Bool = false) -> Vocab {
        let vocab = Vocab(word: "가", meaning: "a")
        if status != .new { vocab.setStatusManually(status) }
        vocab.lastPracticedAt = handledToday ? .now : nil
        return vocab
    }

    func testLearnTierWhenLearningWordsAreOpen() {
        let result = DailyPlan.today(from: [word(.learning), word(.learned)])
        XCTAssertEqual(result.kind, .learn)
        XCTAssertEqual(result.words.count, 1)
    }

    func testAlmostLearnedCountsAsLearnTier() {
        let result = DailyPlan.today(from: [word(.almostLearned)])
        XCTAssertEqual(result.kind, .learn)
    }

    func testReviewFallbackWhenOnlyLearnedOpen() {
        // Lern-Wort ist heute schon erledigt → fällt auf „wiederholen" (gelernte Wörter) zurück.
        let result = DailyPlan.today(from: [word(.learning, handledToday: true), word(.learned)])
        XCTAssertEqual(result.kind, .review)
        XCTAssertEqual(result.words.count, 1)
    }

    func testDoneWhenEverythingHandledToday() {
        let result = DailyPlan.today(from: [
            word(.learning, handledToday: true),
            word(.learned, handledToday: true)
        ])
        XCTAssertEqual(result.kind, .done)
        XCTAssertTrue(result.words.isEmpty)
    }

    func testNoneWhenOnlyNewWords() {
        let result = DailyPlan.today(from: [word(.new), word(.new)])
        XCTAssertEqual(result.kind, .none)
    }

    func testNoneWhenEmpty() {
        XCTAssertEqual(DailyPlan.today(from: []).kind, .none)
    }

    func testHandledTodayDropsFromOpenList() {
        let open = word(.learning)
        let result = DailyPlan.today(from: [word(.learning, handledToday: true), open])
        XCTAssertEqual(result.kind, .learn)
        XCTAssertEqual(result.words.map(\.id), [open.id])
    }

    // MARK: - Archivierte Gruppen (#197)

    private func word(_ status: LearningStatus, in group: VocabGroup?, handledToday: Bool = false) -> Vocab {
        let vocab = word(status, handledToday: handledToday)
        vocab.group = group
        return vocab
    }

    func testArchivedGroupWordsAreExcludedFromToday() {
        let active = VocabGroup(name: "Aktiv")
        let archived = VocabGroup(name: "Archiv", isArchived: true)
        let open = word(.learning, in: active)
        let result = DailyPlan.today(from: [open, word(.learning, in: archived), word(.learned, in: archived)])
        XCTAssertEqual(result.kind, .learn)
        XCTAssertEqual(result.words.map(\.id), [open.id])
    }

    func testOnlyArchivedWordsOpenYieldsNone() {
        let archived = VocabGroup(name: "Archiv", isArchived: true)
        let result = DailyPlan.today(from: [word(.learning, in: archived), word(.learned, in: archived)])
        XCTAssertEqual(result.kind, .none)
        XCTAssertTrue(result.words.isEmpty)
    }

    func testOnlyArchivedWordsOpenWithActiveHandledYieldsDone() {
        let active = VocabGroup(name: "Aktiv")
        let archived = VocabGroup(name: "Archiv", isArchived: true)
        let result = DailyPlan.today(from: [
            word(.learning, in: active, handledToday: true),
            word(.learning, in: archived)
        ])
        XCTAssertEqual(result.kind, .done)
        XCTAssertTrue(result.words.isEmpty)
    }

    func testOpenWordCountIgnoresArchivedGroups() {
        let active = VocabGroup(name: "Aktiv")
        let archived = VocabGroup(name: "Archiv", isArchived: true)
        let count = DailyPlan.openWordCount(from: [
            word(.learning, in: active),
            word(.learned, in: archived),
            word(.almostLearned, in: archived)
        ], portionSize: nil)
        XCTAssertEqual(count, 1)
    }

    func testWordsWithoutGroupStillCount() {
        let result = DailyPlan.today(from: [word(.learning, in: nil)])
        XCTAssertEqual(result.kind, .learn)
        XCTAssertEqual(result.words.count, 1)
    }
}
