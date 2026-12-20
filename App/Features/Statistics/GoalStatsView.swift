import SwiftUI

/// Statistik-Screen des persönlichen Tages-/Wochenziels – erscheint beim Antippen der
/// Ziel-Karte auf dem Home-Screen (statt wie früher direkt der Einstellungen). Zeigt
/// Kennzahlen (Ziel-Streak, Erfüllungsquote, erreichte Wochenziele, Trefferquote/Summen),
/// einen Ziel-Kalender ([[GoalCalendarView]]) und die Aktivitäts-Heatmap. Die
/// Ziel-Einstellungen ([[GoalSettingsView]]) sind über das Zahnrad-Icon erreichbar.
struct GoalStatsView: View {
    @Environment(\.dismiss) private var dismiss
    var today: Date = .now

    @State private var showSettings = false
    /// Momentaufnahme, beim Öffnen einmal rein lesend aus den Stores geladen (statt bei
    /// jeder Body-Auswertung neu zu dekodieren). `onAppear` schreibt den heutigen
    /// Ziel-Snapshot und lädt neu – meist hat Home ihn schon geschrieben, dann ändert sich
    /// nichts sichtbar (#198). Nach dem Schließen der Ziel-Einstellungen wird ebenfalls
    /// neu geladen (#206).
    @State private var stats = GoalStats.current()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    metricsSection(stats)
                    calendarSection(stats)
                    heatmapSection
                }
                .padding(Theme.Spacing.m)
            }
            .paperBackground()
            .navigationTitle(L("goalstats.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.done")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Label(L("goalstats.settings.open"), systemImage: "gearshape")
                    }
                }
            }
            // Heutigen Ziel-Snapshot sicherstellen und erst dann laden: Ohne Rückfall auf das
            // aktuelle Ziel (#198) stünde heute sonst auf „kein Ziel", falls der Screen ohne
            // vorheriges Home-Erscheinen geöffnet wird. `GoalStats.current()` bleibt lesend.
            .onAppear {
                // Echtes Datum statt des injizierbaren `today` – Previews/Debug-Hooks
                // sollen keine Snapshots in die echte Historie schreiben oder sie prunen.
                GoalHistoryStore.snapshotToday()
                reloadStats()
            }
            // Widget-Antworten beim Vordergrund-Wechsel verbucht (#169) → Momentaufnahme
            // auffrischen, sonst zeigt ein offenes Sheet den alten Tages-/Wochenstand.
            .onReceive(NotificationCenter.default.publisher(for: .widgetResultsReconciled)) { _ in
                stats = GoalStats.current()
            }
            .sheet(isPresented: $showSettings, onDismiss: reloadStats) {
                NavigationStack {
                    GoalSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L("common.done")) { showSettings = false }
                            }
                        }
                }
            }
        }
    }

    /// Nach Ziel-Änderungen über das Zahnrad die Momentaufnahme neu laden (#206).
    private func reloadStats() {
        stats = GoalStats.current()
    }

    // MARK: - Kennzahlen

    private func metricsSection(_ stats: GoalStats) -> some View {
        let streak = stats.goalStreak(asOf: today)
        let best = stats.bestGoalStreak(asOf: today)
        let rate = stats.completionRate(inMonthOf: today, asOf: today)
        let weeklyReached = stats.weeklyGoalsReachedCount(weeks: 13, asOf: today)
        let days = stats.activity.days
        let correct = days.reduce(0) { $0 + $1.correctCount }
        let wrong = days.reduce(0) { $0 + $1.wrongCount }
        let answered = correct + wrong
        let accuracy = answered == 0 ? nil : Int((Double(correct) / Double(answered) * 100).rounded())
        let practiced = days.reduce(0) { $0 + $1.practicedIDs.count }
        // Gesamtzahl der Kalendertage, an denen mindestens ein Wort geübt wurde.
        let learnedDays = days.filter { !$0.practicedIDs.isEmpty }.count

        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            SectionHeader(L("goalstats.overview"))
            StatTileRow {
                StatTile(value: "\(streak)", label: L("goalstats.streak"),
                         systemImage: "flame.fill", tint: Theme.brandEnd)
                StatTile(value: "\(best)", label: L("goalstats.streak.best"),
                         systemImage: "crown.fill", tint: Theme.brandStart)
                StatTile(value: percentText(rate), label: L("goalstats.rate"),
                         systemImage: "chart.pie.fill", tint: LearningStatus.learned.color)
            }
            StatTileRow {
                StatTile(value: "\(weeklyReached)", label: L("goalstats.weekly.reached"),
                         systemImage: "star.fill", tint: LearningStatus.learned.color)
                StatTile(value: "\(practiced)", label: L("goalstats.practiced"),
                         systemImage: "checkmark.circle.fill", tint: Theme.brandStart)
                StatTile(value: accuracy.map { "\($0)%" } ?? "–", label: L("goalstats.accuracy"),
                         systemImage: "target", tint: Theme.brandEnd)
            }
            // Einzelne Rest-Kachel: füllt die Reihe (voll breit) – konsistent mit den
            // gestapelten Reihen bei großen Textgrößen, ohne Platzhalter-Hack.
            StatTile(value: "\(learnedDays)", label: L("goalstats.learned.days"),
                     systemImage: "calendar", tint: LearningStatus.learned.color)
        }
    }

    /// Erfüllungsquote (0…1) als Prozenttext; „–", wenn im Monat kein Ziel galt.
    private func percentText(_ fraction: Double?) -> String {
        guard let fraction else { return "–" }
        return "\(Int((fraction * 100).rounded()))%"
    }

    // MARK: - Kalender

    private func calendarSection(_ stats: GoalStats) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            SectionHeader(L("goalstats.calendar.title"))
            GoalCalendarView(stats: stats, today: today)
        }
    }

    // MARK: - Heatmap

    private var heatmapSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            SectionHeader(L("stats.heatmap.title"))
            ActivityHeatmapView()
        }
    }
}

#Preview {
    GoalStatsView()
}
