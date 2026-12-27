import Foundation
import SwiftData
import WidgetKit

/// Ein Wort-/Bedeutungs-Paar des Wortschatzes für die Verwechslungs-Erkennung
/// im Schreib-Modus. Die normalisierten Varianten beider Seiten werden EINMAL beim
/// Anlegen vorberechnet, damit der Abgleich pro Fehlversuch (siehe
/// `PracticeItem.confusedPair(forTyped:)`) nicht den ganzen Wortschatz neu normalisiert.
/// Identität (Hashable/Equatable) hängt bewusst nur an `word`/`meaning` – die Varianten
/// sind daraus abgeleitet.
struct WordPair: Hashable {
    let word: String
    let meaning: String
    let wordVariants: Set<String>
    let meaningVariants: Set<String>

    init(word: String, meaning: String) {
        self.word = word
        self.meaning = meaning
        self.wordVariants = AnswerChecker.variants(of: word)
        self.meaningVariants = AnswerChecker.variants(of: meaning)
    }

    static func == (lhs: WordPair, rhs: WordPair) -> Bool {
        lhs.word == rhs.word && lhs.meaning == rhs.meaning
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(word)
        hasher.combine(meaning)
    }
}

/// Eine vorbereitete Lernaufgabe (Wort + zugewiesener Modus/Richtung/Optionen).
struct PracticeItem: Identifiable {
    let id = UUID()
    let vocab: Vocab
    let mode: PracticeMode
    let direction: ResolvedDirection
    /// Für Multiple Choice: 4 gemischte Optionen (inkl. richtiger Antwort).
    let choices: [Vocab]
    /// Andere Wörter mit gleicher Bedeutung (nur bei Schreib-Karten mit Richtung
    /// Bedeutung→Wort befüllt, sonst leer – nur `WritingView` liest sie). Erlaubt im Schreib-Modus die „fast richtig"-Erkennung, wenn statt des gefragten
    /// Worts ein anderes Wort mit derselben Bedeutung getippt wird (siehe [[AnswerChecker]]).
    let synonymWords: [String]
    /// Der gesamte Wortschatz als Wort/Bedeutung-Paare (nur befüllt, wenn die Session
    /// überhaupt Schreib-Karten enthält, sonst leer). Erlaubt im Schreib-Modus bei einer
    /// falschen Eingabe den zusätzlichen „Verwechslungs"-Hinweis: hat man statt des
    /// gesuchten ein *anderes* bekanntes Wort getippt, wird dessen Bedeutung angezeigt
    /// (siehe `confusedPair(forTyped:)`). Alle Items teilen sich dieselbe Referenz (COW).
    let confusables: [WordPair]
    /// Bedeutungssprache dieser Session (Sprachcode) oder `nil` für die untagged
    /// Primärbedeutung. Steuert, welche Bedeutung als Frage/Antwort/Option gezeigt wird;
    /// fehlt sie an einer Vokabel, greift der Fallback in `Vocab.meaning(forLanguage:)`
    /// (Issue #29).
    let meaningLanguage: String?

    /// Sprachabhängige Bedeutung der eigenen Vokabel (mit Fallback auf `meaning`).
    private var localizedMeaning: String { vocab.meaning(forLanguage: meaningLanguage) }

    func prompt() -> String {
        direction == .wordToMeaning ? vocab.word : localizedMeaning
    }

    func answer() -> String {
        direction == .wordToMeaning ? localizedMeaning : vocab.word
    }

    /// Sucht ein *anderes* Wort des Wortschatzes, dessen Antwort-Seite der Eingabe
    /// entspricht – für den „Verwechslungs"-Hinweis bei falscher Schreib-Antwort.
    /// Überspringt Paare, die selbst die gesuchte Lösung oder ein bedeutungsgleiches Wort
    /// sind (das wäre keine Verwechslung, sondern richtig bzw. „fast richtig").
    ///
    /// Der „bedeutungsgleich"-Ausschluss vergleicht direkt die *Bedeutung* des Kandidaten
    /// mit der des gesuchten Worts – bewusst NICHT über `synonymWords`, denn die decken nur
    /// den Übungs-Scope ab, während der Verwechslungs-Pool den ganzen Wortschatz umfasst.
    /// Sonst würde ein sinngleiches Wort aus einer *nicht* geübten Gruppe fälschlich als
    /// Verwechslung angezeigt. Alle Kandidaten-Varianten sind vorberechnet (`WordPair`),
    /// pro Aufruf werden nur Eingabe, Lösung und die eigene Bedeutung einmal zerlegt.
    func confusedPair(forTyped typed: String) -> WordPair? {
        let typedVariants = AnswerChecker.variants(of: typed)
        guard !typedVariants.isEmpty else { return nil }
        // Verwechslungs-Hinweis arbeitet bewusst auf der untagged Primärbedeutung: der
        // globale `confusables`-Pool (`WordPair`) wird ebenfalls aus `vocab.meaning`
        // gebildet (siehe `loadConfusionPool`), damit beide Seiten vergleichbar bleiben.
        let primaryAnswer = direction == .wordToMeaning ? vocab.meaning : vocab.word
        let answerVariants = AnswerChecker.variants(of: primaryAnswer)
        let ownMeaningVariants = AnswerChecker.variants(of: vocab.meaning)
        return confusables.first { pair in
            let sideVariants = direction == .wordToMeaning ? pair.meaningVariants : pair.wordVariants
            // Gleiche Lösung (richtig) oder bedeutungsgleiches Wort (fast richtig) →
            // keine Verwechslung.
            guard sideVariants.isDisjoint(with: answerVariants),
                  pair.meaningVariants.isDisjoint(with: ownMeaningVariants)
            else { return false }
            // Entspricht die Eingabe genau dieser Antwort-Seite?
            return !typedVariants.isDisjoint(with: sideVariants)
        }
    }

    /// Die anzuzeigende Seite einer Antwortoption (die „Antwort-Seite“).
    func optionText(_ option: Vocab) -> String {
        direction == .wordToMeaning ? option.meaning(forLanguage: meaningLanguage) : option.word
    }
}

/// Steuert einen Lernvorgang: Reihenfolge, Fortschritt, Ergebnisverbuchung.
@MainActor
@Observable
final class PracticeSession {
    private(set) var items: [PracticeItem]
    private let context: ModelContext
    private let distractorPool: [Vocab]
    private let config: PracticeConfig
    /// Der gesamte Wortschatz als Paare für den Verwechslungs-Hinweis (siehe
    /// `PracticeItem.confusables`) – bewusst NICHT auf den Übungs-Scope beschränkt, damit
    /// auch ein Wort aus einer anderen Gruppe als Verwechslung erkannt wird. Einmal beim
    /// Session-Start geladen und bei `retryWrong` wiederverwendet.
    private let confusionPool: [WordPair]

    var index = 0
    var correctCount = 0
    var wrongCount = 0

    /// Flüchtiger Kombo-Zähler der laufenden Runde: aufeinanderfolgende richtige
    /// Antworten. Steigt bei jedem Treffer, fällt bei einem Fehler auf 0 zurück.
    /// Rein transient (kein neues Feld in `Vocab`, keine Persistenz).
    private(set) var currentCombo = 0
    /// Höchste in dieser Runde erreichte Kombo – fließt am Rundenende ins
    /// „Kombo-Meister"-Badge und in die Zusammenfassung.
    private(set) var maxCombo = 0

    /// In dieser Runde gesammelte XP (für die Zusammenfassung). XP fließt additiv in
    /// den `XPStore`; die Achievement-/Streak-Logik bleibt davon unberührt.
    private(set) var xpEarned = 0
    /// Höchstes in dieser Runde neu erreichtes Level (für die Levelaufstiegs-Feier),
    /// oder `nil`, wenn kein Levelaufstieg stattfand.
    private(set) var newLevel: XPLevel?
    /// Bereits im `XPStore` persistierter Gesamt-XP-Stand zum letzten Flush. Zusammen mit
    /// `pendingXP` ergibt sich der aktuelle Gesamtstand, ohne je Karte von der Platte zu
    /// lesen. Einmal beim Session-Start geladen, danach beim Flushen fortgeschrieben.
    private var xpFlushedTotal = XPStore.totalXP
    /// In dieser Session gesammelte, noch nicht persistierte XP. Gebündelt über
    /// `flushProgress()` geschrieben (analog zum Wochen-Log) – nicht je Karte.
    private var pendingXP = 0

    /// Falsch beantwortete Wörter (für Zusammenfassung + „Falsche wiederholen").
    private(set) var missedVocabs: [Vocab] = []
    /// Wörter, deren Status in dieser Session aufgestiegen ist.
    private(set) var leveledUpVocabs: [Vocab] = []
    /// In dieser Runde neu freigeschaltete Badges (für das Freischalt-Feedback).
    private(set) var newlyUnlocked: [Achievement] = []
    /// Wurde ein zuvor falsch beantwortetes Wort in dieser Runde richtig beantwortet?
    /// (für das „Selbstkorrektur"-Badge).
    private var didSelfCorrect = false
    /// Anzahl der in dieser Runde neu auf „gelernt" aufgestiegenen Wörter
    /// (für das „Ein Wort am Tag"-Badge).
    private var newlyLearnedCount = 0
    /// Verhindert, dass die Runden-Auswertung (Achievements) mehrfach läuft.
    private var didFinalize = false
    /// Start des zuletzt verbuchten Streak-Kalendertags. Streak-Aktivität wird nur einmal
    /// je Kalendertag verbucht (spart den vollen UserDefaults-load+save je Folgekarte),
    /// läuft eine Runde über Mitternacht aber auch für den neuen Tag (Issue #178).
    private var lastStreakDay: Date?
    /// Uhr nur für Streak, Wochen-Log und Rundenauswertung – in Tests injizierbar (z.B. Mitternacht).
    /// `Vocab.registerResult` (Fälligkeit/lastPracticedAt) nutzt weiterhin die echte Uhr.
    var now: () -> Date = { .now }
    /// Noch nicht persistierte Wochen-Log-Buchungen dieser Session. Bewusst nur die Deltas
    /// statt eines gecachten Vollstands: `flushProgress()` lädt den Log frisch, wendet sie an
    /// und verwirft sie danach – so überschreibt die Session keine zwischenzeitlich (z.B. vom
    /// Widget-Drain) verbuchten Einträge (Issue #175).
    private var pendingWeekly: [PendingWeeklyEntry] = []

    /// Eine im Speicher gesammelte Wochen-Log-Buchung (siehe `pendingWeekly`).
    private struct PendingWeeklyEntry {
        let wordID: UUID
        let becameLearned: Bool
        let correct: Bool
        let date: Date
    }

    init(vocabs: [Vocab], distractorPool: [Vocab], config: PracticeConfig, context: ModelContext) {
        self.context = context
        self.distractorPool = distractorPool
        self.config = config
        // Verwechslungs-Pool nur laden, wenn die Session überhaupt Schreib-Karten enthält.
        let confusionPool = config.resolvedModes.contains(.writing)
            ? Self.loadConfusionPool(context: context) : []
        self.confusionPool = confusionPool
        // Wortanzahl begrenzen (nil = alle), danach Aufgaben bauen.
        let picked = config.wordLimit.map { Array(vocabs.shuffled().prefix($0)) } ?? vocabs.shuffled()
        self.items = Self.buildItems(from: picked, distractorPool: distractorPool, config: config,
                                     confusionPool: confusionPool)
    }

    /// Lädt den gesamten Wortschatz als (deterministisch sortierte) Wort/Bedeutung-Paare
    /// für den Verwechslungs-Hinweis. Die feste Sortierung macht die Auswahl bei mehreren
    /// gleich getippten Wörtern (Homonyme) reproduzierbar.
    static func loadConfusionPool(context: ModelContext) -> [WordPair] {
        var descriptor = FetchDescriptor<Vocab>(
            sortBy: [SortDescriptor(\.word), SortDescriptor(\.meaning)]
        )
        // Nur die beiden benötigten Spalten materialisieren statt der ganzen Vokabel-Objekte
        // (Beispiel, Lernstand, Beziehungen …) – der Pool umfasst bewusst den ganzen Store.
        descriptor.propertiesToFetch = [\.word, \.meaning]
        let all = (try? context.fetch(descriptor)) ?? []
        return all.map { WordPair(word: $0.word, meaning: $0.meaning) }
    }

    var isFinished: Bool { index >= items.count }
    var currentItem: PracticeItem? { isFinished ? nil : items[index] }
    var total: Int { items.count }
    var position: Int { min(index + 1, total) }

    /// Reine Lückentext-Runde? (Steuert die Leer-Meldung, wenn kein Wort einen
    /// Beispielsatz hat.)
    var isClozeOnly: Bool { config.isClozeOnlySession }

    /// Trefferquote in Prozent (0, wenn noch nichts beantwortet).
    var accuracy: Int {
        let answered = correctCount + wrongCount
        return answered == 0 ? 0 : Int(round(Double(correctCount) / Double(answered) * 100))
    }

    /// Ab welcher Kombo das Live-Badge sichtbar wird (schon zwei Treffer in Folge
    /// fühlen sich wie ein Lauf an, ohne bei jeder Antwort aufzupoppen).
    static let comboBadgeMin = 2

    /// Kombo-Schwelle, an der verstärktes Feedback (Haptik/Sound) ausgelöst wird:
    /// jede fünfte Kombo (5, 10, 15 …).
    static func isComboMilestone(_ combo: Int) -> Bool {
        combo >= 5 && combo.isMultiple(of: 5)
    }

    /// Verbucht das Ergebnis für das aktuelle Wort und geht zum nächsten.
    /// Kein Widget-Refresh: Üben ändert nur Status/Counter, nie die im Widget
    /// gezeigten Wörter (word/meaning/includeInWidget). Der Snapshot wird beim
    /// App-Start, Wechsel in den Vordergrund und beim Bearbeiten aktualisiert.
    func submit(correct: Bool) {
        guard let item = currentItem else { return }
        record(result: correct, for: item.vocab)
    }

    /// Verbucht ein Ergebnis für ein bestimmtes Wort und rückt den Fortschritt vor.
    /// Im Per-Karte-Fluss ist das Wort `currentItem.vocab` (via `submit`).
    func record(result correct: Bool, for vocab: Vocab) {
        let before = vocab.status
        // War die letzte Antwort falsch? – für „Selbstkorrektur". Bewusst `lastAnswerWasWrong`
        // statt `successCounter == 0`, da ein Fehler den Counter seit Issue #118 nicht mehr hart
        // auf 0 setzt (ein gelapstes „gelerntes" Wort wäre sonst nicht als vorher-falsch erkannt).
        let wasPreviouslyWrong = vocab.lastAnswerWasWrong
        // Schon einmal gelernt? Muss VOR `registerResult` gelesen werden (das setzt das Flag) –
        // so zählt nur der Erstaufstieg als „neu gelernt" und ein Relearning bläht die Statistik
        // nicht auf (Issue #118).
        let wasEverLearned = vocab.everReachedLearned
        vocab.registerResult(correct: correct)
        let becameLearned = !wasEverLearned && before != .learned && vocab.status == .learned
        if correct {
            correctCount += 1
            currentCombo += 1
            maxCombo = max(maxCombo, currentCombo)
            if wasPreviouslyWrong { didSelfCorrect = true }
            // XP additiv vergeben: Basis + Bonus für Kombo und Wort-Schwierigkeit (Status
            // VOR der Antwort). Im Speicher gesammelt und gebündelt über `flushProgress()`
            // persistiert – nicht je Karte. Ein dabei überschrittenes Level wird für die
            // Feier gemerkt (Level aus dem aktuellen Gesamtstand ohne Platten-Zugriff).
            let points = XPRules.points(combo: currentCombo, status: before)
            let beforeLevel = XPLevel.forXP(xpFlushedTotal + pendingXP)
            pendingXP += points
            xpEarned += points
            let afterLevel = XPLevel.forXP(xpFlushedTotal + pendingXP)
            if afterLevel.level > beforeLevel.level { newLevel = afterLevel }
            // Aufstieg? (rawValue steigt mit dem Lernfortschritt).
            if vocab.status.rawValue > before.rawValue {
                leveledUpVocabs.append(vocab)
                if becameLearned { newlyLearnedCount += 1 }
            }
        } else {
            wrongCount += 1
            currentCombo = 0 // ein Fehler reißt die laufende Kombo ab
            missedVocabs.append(vocab)
        }
        // Streak nur einmal je Kalendertag verbuchen; die Idempotenz pro Tag macht weitere
        // load+save-Runden je Karte überflüssig. Schon der erste Treffer persistiert die
        // Aktivität (überlebt einen früh abgebrochenen Durchgang). Wechselt der Tag während
        // der Runde (über Mitternacht), wird der neue Tag ebenfalls verbucht (Issue #178).
        let date = now()
        let day = Calendar.current.startOfDay(for: date)
        if lastStreakDay != day {
            StreakStore.registerActivity(on: date)
            lastStreakDay = day
        }
        // Wochenrückblick füttern: distinct geübtes Wort + Erstaufstieg auf „Gelernt"
        // (`becameLearned`, oben erstmalig-only berechnet).
        // Nur im Speicher aggregieren – die Persistenz läuft gebündelt über `flushProgress()`.
        pendingWeekly.append(PendingWeeklyEntry(wordID: vocab.id, becameLearned: becameLearned,
                                                correct: correct, date: date))
        context.saveOrLog()
        index += 1
        if isFinished { finalizeRound() }
    }

    /// Beendet die Runde vorzeitig, z.B. bei abgelaufener Prüfungszeit (Issue #134): sie zählt
    /// als abgeschlossene, aber nie als perfekte/fehlerfreie Runde – unbeantwortete Karten gelten
    /// als nicht bestanden. Ohne eine einzige Antwort wird nur geflusht (keine Session verbucht,
    /// sonst ließen sich Runden-Badges/Tages-Challenge ohne Üben freischalten). Eine schon
    /// vollständig beantwortete Runde ist bereits finalisiert. Idempotent (`didFinalize`).
    func finishEarly() {
        guard !isFinished else { return }
        guard index > 0 else {
            flushProgress()
            return
        }
        finalizeRound(incomplete: true)
    }

    /// Einmalige Auswertung am Rundenende: Übungsrunde verbuchen und ggf. neue
    /// Badges freischalten. Idempotent pro Runde (`didFinalize`).
    /// - Parameter incomplete: Runde wurde vorzeitig beendet (nicht alle Karten beantwortet) –
    ///   dann nie „Makellos"/fehlerfrei, da ungesehene Karten nicht als richtig zählen dürfen.
    private func finalizeRound(incomplete: Bool = false) {
        guard !didFinalize else { return }
        didFinalize = true
        flushProgress() // gesammelten Wochen-Log am Rundenende persistieren
        let roundDate = now()
        // Fehlerfreie Runde mit genug Wörtern → „Makellos". `isFlawless` gilt für die
        // Fehlerfrei-Serie schon ohne Mindestwortzahl. Vorzeitig beendet: nie „Makellos";
        // die Fehlerfrei-Serie bricht nur bei einem echten Fehler, sonst bleibt sie neutral.
        let isPerfect = !incomplete && wrongCount == 0 && total >= 5
        let isFlawless: Bool? = incomplete
            ? (wrongCount > 0 ? false : nil)
            : wrongCount == 0 && total >= 1
        // Nur tatsächlich gesehene Karten zählen – bei vorzeitigem Ende nicht die
        // Modi/Gruppen ungesehener Karten verbuchen (sonst Modi-/Gruppen-Badges ohne Üben).
        let counted = incomplete ? Array(items.prefix(index)) : items
        newlyUnlocked = AchievementService.registerSession(
            modes: Set(counted.map(\.mode)),
            date: roundDate,
            isPerfect: isPerfect,
            isFlawless: isFlawless,
            selfCorrected: didSelfCorrect,
            newlyLearned: newlyLearnedCount,
            currentStreak: StreakStore.current,
            groups: Set(counted.compactMap { $0.vocab.group?.id.uuidString }),
            maxCombo: maxCombo,
            context: context
        )
        // Üben ändert den Fälligkeitsstand (nextReviewAt/lastPracticedAt) → App-Icon-Badge
        // aktualisieren. Anders als das Widget hängt das Badge an der offenen Wortzahl.
        BadgeUpdater.refresh(context: context)
        // Streak & Ziel-Fortschritt haben sich geändert → gezielt nur das Streak-Widget
        // neu laden (das Wort-Widget hängt nicht am Streak).
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.streak)
    }

    /// Persistiert den in dieser Session gesammelten Wochen-Log. Wird am Rundenende
    /// und beim Verlassen der Ansicht (Schließen/Hintergrund) aufgerufen, damit der
    /// Fortschritt auch einen früh abgebrochenen Durchgang übersteht. Der Log wird frisch
    /// geladen und nur um die gesammelten Deltas ergänzt (load → merge → save), damit
    /// zwischenzeitlich verbuchte Widget-Antworten erhalten bleiben (#175). No-op, solange
    /// nichts gesammelt wurde; wiederholte Aufrufe zählen nichts doppelt.
    func flushProgress() {
        // Gesammelte XP zuerst schreiben (ein load+save je Flush statt je Karte) und den
        // persistierten Stand fortschreiben – wiederholte Aufrufe sind dadurch idempotent.
        if pendingXP > 0 {
            XPStore.award(pendingXP)
            xpFlushedTotal += pendingXP
            pendingXP = 0
        }
        guard !pendingWeekly.isEmpty else { return }
        let merged = pendingWeekly.reduce(WeeklyReviewStore.loadActivity()) { log, entry in
            log.recording(wordID: entry.wordID, becameLearned: entry.becameLearned,
                          correct: entry.correct, on: entry.date, calendar: .current)
        }
        WeeklyReviewStore.saveActivity(merged)
        pendingWeekly.removeAll()
    }

    /// Startet denselben Satz Wörter erneut.
    func restart() {
        resetProgress()
    }

    /// Baut eine neue Runde nur aus den falsch beantworteten Wörtern.
    func retryWrong() {
        let wrong = missedVocabs
        guard !wrong.isEmpty else { return }
        items = Self.buildItems(from: wrong.shuffled(), distractorPool: distractorPool, config: config,
                                confusionPool: confusionPool)
        resetProgress()
    }

    private func resetProgress() {
        index = 0
        correctCount = 0
        wrongCount = 0
        currentCombo = 0
        maxCombo = 0
        xpEarned = 0
        newLevel = nil
        // XP-Buchführung ebenfalls zurücksetzen: gesammelte, noch nicht persistierte
        // Punkte verwerfen und den persistierten Stand neu laden. Sonst würde beim
        // nächsten Flush ein Rest aus der Vorrunde erneut vergeben.
        pendingXP = 0
        xpFlushedTotal = XPStore.totalXP
        missedVocabs = []
        leveledUpVocabs = []
        newlyUnlocked = []
        didSelfCorrect = false
        newlyLearnedCount = 0
        didFinalize = false
    }

    // MARK: - Aufgaben-Aufbau

    /// Weist jedem Wort einen (zufälligen) Modus, eine aufgelöste Richtung und
    /// – für Auswahl-/Hör-Modi – vier Optionen zu. `static` & wiederverwendbar, damit
    /// auch der eigenständige `BossSession`-Kampf identische Aufgaben bauen kann.
    static func buildItems(from vocabs: [Vocab], distractorPool: [Vocab], config: PracticeConfig,
                           confusionPool: [WordPair] = []) -> [PracticeItem] {
        let perCardModes = config.resolvedModes
        // Session-weite Invarianten der Distraktor-Auswahl EINMAL vorberechnen (statt pro
        // Wort): die Session-IDs, den um sie bereinigten Pool und dessen Gruppierung. Das
        // Gruppieren fasst den teuren SwiftData-`group`-Relationship-Zugriff auf einen
        // einzigen Durchlauf zusammen – vorher wurde der ganze Pool je Wort neu gefiltert
        // und gemischt (O(Wörter × Pool)).
        let sessionIDs = Set(vocabs.map(\.id))
        let remaining = distractorPool.filter { !sessionIDs.contains($0.id) }
        let pool = DistractorPool(remaining: remaining,
                                  byGroup: Dictionary(grouping: remaining) { $0.group?.id })
        // Bedeutungssprache der Session – steuert Frage/Antwort/Optionen (Issue #29).
        let meaningLanguage = config.meaningLanguage
        // Synonym-Index: erst bei der ersten Schreib-Karte Bedeutung→Wort aufgebaut, dann
        // für alle weiteren wiederverwendet (statt je Karte den ganzen Pool zu vergleichen).
        var synonymIndex: SynonymIndex?
        // Verwechslungs-Nachschlage: der volle Wortschatz (vom Aufrufer geladen, siehe
        // `loadConfusionPool`; außerhalb des Schreib-Modus leer). Die Liste hängt weiter unten
        // NUR an tatsächlichen Schreib-Karten – Nicht-Schreib-Karten tragen sie nicht mit.
        return vocabs.compactMap { vocab in
            // Lückentext nur für Wörter mit brauchbarem Beispielsatz. Fehlt er, entfällt der
            // Modus für dieses Wort; bleibt dann keiner übrig (nur-Lückentext ohne Beispiel),
            // wird das Wort für diese Runde übersprungen.
            var candidates = perCardModes
            if !ClozeText.canCloze(vocab) { candidates.removeAll { $0 == .cloze } }
            guard let mode = candidates.randomElement() else { return nil }
            // Hör-/Lückentext-Modus: feste Richtung (der Prompt bzw. die Lücke ist das Wort).
            let direction: ResolvedDirection = (mode == .listening || mode == .cloze)
                ? .wordToMeaning : ResolvedDirection.resolve(config.direction)
            // Nur Auswahl-/Hör-Modi brauchen Distraktoren; Lückentext (wie Schreiben/Durchgehen)
            // wird eingetippt bzw. gewischt – die Options-Berechnung entfällt.
            let choices = mode == .cloze ? [] : makeChoices(
                for: vocab, sessionVocabs: vocabs, pool: pool,
                direction: direction, meaningLanguage: meaningLanguage
            )
            // „Fast richtig"-Synonyme: nur für Schreib-Karten, bei denen das Wort selbst die
            // gesuchte Antwort ist (Bedeutung→Wort) – nur `WritingView` liest sie. Sammelt
            // die Wörter aller anderen Karten mit gleicher Bedeutung – so zählt eine
            // inhaltlich richtige, aber andere Übersetzung nicht stumpf als „falsch".
            var synonymWords: [String] = []
            if mode == .writing, direction == .meaningToWord {
                let index = synonymIndex
                    ?? SynonymIndex(candidates: vocabs + remaining, meaningLanguage: meaningLanguage)
                synonymIndex = index
                synonymWords = index.synonyms(of: vocab, meaningLanguage: meaningLanguage)
            }
            return PracticeItem(vocab: vocab, mode: mode, direction: direction,
                                choices: choices, synonymWords: synonymWords,
                                confusables: mode == .writing ? confusionPool : [],
                                meaningLanguage: meaningLanguage)
        }
    }

    // MARK: - Multiple-Choice-Optionen

    /// Wählt drei Distraktoren mit eindeutiger Antwortseite (plus das Zielwort) und mischt.
    /// Kandidaten werden nach Nähe zum Zielwort geschichtet, damit die Distraktoren
    /// möglichst Wörter sind, die im Lernvorgang vorkommen (statt nie gesehener
    /// Zufallswörter, unter denen das gesuchte Wort sofort heraussticht):
    /// 1. andere Wörter aus diesem Durchgang → 2. Wörter derselben Gruppe →
    /// 3. Rest des Pools (nur als Auffüllung für kleine Sessions).
    ///
    /// `remaining`/`remainingByGroup` sind bereits um die Session-Wörter bereinigt und
    /// werden vom Aufrufer einmal je Session vorberechnet. Die Tiers werden faul
    /// abgearbeitet und nur so weit gemischt, bis drei Distraktoren stehen – im Normalfall
    /// (genug Session-Wörter) wird der große Pool gar nicht erst angefasst.
    /// Vorberechneter Distraktor-Pool (einmal je Session): der um die Session-Wörter
    /// bereinigte Rest und dessen Gruppierung – gebündelt, damit `makeChoices` wenige
    /// Parameter behält.
    private struct DistractorPool {
        let remaining: [Vocab]
        let byGroup: [UUID?: [Vocab]]
    }

    private static func makeChoices(
        for vocab: Vocab,
        sessionVocabs: [Vocab],
        pool: DistractorPool,
        direction: ResolvedDirection,
        meaningLanguage: String?
    ) -> [Vocab] {
        let remaining = pool.remaining
        let remainingByGroup = pool.byGroup
        let answerText: (Vocab) -> String = {
            direction == .wordToMeaning ? $0.meaning(forLanguage: meaningLanguage) : $0.word
        }
        // Die Prompt-Seite (Frage) des Zielworts – ein Distraktor mit gleicher Prompt-Seite
        // wäre selbst eine gültige Antwort und machte die Frage doppeldeutig (z.B. zwei
        // Karten „Danke" mit verschiedenen Wörtern).
        let promptText: (Vocab) -> String = {
            direction == .wordToMeaning ? $0.word : $0.meaning(forLanguage: meaningLanguage)
        }
        // Das Zielwort ist ausgeschlossen: gleiche ID wird übersprungen und sein
        // Antworttext liegt vorab in `seenAnswers` (kein Distraktor darf denselben
        // Antworttext tragen – sonst wäre die Frage mehrdeutig).
        var seenAnswers: Set<String> = [answerText(vocab)]
        var distractors: [Vocab] = []
        // Nimmt Kandidaten auf, bis drei stehen; meldet, ob damit fertig.
        func collect(_ candidates: [Vocab]) -> Bool {
            for candidate in candidates {
                guard candidate.id != vocab.id else { continue }
                // Bedeutungsgleiche Karten (gleiche Prompt-Seite) ausschließen – sie wären
                // selbst richtig und dürfen nicht als Distraktor konkurrieren.
                guard !AnswerChecker.isCorrect(typed: promptText(candidate),
                                               expected: promptText(vocab)) else { continue }
                guard seenAnswers.insert(answerText(candidate)).inserted else { continue }
                distractors.append(candidate)
                if distractors.count == 3 { return true }
            }
            return false
        }

        // Tier 1: andere Wörter dieser Runde (nur Referenzen, kein Relationship-Zugriff).
        if !collect(sessionVocabs.shuffled()) {
            if let groupID = vocab.group?.id {
                // Tier 2: restlicher Pool derselben Gruppe.
                if !collect((remainingByGroup[groupID] ?? []).shuffled()) {
                    // Tier 3: übrige Gruppen – nur bei kleinen Runden/Gruppen nötig.
                    let others = remainingByGroup.lazy
                        .filter { $0.key != groupID }
                        .flatMap(\.value)
                    _ = collect(Array(others).shuffled())
                }
            } else {
                // Zielwort ohne Gruppe: der ganze restliche Pool füllt auf.
                _ = collect(remaining.shuffled())
            }
        }
        return ([vocab] + distractors).shuffled()
    }
}

/// Vergleicht Schreib-Antworten (normalisiert, mehrere Varianten via „/“ „,“ „;“).
/// Sowohl die Eingabe als auch die erwartete Antwort werden in Varianten zerlegt,
/// damit z.B. die Eingabe „gehen, laufen“ gegen „gehen / laufen“ matcht.
enum AnswerChecker {
    /// Bewertung einer Schreib-Antwort: exakt zur gefragten Lösung, nur zu einem
    /// bedeutungsgleichen Wort („fast richtig") oder falsch.
    enum AnswerMatch { case correct, synonym, wrong }

    static func isCorrect(typed: String, expected: String) -> Bool {
        let typedVariants = variants(of: typed)
        guard !typedVariants.isEmpty else { return false }
        return !typedVariants.isDisjoint(with: variants(of: expected))
    }

    /// Wie `isCorrect`, aber unterscheidet zusätzlich den „fast richtig"-Fall: passt die
    /// Eingabe nicht zur gefragten Lösung, aber zu einem `synonyms`-Wort (anderes Wort mit
    /// gleicher Bedeutung), ist das Ergebnis `.synonym`. Leere Eingabe ist nie richtig.
    static func evaluate(typed: String, expected: String, synonyms: [String]) -> AnswerMatch {
        if isCorrect(typed: typed, expected: expected) { return .correct }
        if synonyms.contains(where: { isCorrect(typed: typed, expected: $0) }) { return .synonym }
        return .wrong
    }

    /// Zerlegt einen String an „/“ „,“ „;“ in normalisierte, nicht-leere Varianten.
    /// Nicht privat, damit Aufrufer, die dieselbe Eingabe gegen viele Kandidaten prüfen
    /// (siehe `PracticeItem.confusedPair(forTyped:)`), die Zerlegung nur einmal machen.
    static func variants(of s: String) -> Set<String> {
        Set(
            s.split(whereSeparator: { $0 == "/" || $0 == "," || $0 == ";" })
                .map { normalize(String($0)) }
                .filter { !$0.isEmpty }
        )
    }

    private static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
    }
}
