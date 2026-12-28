import Foundation
import OSLog
import SwiftData

private let storeLog = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.darlinefiedler.DailyHangul",
    category: "store"
)

/// Erstellt den SwiftData-Container an einem FESTEN, lokalen Speicherort.
///
/// Früher wurde der Store je nach Laufzeit-Verfügbarkeit der App-Group mal im
/// App-Group-Container, mal lokal abgelegt. Bei kostenlosen Apple-Konten (7-Tage-
/// Signatur) kann die App-Group-Provisionierung zwischen Builds wechseln – dann
/// öffnete die App plötzlich einen anderen (leeren) Store und die Wörter waren
/// „weg". Deshalb liegt die Datenbank jetzt IMMER lokal. Das Widget liest ohnehin
/// nur den JSON-Snapshot (siehe [[WidgetSnapshotWriter]]), nicht die Datenbank.
enum PersistenceController {

    static let schema = Schema([VocabGroup.self, Vocab.self])

    /// Fester Speicherort im App-Sandbox-Verzeichnis (überlebt App-Updates,
    /// unabhängig von Entitlements). Bewusst der historische SwiftData-Standardname
    /// `default.store`, damit früher lokal gespeicherte Daten ohne Migration
    /// übernommen werden.
    static var localStoreURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("default.store")
    }

    /// True, wenn der App-Group-Container zur Laufzeit erreichbar ist. Wird von
    /// [[StoreMigration]] genutzt, um evtl. dort gestrandete Altdaten zu übernehmen.
    static var appGroupIsAvailable: Bool {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier) != nil
    }

    /// Wird gesetzt, wenn der Disk-Store NICHT geöffnet werden konnte und als
    /// Notlösung ein flüchtiger In-Memory-Store läuft. RootView zeigt dann einen
    /// Hinweis und überspringt das Seeding, statt still einen leeren Store zu zeigen.
    /// Gesetzt wird es nur von [[makeContainer]]. Bewusst ohne `private(set)`, damit Tests beide
    /// Zustände explizit prüfen können (und den Originalwert danach wiederherstellen).
    static var storeOpenFailed = false

    /// Datenschutz-Stufe des lokalen Stores (Issue #104): verschlüsselt im Ruhezustand, aber ab
    /// dem ersten Entsperren nach einem Neustart lesbar (`.completeUntilFirstUserAuthentication`).
    ///
    /// Bewusst NICHT `.complete`: Der `ModelContainer` wird bei `@main`-Init einmalig und ohne
    /// Retry geöffnet. Startet iOS den Prozess, während das Gerät gesperrt ist (App-Prewarming
    /// oder erster Start nach einem Reboot vor dem ersten Entsperren), sind `.complete`-geschützte
    /// Dateien unlesbar → der Container-Open scheitert und die App fällt für die GESAMTE
    /// Prozess-Laufzeit auf einen leeren In-Memory-Store zurück (leere App, überschriebener
    /// Widget-Snapshot, verlorene Widget-Ergebnisse). `.completeUntilFirstUserAuthentication` ist
    /// die Standard-Stufe für App-Datenbanken und vermeidet genau diesen Fall, ohne die
    /// Verschlüsselung im ausgeschalteten/frisch gebooteten Zustand aufzugeben.
    static let storeFileProtection: FileProtectionType = .completeUntilFirstUserAuthentication

    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        if inMemory {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            // In-Memory-Store kann praktisch nicht scheitern.
            // swiftlint:disable:next force_try
            return try! ModelContainer(for: schema, configurations: config)
        }

        let result = openDiskContainer(at: localStoreURL)
        storeOpenFailed = result.openFailed
        return result.container
    }

    /// Öffnet den Disk-Store an `url`. Scheitert das, wird der Fehler protokolliert und als
    /// letzter Ausweg ein flüchtiger In-Memory-Store zurückgegeben (`openFailed == true`) –
    /// kein Crash und kein stiller leerer Disk-Store. Im Fehlerfall wird die Datei an `url` NICHT
    /// angefasst (kein Überschreiben, kein Neuanlegen), damit vorhandene Daten erhalten bleiben.
    /// Im Erfolgsfall legt SwiftData Verzeichnis und Store-Datei bei Bedarf an und setzt die
    /// Datenschutz-Stufe (siehe [[applyStoreFileProtection]]).
    ///
    /// Setzt bewusst NICHT das globale [[storeOpenFailed]] – das übernimmt [[makeContainer]].
    /// So lassen sich die Fehlerpfade mit Temp-Pfaden testen, ohne den echten Store oder
    /// globalen Zustand zu berühren (Issue #183).
    static func openDiskContainer(at url: URL) -> (container: ModelContainer, openFailed: Bool) {
        // Zielverzeichnis sicherstellen (bei Neuinstallation fehlt Application Support).
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let config = ModelConfiguration(schema: schema, url: url)
        do {
            let container = try ModelContainer(for: schema, configurations: config)
            applyStoreFileProtection(storeURL: url)
            return (container, false)
        } catch {
            // Keinen stillen leeren Disk-Store vortäuschen: Fehler protokollieren,
            // Fehlschlag melden und als letzten Ausweg In-Memory öffnen (kein Crash).
            storeLog.fault("Öffnen des Stores fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
            let memoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            // Letzter Ausweg; In-Memory-Store kann praktisch nicht scheitern.
            // swiftlint:disable:next force_try
            return (try! ModelContainer(for: schema, configurations: memoryConfig), true)
        }
    }

    /// Hebt die Datenschutz-Stufe der Store-Dateien auf [[storeFileProtection]] an (Issue #104).
    /// Best-effort (`try?`): Das Setzen der Schutzstufe darf den App-Start niemals crashen.
    /// Das Attribut wird auf das Verzeichnis des Stores gesetzt (damit später erzeugte
    /// `-wal`/`-shm`-Sidecar-Dateien die Stufe erben) sowie auf alle bereits existierenden
    /// Store-Dateien (`default.store*`).
    private static func applyStoreFileProtection(storeURL: URL) {
        let fm = FileManager.default
        let attributes: [FileAttributeKey: Any] = [.protectionKey: storeFileProtection]
        let directory = storeURL.deletingLastPathComponent()
        try? fm.setAttributes(attributes, ofItemAtPath: directory.path)

        let storeName = storeURL.lastPathComponent
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(storeName) {
            try? fm.setAttributes(attributes, ofItemAtPath: directory.appendingPathComponent(name).path)
        }
    }

    /// Vorschau-Container für SwiftUI-Previews – befüllt aus den mitgelieferten
    /// CSV-Wortpaketen (keine hartcodierten Beispieldaten mehr).
    @MainActor
    static let preview: ModelContainer = {
        let container = makeContainer(inMemory: true)
        let context = container.mainContext
        for pack in WordPack.loadBundled().prefix(2) {
            VocabImporter.importRows(pack.rows, intoGroupNamed: pack.name,
                                     context: context, existingGroups: [])
        }
        context.saveOrLog()
        return container
    }()
}
