import Foundation

/// Ermittelt den heutigen Tagesplan für die Home-Karte und die Wiederholungs-Session.
///
/// Tagesbasiert (nicht SRS-Intervalle): Ein Wort ist „für heute erledigt", sobald es heute
/// mindestens einmal bearbeitet wurde (`lastPracticedAt` = heute) – egal ob richtig oder falsch.
/// Zentral definiert, damit `HomeView` und `ReviewSessionView` nicht auseinanderdriften.
///
/// Wörter aus archivierten Gruppen sind „pausiert" und zählen nie zum Tagesplan. Der Filter
/// sitzt (zusätzlich zu evtl. Vorfiltern der Aufrufer) hier, damit ihn kein Aufrufer
/// vergessen kann (Issue #197).
enum DailyPlan {
    /// Was heute ansteht.
    enum Kind: Equatable {
        case learn // Offene Wörter „Am Lernen" / „Fast gelernt"
        case review // Nur noch „Gelernt"-Wörter aufzufrischen
        case done // Alles für heute erledigt (es gibt aber Wörter im Lernprozess)
        case none // Nichts zu tun (nur neue / keine Wörter)
    }

    struct Result {
        let kind: Kind
        /// Die heute noch offenen Wörter (leer bei `.done`/`.none`).
        let words: [Vocab]
    }

    /// Berechnet den heutigen Plan aus allen Vokabeln (gesamter Rückstand, ohne Portion –
    /// Home-Karte und Runde nutzen seit #258 `portion(...)`). `now` ist injizierbar (Tests).
    static func today(from vocabs: [Vocab], now: Date = .now) -> Result {
        let partition = partition(vocabs, now: now)

        if !partition.toLearn.isEmpty { return Result(kind: .learn, words: partition.toLearn) }
        if !partition.toReview.isEmpty { return Result(kind: .review, words: partition.toReview) }

        // Nichts mehr offen: „alles erledigt" nur zeigen, wenn überhaupt Wörter im Lernprozess
        // sind (also schon mindestens einmal durchgenommen wurden, Status ≠ „Neu").
        if !partition.inProgress.isEmpty || !partition.learned.isEmpty {
            return Result(kind: .done, words: [])
        }
        return Result(kind: .none, words: [])
    }

    /// Anzahl der heute noch offenen Wörter **der Tagesportion** – für App-Icon-Badge und
    /// Üben-Button (#258). Tagesbasiert wie `today(...)`: neue, nie geübte Wörter (Status
    /// „Neu") sind ausgeschlossen. `portionSize == nil` zählt alle heute offenen Wörter.
    static func openWordCount(from vocabs: [Vocab], portionSize: Int? = DailyPortion.current,
                              now: Date = .now) -> Int {
        portion(from: vocabs, size: portionSize, now: now).words.count
    }

    // MARK: - Tagesportion (#258)

    /// Zustand der heutigen Portion für die Home-Karte.
    enum PortionState: Equatable {
        case open // Von der Portion ist noch etwas offen
        case portionDone // Portion geschafft, es gäbe aber noch offene Wörter (Bonus)
        case allDone // Alles für heute erledigt (es gibt Wörter im Lernprozess)
        case none // Nichts zu tun (nur neue / keine Wörter)
    }

    /// Die heutige Tagesportion: statt eines mit dem Wortschatz wachsenden Bergs nur eine
    /// feste Anzahl Wörter pro Tag – mit einem klaren „Fertig für heute" (#258).
    struct Portion {
        let state: PortionState
        /// Die noch offenen Wörter der Portion, nach Priorität sortiert.
        let words: [Vocab]
        /// Die nächsten offenen Wörter für eine freiwillige Bonusrunde (eine Portion groß,
        /// bei „alle" sämtliche offenen Wörter). Unabhängig davon, ob die Portion erfüllt ist.
        let bonusWords: [Vocab]
    }

    /// Berechnet die heutige Portion. Heute schon bearbeitete Wörter im Lernprozess
    /// (egal über welchen Weg geübt – auch heute erstmals gelernte, bewusst so entschieden:
    /// „Gegossen ist gegossen") zählen auf die Portion an; offen bleibt
    /// `size − erledigt`, höchstens so viele wie heute überhaupt offen sind.
    /// Reihenfolge: erst „Am Lernen"/„Fast gelernt", dann „Gelernt" – jeweils das am
    /// längsten nicht geübte Wort zuerst. `size == nil` = alle heute offenen Wörter.
    static func portion(from vocabs: [Vocab], size: Int?, now: Date = .now) -> Portion {
        let partition = partition(vocabs, now: now)
        let open = longestUnpracticedFirst(partition.toLearn) + longestUnpracticedFirst(partition.toReview)
        guard let size else {
            return Portion(state: open.isEmpty ? emptyState(partition) : .open, words: open, bonusWords: open)
        }
        let handledToday = (partition.inProgress.count - partition.toLearn.count)
            + (partition.learned.count - partition.toReview.count)
        let remaining = max(0, size - handledToday)
        let words = Array(open.prefix(remaining))
        let bonus = Array(open.prefix(max(size, 1)))
        let state: PortionState
        if !words.isEmpty {
            state = .open
        } else if !open.isEmpty {
            state = .portionDone
        } else {
            state = emptyState(partition)
        }
        return Portion(state: state, words: words, bonusWords: bonus)
    }

    /// Zustand, wenn heute nichts mehr offen ist (wie `today(...)`: `.done` vs. `.none`).
    private static func emptyState(_ partition: Partition) -> PortionState {
        partition.inProgress.isEmpty && partition.learned.isEmpty ? .none : .allDone
    }

    /// Nie geübte Wörter zuerst, danach aufsteigend nach letzter Übung. Bei Gleichstand
    /// entscheiden Anlagedatum und ID – unabhängig von der Reihenfolge der Eingabe, damit
    /// Home-Karte und Runde (unterschiedlich sortierte Queries) dieselbe Portion wählen.
    private static func longestUnpracticedFirst(_ vocabs: [Vocab]) -> [Vocab] {
        vocabs.sorted { lhs, rhs in
            let left = lhs.lastPracticedAt ?? .distantPast
            let right = rhs.lastPracticedAt ?? .distantPast
            if left != right { return left < right }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Die tagesbasierte Aufteilung aller Vokabeln – gemeinsame Grundlage von
    /// `today(...)` und `openWordCount(...)`.
    private struct Partition {
        /// Alle Wörter im Lernprozess (`learning`/`almostLearned`), unabhängig von heute.
        let inProgress: [Vocab]
        /// Alle bereits gelernten Wörter, unabhängig von heute.
        let learned: [Vocab]
        /// Heute noch offene Lern-Wörter (aus `inProgress`, heute nicht bearbeitet).
        let toLearn: [Vocab]
        /// Heute noch offene Wiederhol-Wörter (aus `learned`, heute nicht bearbeitet).
        let toReview: [Vocab]
    }

    /// Teilt die Vokabeln in die Lern- (`learning`/`almostLearned`) und Wiederhol-Stufe
    /// (`learned`) auf und filtert jeweils die heute schon bearbeiteten heraus.
    /// Wörter aus archivierten Gruppen werden vorab verworfen.
    private static func partition(_ allVocabs: [Vocab], now: Date) -> Partition {
        let calendar = Calendar.current
        func handledToday(_ vocab: Vocab) -> Bool {
            guard let last = vocab.lastPracticedAt else { return false }
            return calendar.isDate(last, inSameDayAs: now)
        }

        let vocabs = allVocabs.filter { $0.group?.isArchived != true }
        let inProgress = vocabs.filter { $0.status == .learning || $0.status == .almostLearned }
        let learned = vocabs.filter { $0.status == .learned }
        return Partition(
            inProgress: inProgress,
            learned: learned,
            toLearn: inProgress.filter { !handledToday($0) },
            toReview: learned.filter { !handledToday($0) }
        )
    }
}

/// Einstellung „Tagesportion" (#258): wie viele Wörter die Home-Karte pro Tag anbietet.
/// Liegt in der App-Group-Suite (wie Ziel/Badge), damit `AppReset` sie mit zurücksetzt.
enum DailyPortion {
    static let key = "daily.portion"
    /// Standard für neue und bestehende Installationen (kein gespeicherter Wert).
    static let defaultSize = 10
    /// Wählbare Größen (`nil` = alle).
    static let options: [Int?] = [5, 10, 20, nil]

    /// Gespeicherter Rohwert → Portionsgröße. `0` (oder negativ) bedeutet „alle" (`nil`),
    /// da `@AppStorage` kein optionales Int kennt. Werte außerhalb der Optionen rasten auf
    /// die nächstgelegene Option ein, damit Einstellung und Verhalten nie auseinanderlaufen.
    static func size(from raw: Int) -> Int? {
        guard raw > 0 else { return nil }
        let sizes = options.compactMap { $0 }
        return sizes.min { abs($0 - raw) < abs($1 - raw) } ?? defaultSize
    }

    /// Rohwert, wie ihn die Auswahl anzeigt (eingerastet auf eine Option).
    static func normalizedRaw(_ raw: Int) -> Int {
        Self.raw(from: size(from: raw))
    }

    /// Rohwert für `@AppStorage` – `0` = alle.
    static func raw(from size: Int?) -> Int {
        size ?? 0
    }

    /// Aktuell eingestellte Portion; ohne gespeicherten Wert gilt `defaultSize`.
    static func stored(in defaults: UserDefaults) -> Int? {
        guard defaults.object(forKey: key) != nil else { return defaultSize }
        return size(from: defaults.integer(forKey: key))
    }

    static var current: Int? { stored(in: AppGroup.defaults) }
}
