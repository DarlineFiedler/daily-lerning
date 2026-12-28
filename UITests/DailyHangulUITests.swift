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

    /// Ein Tipp auf die Gieß-Karte startet die Runde sofort, ohne Konfigurationsschritt (#259).
    func testWaterCardStartsRoundWithOneTap() {
        let app = launch(["-uiTestSeed"])
        tapButton(app, "garden.waterCard", until: "screen.practiceSession")
    }

    /// „Anpassen" auf der Gieß-Karte öffnet erst die Konfiguration, startet aber keine Runde (#259).
    func testWaterCardCustomizeOpensConfig() {
        let app = launch(["-uiTestSeed"])
        tapButton(app, "garden.waterCard.customize", until: "screen.review")
        XCTAssertFalse(element(app, "screen.practiceSession").exists,
                       "Über „Anpassen“ sollte noch keine Runde laufen.")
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
}
