@testable import DailyHangul
import XCTest

/// Tagesportion (#258): Home-Karte, Badge und Runde zeigen nur eine feste Anzahl Wörter
/// pro Tag statt des ganzen, mit dem Wortschatz wachsenden Rückstands.
final class DailyPortionTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Wort mit Status; `daysAgo` = letzte Übung vor so vielen Tagen (0 = heute, nil = nie).
    private func word(_ status: LearningStatus, daysAgo: Int? = nil, name: String = "가") -> Vocab {
        let vocab = Vocab(word: name, meaning: "a")
        if status != .new { vocab.setStatusManually(status) }
        vocab.lastPracticedAt = daysAgo.flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: now) }
        return vocab
    }

    private func words(_ count: Int, _ status: LearningStatus, daysAgo: Int? = nil) -> [Vocab] {
        (0 ..< count).map { _ in word(status, daysAgo: daysAgo) }
    }

    // MARK: - Portionsgröße

    func testPortionCapsOpenWords() {
        let portion = DailyPlan.portion(from: words(25, .learning, daysAgo: 2), size: 10, now: now)
        XCTAssertEqual(portion.state, .open)
        XCTAssertEqual(portion.words.count, 10)
    }

    func testFewerOpenWordsThanPortion() {
        let portion = DailyPlan.portion(from: words(3, .learned, daysAgo: 1), size: 10, now: now)
        XCTAssertEqual(portion.state, .open)
        XCTAssertEqual(portion.words.count, 3)
    }

    func testWordsHandledTodayCountTowardsPortion() {
        let vocabs = words(4, .learning, daysAgo: 0) + words(20, .learning, daysAgo: 3)
        let portion = DailyPlan.portion(from: vocabs, size: 10, now: now)
        XCTAssertEqual(portion.words.count, 6)
        XCTAssertTrue(portion.words.allSatisfy { $0.lastPracticedAt.map { !Calendar.current.isDate($0, inSameDayAs: now) } ?? true })
    }

    func testPortionDoneOffersBonusRound() {
        let vocabs = words(10, .learned, daysAgo: 0) + words(15, .learning, daysAgo: 1)
        let portion = DailyPlan.portion(from: vocabs, size: 10, now: now)
        XCTAssertEqual(portion.state, .portionDone)
        XCTAssertTrue(portion.words.isEmpty)
        XCTAssertEqual(portion.bonusWords.count, 10)
    }

    func testBonusRoundSmallerWhenFewWordsLeft() {
        let vocabs = words(12, .learning, daysAgo: 0) + words(3, .learned, daysAgo: 1)
        let portion = DailyPlan.portion(from: vocabs, size: 10, now: now)
        XCTAssertEqual(portion.state, .portionDone)
        XCTAssertEqual(portion.bonusWords.count, 3)
    }

    func testAllDoneWhenNothingOpen() {
        let portion = DailyPlan.portion(from: words(3, .learning, daysAgo: 0), size: 10, now: now)
        XCTAssertEqual(portion.state, .allDone)
        XCTAssertTrue(portion.bonusWords.isEmpty)
    }

    func testNoneWithOnlyNewWords() {
        XCTAssertEqual(DailyPlan.portion(from: words(5, .new), size: 10, now: now).state, .none)
        XCTAssertEqual(DailyPlan.portion(from: [], size: nil, now: now).state, .none)
    }

    func testUnlimitedPortionKeepsWholeBacklog() {
        let vocabs = words(5, .learning, daysAgo: 0) + words(30, .learned, daysAgo: 4)
        let portion = DailyPlan.portion(from: vocabs, size: nil, now: now)
        XCTAssertEqual(portion.state, .open)
        XCTAssertEqual(portion.words.count, 30)
        XCTAssertEqual(portion.bonusWords.count, 30)
        XCTAssertEqual(DailyPlan.portion(from: words(2, .learned, daysAgo: 0), size: nil, now: now).state, .allDone)
    }

    func testArchivedGroupsDoNotCount() {
        let archived = VocabGroup(name: "Archiv", isArchived: true)
        let paused = words(5, .learning, daysAgo: 0)
        paused.forEach { $0.group = archived }
        let portion = DailyPlan.portion(from: paused + words(8, .learning, daysAgo: 1), size: 5, now: now)
        // Heute geübte Wörter aus pausierten Gruppen füllen die Portion nicht.
        XCTAssertEqual(portion.words.count, 5)
    }

    // MARK: - Reihenfolge

    func testLearningTierBeforeLearnedThenLongestUnpracticedFirst() {
        let learnedOld = word(.learned, daysAgo: 30, name: "learnedOld")
        let learningRecent = word(.learning, daysAgo: 1, name: "learningRecent")
        let almostNever = word(.almostLearned, name: "almostNever")
        let learningOld = word(.learning, daysAgo: 5, name: "learningOld")
        let learnedRecent = word(.learned, daysAgo: 2, name: "learnedRecent")
        let portion = DailyPlan.portion(
            from: [learnedOld, learningRecent, almostNever, learningOld, learnedRecent], size: 4, now: now
        )
        XCTAssertEqual(portion.words.map(\.word), ["almostNever", "learningOld", "learningRecent", "learnedOld"])
    }

    func testTieBreakIndependentOfInputOrder() {
        let vocabs = (0 ..< 12).map { word(.learning, name: "w\($0)") }
        let forward = DailyPlan.portion(from: vocabs, size: 5, now: now).words.map(\.id)
        let backward = DailyPlan.portion(from: vocabs.reversed(), size: 5, now: now).words.map(\.id)
        XCTAssertEqual(forward, backward)
    }

    // MARK: - Badge / Zähler

    func testOpenWordCountRespectsPortion() {
        let vocabs = words(2, .learning, daysAgo: 0) + words(40, .learned, daysAgo: 1)
        XCTAssertEqual(DailyPlan.openWordCount(from: vocabs, portionSize: 10, now: now), 8)
        XCTAssertEqual(DailyPlan.openWordCount(from: vocabs, portionSize: nil, now: now), 40)
    }

    // MARK: - Einstellung

    func testStoredSizeDefaultsAndAllOption() throws {
        let suite = "DailyPortionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(DailyPortion.stored(in: defaults), DailyPortion.defaultSize)
        defaults.set(0, forKey: DailyPortion.key)
        XCTAssertNil(DailyPortion.stored(in: defaults))
        defaults.set(20, forKey: DailyPortion.key)
        XCTAssertEqual(DailyPortion.stored(in: defaults), 20)
    }

    func testRawRoundTrip() {
        XCTAssertNil(DailyPortion.size(from: 0))
        XCTAssertNil(DailyPortion.size(from: -3))
        XCTAssertEqual(DailyPortion.size(from: 5), 5)
        // Werte außerhalb der Optionen rasten auf die nächste Option ein.
        XCTAssertEqual(DailyPortion.size(from: 1), 5)
        XCTAssertEqual(DailyPortion.size(from: 14), 10)
        XCTAssertEqual(DailyPortion.size(from: 99), 20)
        XCTAssertEqual(DailyPortion.normalizedRaw(-1), 0)
        XCTAssertEqual(DailyPortion.normalizedRaw(16), 20)
        XCTAssertEqual(DailyPortion.raw(from: nil), 0)
        XCTAssertEqual(DailyPortion.raw(from: 10), 10)
        XCTAssertEqual(DailyPortion.options.map(DailyPortion.raw(from:)), [5, 10, 20, 0])
    }

    // MARK: - Home-Karte

    func testWaterCardContentPerState() {
        let open = WaterCardContent(portion: DailyPlan.portion(from: words(25, .learning, daysAgo: 1), size: 10, now: now))
        XCTAssertEqual(open.badge, "10")
        XCTAssertTrue(open.isTappable)
        XCTAssertTrue(open.showsCustomize)
        XCTAssertEqual(open.subtitle, L("garden.water.subtitle", 10, 5))
        // Plural (stringsdict): nie „1 Wörter" / „1 words".
        let single = L("garden.water.subtitle", 1, 1)
        XCTAssertTrue(single.contains("1"))
        XCTAssertFalse(single.contains("1 Wörter") || single.contains("1 words"))
        XCTAssertFalse(single.contains("%"))

        let done = WaterCardContent(portion: DailyPlan.portion(
            from: words(10, .learning, daysAgo: 0) + words(4, .learning, daysAgo: 1), size: 10, now: now
        ))
        XCTAssertEqual(done.badge, "✓")
        XCTAssertTrue(done.isTappable)
        XCTAssertEqual(done.title, L("garden.water.done.title"))
        XCTAssertEqual(done.subtitle, L("garden.water.done.bonus", 4))

        let none = WaterCardContent(portion: DailyPlan.portion(from: [], size: 10, now: now))
        XCTAssertFalse(none.isTappable)
        XCTAssertFalse(none.showsCustomize)
        XCTAssertEqual(none.title, L("garden.water.none.title"))
    }

    /// Bei pausierter Runde setzt die Karte die Runde fort; „Anpassen" würde nichts bewirken
    /// und wird daher ausgeblendet (#259).
    func testWaterCardHidesCustomizeWhileRoundIsPaused() {
        let portion = DailyPlan.portion(from: words(25, .learning, daysAgo: 1), size: 10, now: now)
        let paused = WaterCardContent(portion: portion, hasPausedRound: true)
        XCTAssertTrue(paused.isTappable)
        XCTAssertFalse(paused.showsCustomize)
    }

    func testEstimatedMinutes() {
        XCTAssertEqual(WaterCardContent.estimatedMinutes(0), 1)
        XCTAssertEqual(WaterCardContent.estimatedMinutes(1), 1)
        XCTAssertEqual(WaterCardContent.estimatedMinutes(5), 3)
        XCTAssertEqual(WaterCardContent.estimatedMinutes(10), 5)
    }
}
