import XCTest

/// End-to-End-Flows über die echte App (XCUITest). Bewusst identifier-basiert und damit
/// lokalisierungs-unabhängig: geprüft wird die Verdrahtung UI ↔ Navigation ↔ Persistenz,
/// die reine Unit-Tests nicht abdecken. Die App bietet dafür Debug-Startargumente
/// (`-uiTestSeed` seedet Beispieldaten & überspringt das Onboarding; weitere Args öffnen
/// gezielt einzelne Screens – siehe RootView).
final class DailyHangulUITests: XCTestCase {

    private let timeout: TimeInterval = 15

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Startet die App mit den gegebenen Startargumenten.
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout),
                      "Die App sollte nach dem Start im Vordergrund laufen.")
        return app
    }

    /// Findet ein Element über seinen Accessibility-Identifier, egal welchen Typs
    /// (Screens/Container sind je nach SwiftUI-Aufbau Button/Other/…).
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    /// Tippt einen Button über seinen Identifier und wiederholt den Tap, bis das Zielelement
    /// erscheint. Buttons werden bewusst als `.buttons` adressiert – über die generische
    /// `.any`-Abfrage lassen sich interaktive Elemente für `tap()` nicht zuverlässig auflösen.
    /// Der Retry ist nötig, weil `RootView.task` direkt nach dem Start (Seed, Onboarding → Shell,
    /// FAB-Fälligkeitslabel) die Oberfläche noch umbaut – ein Tap auf ein zwar existierendes,
    /// aber noch nicht bedienbares Element verpufft dann sporadisch (#164). Jeder Retry wird als
    /// Activity im Testergebnis vermerkt, damit ein wiederholt nötiger Zweit-Tap auffällt.
    private func tapButton(_ app: XCUIApplication, _ id: String, until targetID: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: timeout),
                      "Button '\(id)' sollte vorhanden sein.", file: file, line: line)
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"),
                                                 object: button)
        guard XCTWaiter.wait(for: [hittable], timeout: timeout) == .completed else {
            XCTFail("Button '\(id)' wurde nicht bedienbar (isHittable).", file: file, line: line)
            return
        }

        let target = element(app, targetID)
        XCTAssertFalse(target.exists, "'\(targetID)' sollte vor dem Tap auf '\(id)' noch nicht sichtbar sein.",
                       file: file, line: line)
        // Erster Tap mit großzügigem Timeout, damit ein langsamer Übergang keinen Zweit-Tap auslöst.
        button.tap()
        if target.waitForExistence(timeout: 10) { return }
        for attempt in 2 ... 3 where button.isHittable {
            XCTContext.runActivity(named: "Retry \(attempt): Tap auf '\(id)' (#164)") { _ in button.tap() }
            if target.waitForExistence(timeout: 5) { return }
        }
        XCTFail("Nach Tap auf '\(id)' sollte '\(targetID)' erscheinen.", file: file, line: line)
    }

    private func assertExists(_ app: XCUIApplication, _ id: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(app, id).waitForExistence(timeout: timeout),
                      "Element '\(id)' sollte sichtbar sein.", file: file, line: line)
    }

    /// Wartet, bis ein Element verschwunden ist (z. B. eine gelöschte Zeile).
    private func assertDisappears(_ element: XCUIElement, _ message: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed, message, file: file, line: line)
    }

    /// Ersetzt den Inhalt eines Textfelds. Getippt wird an den rechten Rand, damit der Cursor
    /// hinter dem vorhandenen Text steht und die Löschtasten wirklich alles entfernen; ein
    /// leeres Feld meldet als `value` seinen Platzhalter, der wird nicht „gelöscht".
    private func replaceText(in field: XCUIElement, with text: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: timeout), .completed,
                       "Textfeld sollte bedienbar sein.", file: file, line: line)
        // Fokus ausdrücklich herstellen: während einer Sheet-Animation verpufft ein Tap sonst.
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 1 ... 3 {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)],
                              timeout: 3) == .completed { break }
        }
        let current = field.value as? String ?? ""
        if !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
        // Unter Last kommt die Eingabe verzögert an – auf den Endwert warten statt sofort zu prüfen.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: timeout), .completed,
                       "Feld sollte genau '\(text)' enthalten, ist aber '\(field.value as? String ?? "")'.",
                       file: file, line: line)
    }

    /// Tippt „Speichern" im Editor genau einmal (nicht idempotent) – erst wenn der Button
    /// aktiv ist: Der Feldwert kann sich vor dem Neu-Rendern der Toolbar (`canSave`) ändern.
    private func tapSaveOnce(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let save = app.buttons["vocabEdit.save"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: timeout), .completed,
                       "Speichern sollte aktiv sein.", file: file, line: line)
        save.tap()
    }

    /// Scrollt die Liste, bis das Element existiert und bedienbar ist. Neue Wörter stehen am
    /// Ende des Beets (Sortierung nach Anlagedatum) und können unterhalb des sichtbaren
    /// Bereichs liegen – die LazyVStack baut sie dann noch gar nicht.
    private func scrollUntilHittable(_ target: XCUIElement, in scrollView: XCUIElement,
                                     file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0 ..< 10 {
            if target.waitForExistence(timeout: 2), target.isHittable { return }
            scrollView.swipeUp()
        }
        XCTFail("Element sollte nach dem Scrollen sichtbar sein: \(target)", file: file, line: line)
    }

    /// Wartet auf ein bedienbares Element unter mehreren gleichnamigen Treffern (z. B. ein
    /// Dialog-Button, der im Baum doppelt auftaucht) und gibt es zurück.
    private func firstHittable(_ query: XCUIElementQuery, _ message: String,
                               file: StaticString = #filePath, line: UInt = #line) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let hit = query.allElementsBoundByIndex.first(where: \.isHittable) { return hit }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTFail(message, file: file, line: line)
        return nil
    }

    /// App startet und zeigt das Garten-Gerüst (kein Crash, bediente Navigation).
    func testAppLaunchesWithGardenShell() {
        let app = launch(["-uiTestSeed"])
        assertExists(app, "screen.garden")
        XCTAssertTrue(app.buttons["practiceFAB"].waitForExistence(timeout: timeout),
                      "Der Üben-FAB sollte in der Tab-Leiste sichtbar sein.")
    }

    /// Tab-Navigation: Garten → Ich → zurück zu Garten, jeweils der richtige Screen.
    func testTabNavigationSwitchesScreens() {
        let app = launch(["-uiTestSeed"])
        assertExists(app, "screen.garden")

        tapButton(app, "tabButton.me", until: "screen.me")
        tapButton(app, "tabButton.garden", until: "screen.garden")
    }

    /// Der zentrale Üben-FAB öffnet die Rundenkonfiguration (Sheet).
    func testPracticeFABOpensConfig() {
        let app = launch(["-uiTestSeed"])
        tapButton(app, "practiceFAB", until: "screen.practiceConfig")
    }

    /// Das Review-Startargument öffnet die Wiederholungs-Session.
    func testReviewDeepLinkShowsReviewScreen() {
        let app = launch(["-uiTestSeed", "-uiTestReview"])
        assertExists(app, "screen.review")
    }

    /// Das Ich-Tab-Startargument wählt direkt den Ich-Tab.
    func testMeTabLaunchArgumentSelectsMeTab() {
        let app = launch(["-uiTestSeed", "-uiTestMeTab"])
        assertExists(app, "screen.me")
    }

    /// Vollständiger Reset wischt alle Daten und führt zurück zum Onboarding – prüft den
    /// Reset-Pfad end-to-end (statt nur der reinen AppReset-Logik im Unit-Test).
    func testFactoryResetReturnsToOnboarding() {
        let app = launch(["-uiTestSeed", "-uiTestReset"])
        assertExists(app, "screen.onboarding")
    }

    /// Wichtigster Datenpfad (#184): Vokabel im Beet anlegen → erscheint in der Liste,
    /// bearbeiten → geänderte Bedeutung sichtbar, löschen → verschwunden.
    func testVocabCreateEditDelete() {
        let app = launch(["-uiTestSeed"])
        // Pro Lauf eindeutig (UUID-Präfix): Daten früherer, abgebrochener Läufe können auf demselben
        // Simulator überleben (App-Group-Daten bleiben bei Deinstallation erhalten). So weder
        // Kollision mit einer Altzeile noch Dubletten-Dialog.
        let word = "테스트" + UUID().uuidString.prefix(8)
        let rowID = "vocabRow.\(word)"
        let list = element(app, "screen.groupDetail")
        let editor = element(app, "screen.vocabEdit")

        // Das Beet steht unter Gieß-/Challenge-Karte – auf kleinen Geräten erst hinscrollen.
        scrollUntilHittable(app.buttons["bed.Verben"], in: element(app, "screen.garden"))
        tapButton(app, "bed.Verben", until: "screen.groupDetail")

        // Anlegen – Speichern genau einmal tippen (nicht idempotent, daher kein Retry-Helfer).
        tapButton(app, "groupDetail.addVocab", until: "screen.vocabEdit")
        replaceText(in: app.textFields["vocabEdit.word"], with: word)
        replaceText(in: app.textFields["vocabEdit.meaning"], with: "Testbedeutung")
        tapSaveOnce(app)
        assertDisappears(editor, "Der Editor sollte nach dem Speichern schließen.")
        let row = element(app, rowID)
        scrollUntilHittable(row, in: list)
        XCTAssertTrue(row.staticTexts["Testbedeutung"].waitForExistence(timeout: timeout),
                      "Die neue Vokabel sollte mit ihrer Bedeutung in der Liste stehen.")

        // Bearbeiten
        row.staticTexts[word].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: timeout), "Tap auf die Zeile sollte den Editor öffnen.")
        replaceText(in: app.textFields["vocabEdit.meaning"], with: "Geändert")
        tapSaveOnce(app)
        // Erst warten, bis das Sheet ganz zu ist – ein Long-Press während der Schließ-Animation
        // öffnet das Kontextmenü sonst nicht.
        assertDisappears(editor, "Der Editor sollte nach dem Speichern schließen.")
        scrollUntilHittable(row, in: list)
        XCTAssertTrue(row.staticTexts["Geändert"].waitForExistence(timeout: timeout),
                      "Die geänderte Bedeutung sollte in der Liste sichtbar sein.")
        XCTAssertFalse(row.staticTexts["Testbedeutung"].exists,
                       "Die alte Bedeutung sollte nach dem Bearbeiten verschwunden sein.")

        // Löschen (Kontextmenü → Bestätigung)
        let deleteItem = app.buttons["vocabMenu.delete"]
        // Kein weiterer Long-Press, solange schon ein Menü offen ist (es animiert evtl. noch).
        for attempt in 1 ... 3 where !deleteItem.exists && !app.collectionViews.firstMatch.exists {
            XCTContext.runActivity(named: "Long-Press \(attempt) auf die Zeile") { _ in
                row.staticTexts[word].firstMatch.press(forDuration: 1.2)
            }
            _ = deleteItem.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(deleteItem.exists, "Kontextmenü sollte „Löschen“ anbieten.")
        deleteItem.tap()
        // Der Bestätigungs-Button taucht im Baum doppelt auf – auf den bedienbaren warten.
        guard let confirm = firstHittable(app.buttons.matching(identifier: "vocab.deleteConfirm"),
                                          "Löschen sollte einen bedienbaren Bestätigungs-Button zeigen.")
        else { return }
        confirm.tap()
        assertDisappears(row, "Die gelöschte Vokabel sollte aus der Liste verschwinden.")
    }
}
