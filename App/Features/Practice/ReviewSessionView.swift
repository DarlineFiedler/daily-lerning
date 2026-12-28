import SwiftData
import SwiftUI

/// Gruppenübergreifende Wiederholung aller heute fälligen Wörter (SRS-lite).
/// Über die Gieß-Karte startet die Runde mit einem Tipp sofort mit der gemerkten Auswahl
/// (`ReviewLaunch.quickStart`, #259). Über „Anpassen" lässt sich vor dem Start Richtung +
/// Modi wählen (z.B. Hören abwählen, wenn man gerade nicht hören kann); die Auswahl wird gemerkt. Nutzt danach dieselbe
/// `PracticeSession`-Engine wie das gruppenbasierte Üben – nur mit dem „heute
/// fällig"-Wort-Pool aus `DailyPlan`.
struct ReviewSessionView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var allVocabs: [Vocab]

    /// Schnellstart (Gieß-Karte) oder erst Konfiguration (Standard, z.B. Deep-Link).
    var launch: ReviewLaunch = .configure

    /// Gemerkte Auswahl (App-übergreifend). Richtung als rawValue, Modi als
    /// CSV der rawValues – leer = alle Modi (wie bisheriges Verhalten).
    @AppStorage("reviewDirection") private var directionRaw = PracticeDirection.mixed.rawValue
    @AppStorage("reviewModes") private var modesRaw = ""
    @AppStorage("reviewWordLimit") private var wordLimitRaw = 0
    @AppStorage("reviewMeaningLanguage") private var meaningLanguageRaw = ""

    /// Die laufende Session liegt app-weit im Store (statt lokal), damit die Live
    /// Activity und ein Deep-Link-Rücksprung dieselbe Session wiederfinden.
    @Environment(ActiveSessionStore.self) private var sessionStore

    @State private var direction: PracticeDirection = .mixed
    @State private var modes: Set<PracticeMode> = []
    @State private var wordLimit: Int?
    @State private var meaningLanguage: String?

    /// Im Wortschatz gepflegte Bedeutungssprachen (für den Sprach-Picker, Issue #29).
    /// Gecacht statt pro Render über alle Vokabeln berechnet; in `loadSelection` gefüllt.
    @State private var availableMeaningLanguages: [String] = []

    /// Heute noch offene Wörter der Tagesportion (#258) – gleiche Logik wie die Home-Karte.
    /// Ist die Portion schon erfüllt, wird die nächste Portion als freiwillige Bonusrunde
    /// angeboten – egal ob über die Home-Karte oder den Deep-Link geöffnet. Archivierte Gruppen filtert `DailyPlan` selbst
    /// heraus (#197). Der Distraktor-Pool bleibt bewusst der ganze Wortschatz: Er liefert
    /// auch die Synonym-Erkennung und füllt Multiple-Choice-Optionen, wenn nur wenige
    /// aktive Wörter existieren.
    private var dueVocabs: [Vocab] {
        let portion = DailyPlan.portion(from: allVocabs, size: DailyPortion.current)
        return portion.words.isEmpty ? portion.bonusWords : portion.words
    }

    /// So viele Wörter werden diesen Durchgang tatsächlich abgefragt (Begrenzung
    /// berücksichtigt). Die übrigen bleiben für heute offen und tauchen beim
    /// nächsten Öffnen erneut im Pool auf.
    private func effectiveCount(dueCount: Int) -> Int {
        ReviewSelection(wordLimit: wordLimit).effectiveCount(poolCount: dueCount)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let session = sessionStore.active {
                    PracticeContainerView(session: session, onClose: { dismiss() },
                                          sessionStore: sessionStore, resumable: true)
                } else {
                    // `dueVocabs` baut auf der teuren `DailyPlan.portion`-Partition auf.
                    // Nur hier (ohne aktive Session) einmal auswerten – während einer
                    // laufenden Runde würde der Aktiv-Zweig oben sonst bei jedem Render
                    // unnötig die ganze Partition berechnen.
                    let due = dueVocabs
                    // Identifier nur hier, nicht am äußeren Container: Dort würde er den der
                    // laufenden Session (`screen.practiceSession`) überdecken (#259).
                    Group {
                        if due.isEmpty {
                            emptyState
                        } else {
                            configStep(dueCount: due.count)
                        }
                    }
                    .accessibilityIdentifier("screen.review")
                }
            }
            .paperBackground()
        }
        .onAppear {
            loadSelection()
            if launch.autoStarts(hasActiveSession: sessionStore.active != nil,
                                 hasDueWords: !dueVocabs.isEmpty) {
                start()
            }
            #if DEBUG
            if CommandLine.arguments.contains("-uiTestAutoStart"), sessionStore.active == nil {
                start()
            }
            #endif
        }
    }

    // MARK: - Auswahl-Schritt

    private func configStep(dueCount: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                DirectionModeSelection(direction: $direction, modes: $modes,
                                       meaningLanguage: $meaningLanguage,
                                       availableMeaningLanguages: availableMeaningLanguages)
                WordLimitSelection(wordLimit: $wordLimit)
            }
            .padding(Theme.Spacing.m)
        }
        .navigationTitle(L("review.config.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.close")) { dismiss() }
            }
        }
        .safeAreaInset(edge: .bottom) { startBar(dueCount: dueCount) }
    }

    private func startBar(dueCount: Int) -> some View {
        VStack(spacing: 6) {
            Button(action: start) {
                Label(L("common.start"), systemImage: "play.fill")
            }
            .buttonStyle(.primary)

            Text(L("group.wordCount", effectiveCount(dueCount: dueCount)))
                .font(.appMono(12))
                .foregroundStyle(Theme.inkSecondary)
        }
        .padding(Theme.Spacing.m)
        .background(
            Theme.paper.overlay(Rectangle().fill(Theme.hairline).frame(height: 1), alignment: .top)
        )
    }

    /// Lädt die gemerkte Auswahl. Nicht (mehr) verfügbare Modi – z.B. Hören ohne
    /// installierte koreanische Stimme – werden ausgefiltert.
    private func loadSelection() {
        let selection = ReviewSelection.load(directionRaw: directionRaw, modesRaw: modesRaw,
                                             wordLimitRaw: wordLimitRaw,
                                             meaningLanguageRaw: meaningLanguageRaw)
        direction = selection.direction
        modes = selection.modes
        wordLimit = selection.wordLimit
        // Verfügbare Sprachen einmalig cachen; eine gespeicherte Sprache, die es nicht
        // (mehr) gibt, auf „Standard" zurücksetzen (sonst zeigte der Picker eine leere Auswahl).
        availableMeaningLanguages = Set(allVocabs.flatMap(\.availableMeaningLanguages)).sorted()
        meaningLanguage = selection.meaningLanguage
            .flatMap { availableMeaningLanguages.contains($0) ? $0 : nil }
    }

    /// Merkt die Auswahl und startet die Session über die heute fälligen Wörter.
    /// Bei gesetzter Wortanzahl nimmt die Session nur einen Teil des Pools; die
    /// übrigen Wörter bleiben für heute offen und erscheinen beim nächsten Öffnen
    /// erneut (siehe `DailyPlan`).
    private func start() {
        let due = dueVocabs
        guard !due.isEmpty else { return }
        let selection = ReviewSelection(direction: direction, modes: modes, wordLimit: wordLimit,
                                        meaningLanguage: meaningLanguage)
        directionRaw = selection.direction.rawValue
        modesRaw = selection.modesRaw
        wordLimitRaw = selection.wordLimitRaw
        meaningLanguageRaw = selection.meaningLanguageRaw
        let newSession = PracticeSession(
            vocabs: due,
            distractorPool: allVocabs,
            config: PracticeConfig(statuses: [], direction: direction, modes: modes,
                                   wordLimit: wordLimit, meaningLanguage: meaningLanguage),
            context: context
        )
        // Session app-weit ablegen + Live Activity starten (aus der „Heute"-Runde
        // heraus wieder-präsentierbar).
        sessionStore.begin(newSession, resumable: true)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(LearningStatus.learned.color)
            Text(L("review.empty"))
                .font(.appBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(L("common.done")) { dismiss() }
                .buttonStyle(.primary)
                .padding(.horizontal, Theme.Spacing.xl)
        }
        .padding(Theme.Spacing.l)
        .navigationTitle(L("review.config.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("common.close")) { dismiss() }
            }
        }
    }
}
