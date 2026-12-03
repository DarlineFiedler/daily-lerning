import SwiftData
import SwiftUI

@main
struct DailyHangulApp: App {
    let container = PersistenceController.makeContainer()

    /// `true`, wenn die App nur als Test-Host für Unit-Tests läuft. Dann wird die UI nicht
    /// aufgebaut: Sonst liefe `RootView` mit `AppContentRefresh.onAppActive` (Widget-Queue-Drain,
    /// Streak-/Badge-Refresh) parallel zu den Tests auf denselben App-Group-Dateien und könnte
    /// z.B. die `WidgetResultQueue` mitten in einem Test leeren. UI-Tests sind nicht betroffen –
    /// die von ihnen gestartete App trägt diese Umgebungsvariable nicht.
    private static let isUnitTestHost =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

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
