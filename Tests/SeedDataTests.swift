@testable import DailyHangul
import SwiftData
import XCTest

/// Prüft die einmalige Alt-Seed-Bereinigung (`SeedData`): Sie darf nur die unveränderten
/// Original-Beispielgruppen löschen und nach „Alles zurücksetzen" nicht erneut laufen (#204).
@MainActor
final class SeedDataTests: XCTestCase {

    private let suiteName = "test.seeddata.defaults"
    private let legacySuiteName = "test.seeddata.legacy"

    private var container: ModelContainer!
    private var context: ModelContext!
    private var defaults: UserDefaults!
    private var legacyDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        container = PersistenceController.makeContainer(inMemory: true)
        context = container.mainContext
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        legacyDefaults = UserDefaults(suiteName: legacySuiteName)
        legacyDefaults.removePersistentDomain(forName: legacySuiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        legacyDefaults.removePersistentDomain(forName: legacySuiteName)
        defaults = nil
        legacyDefaults = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Helpers

    @discardableResult
    private func makeGroup(_ name: String, color: String, words: [String]) -> VocabGroup {
        let group = VocabGroup(name: name, colorHex: color)
        context.insert(group)
        for word in words {
            context.insert(Vocab(word: word, meaning: "m", group: group))
        }
        try? context.save()
        return group
    }

    private func groupNames() throws -> [String] {
        try context.fetch(FetchDescriptor<VocabGroup>()).map(\.name).sorted()
    }

    private func runCleanup() {
        SeedData.removeLegacySeedIfNeeded(from: context, defaults: defaults, legacyDefaults: legacyDefaults)
    }

    // MARK: - Tests

    func testRemovesUnchangedLegacyGroupsAndSetsFlag() throws {
        makeGroup("Verben", color: "#22C55E", words: ["가다", "먹다", "마시다", "보다"])
        makeGroup("Essen", color: "#F97316", words: ["사과", "밥"])

        runCleanup()

        XCTAssertEqual(try groupNames(), [])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Vocab>()), 0)
        XCTAssertTrue(defaults.bool(forKey: SeedData.removedFlagKey))
    }

    func testKeepsEmptyGroupWithLegacyName() throws {
        makeGroup("Verben", color: "#22C55E", words: [])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Verben"])
    }

    func testKeepsOwnGroupWithLegacyWordsButDifferentColor() throws {
        makeGroup("Essen", color: "#3B82F6", words: ["김치", "밥", "물"])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Essen"])
    }

    func testKeepsLegacyGroupWithAddedOwnWord() throws {
        makeGroup("Verben", color: "#22C55E", words: ["가다", "공부하다"])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Verben"])
    }

    func testKeepsGroupWhoseWordsBelongToTheOtherLegacyGroup() throws {
        makeGroup("Verben", color: "#22C55E", words: ["김치"])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Verben"])
    }

    /// Reset-Szenario: Die App-Group-Suite ist geleert, das Flag in `.standard` überlebt.
    func testDoesNothingWhenFlagAlreadySet() throws {
        defaults.set(true, forKey: SeedData.removedFlagKey)
        makeGroup("Essen", color: "#F97316", words: ["김치", "밥", "물"])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Essen"])
    }

    func testAdoptsLegacyFlagFromAppGroupWithoutDeleting() throws {
        legacyDefaults.set(true, forKey: SeedData.removedFlagKey)
        makeGroup("Verben", color: "#22C55E", words: ["가다"])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Verben"])
        XCTAssertTrue(defaults.bool(forKey: SeedData.removedFlagKey))
    }

    func testRunsOnlyOnce() throws {
        runCleanup()
        makeGroup("Verben", color: "#22C55E", words: ["가다"])

        runCleanup()

        XCTAssertEqual(try groupNames(), ["Verben"])
    }
}
