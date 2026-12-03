import SwiftUI

/// Sperrt die Eingaben einer frisch eingeblendeten Lernkarte kurz, bis sie fertig da
/// ist – verhindert, dass ein Tipp (etwa ein Doppel-Tipp auf „Weiter") versehentlich
/// schon die Antwort der nächsten Karte auslöst. Gemeinsam genutzt von Übung, Prüfung
/// und Endgegner (#203).
///
/// Muss *nach* `.id(...)` der Karte angehängt werden: So bleibt der State des Modifiers
/// über den Kartenwechsel erhalten, und `task(id:)` setzt die Sperre pro Karte neu.
struct CardInputArming<CardID: Equatable>: ViewModifier {
    let cardID: CardID

    @State private var armed = false

    /// Wie lange nach dem Kartenwechsel Eingaben ignoriert werden. Deckt den
    /// Standard-Übergang (~0,35 s) ab, bleibt aber für den Lernfluss unauffällig.
    /// (Berechnet, weil generische Typen keine gespeicherten statischen Properties erlauben.)
    private static var armDelay: Duration {
        .milliseconds(400)
    }

    func body(content: Content) -> some View {
        content
            // Blockiert nur die Karte selbst; umgebendes Scrollen bleibt möglich.
            .allowsHitTesting(armed)
            .task(id: cardID) {
                armed = false
                // Bei erneutem Kartenwechsel wird dieser Task abgebrochen; dann darf er
                // die Sperre der neuen Karte nicht vorzeitig aufheben.
                do {
                    try await Task.sleep(for: Self.armDelay)
                    armed = true
                } catch {}
            }
    }
}

extension View {
    /// Nimmt Eingaben auf dieser Karte erst kurz nach jedem Wechsel von `cardID` an.
    func armedInput(for cardID: some Equatable) -> some View {
        modifier(CardInputArming(cardID: cardID))
    }
}
