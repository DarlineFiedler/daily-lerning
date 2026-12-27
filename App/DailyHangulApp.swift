import SwiftData
import SwiftUI

@main
struct DailyHangulApp: App {
    /// Im Unit-Test-Host nur ein In-Memory-Store: Die Tests bauen sich eigene Container, der
    /// echte Store auf der Platte (samt evtl. Migrations-/Fehlerpfad) soll sie nicht beeinflussen.
    let container = Self.isUnitTestHost
        ? PersistenceController.makeContainer(inMemory: true)
        : PersistenceController.makeContainer()

    /// `true`, wenn die App nur als Test-Host für Unit-Tests läuft. Dann wird die UI nicht
    /// aufgebaut: Sonst liefe `RootView` mit `AppContentRefresh.onAppActive` (Widget-Queue-Drain,
    /// Streak-/Badge-Refresh) parallel zu den Tests auf denselben App-Group-Dateien und könnte
    /// z.B. die `WidgetResultQueue` mitten in einem Test leeren. Erkennung siehe
    /// [[AppGroup]] `isUnitTestProcess` (UI-Tests sind nicht betroffen).
    private static let isUnitTestHost = AppGroup.isUnitTestProcess

    var body: some Scene {
        WindowGroup {
            if Self.isUnitTestHost {
                EmptyView()
            } else {
                RootView()
                    .modelContainer(container)
            }
        }
    }
}
