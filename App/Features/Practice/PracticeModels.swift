import Foundation

/// Lernmodus.
enum PracticeMode: String, CaseIterable, Identifiable {
    case multipleChoice
    case review
    case writing
    case listening
    /// Lückentext: der gespeicherte Beispielsatz mit dem gesuchten Wort als Lücke.
    case cloze

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .multipleChoice: return "practice.mode.multipleChoice"
        case .review: return "practice.mode.review"
        case .writing: return "practice.mode.writing"
        case .listening: return "practice.mode.listening"
        case .cloze: return "practice.mode.cloze"
        }
    }

    var systemImage: String {
        switch self {
        case .multipleChoice: return "list.bullet"
        case .review: return "rectangle.stack"
        case .writing: return "pencil"
        case .listening: return "ear.fill"
        case .cloze: return "square.dashed"
        }
    }

    /// Modi, die aktuell nutzbar sind. Der Hör-Modus fällt weg, wenn keine
    /// koreanische Stimme installiert ist (sonst gäbe es nichts zu hören).
    static var available: [PracticeMode] {
        available(hasVoice: SpeechService.isAvailable())
    }

    /// Wie `available`, aber mit injizierbarer Stimm-Verfügbarkeit – dadurch
    /// unabhängig von der Geräte-Konfiguration testbar.
    static func available(hasVoice: Bool) -> [PracticeMode] {
        allCases.filter { $0 != .listening || hasVoice }
    }
}

/// Abfragerichtung (wählbar; „mixed“ wird pro Wort zufällig aufgelöst).
enum PracticeDirection: String, CaseIterable, Identifiable {
    case wordToMeaning
    case meaningToWord
    case mixed

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .wordToMeaning: return "practice.direction.wordToMeaning"
        case .meaningToWord: return "practice.direction.meaningToWord"
        case .mixed: return "practice.direction.mixed"
        }
    }
}

/// Konkret aufgelöste Richtung für ein einzelnes Wort.
enum ResolvedDirection {
    case wordToMeaning
    case meaningToWord

    static func resolve(_ direction: PracticeDirection) -> ResolvedDirection {
        switch direction {
        case .wordToMeaning: return .wordToMeaning
        case .meaningToWord: return .meaningToWord
        case .mixed: return Bool.random() ? .wordToMeaning : .meaningToWord
        }
    }
}

/// Gemerkte Auswahl (Richtung + Modi) für den „Heute“-Lernvorgang. Kapselt das
/// Serialisieren/Parsen der `@AppStorage`-Werte, damit die Logik unabhängig von
/// der View getestet werden kann.
struct ReviewSelection: Equatable {
    var direction: PracticeDirection = .mixed
    /// Leere Menge = alle Modi (bisheriges Verhalten).
    var modes: Set<PracticeMode> = []
    /// Maximale Wortanzahl pro Durchgang. `nil` = alle heute fälligen Wörter.
    var wordLimit: Int?
    /// Bedeutungssprache (Sprachcode) oder `nil` für die untagged Primärbedeutung
    /// (Issue #29). Ein leerer gespeicherter String bedeutet `nil`.
    var meaningLanguage: String?

    /// Rekonstruiert die Auswahl aus den gespeicherten rawValues. Eine ungültige
    /// Richtung fällt auf `.mixed` zurück; unbekannte oder nicht (mehr) verfügbare
    /// Modi – z.B. Hören ohne installierte koreanische Stimme – werden ausgefiltert.
    /// `wordLimitRaw` ≤ 0 bedeutet „alle Wörter" (`nil`), da `@AppStorage` kein
    /// optionales Int kennt.
    static func load(directionRaw: String, modesRaw: String, wordLimitRaw: Int = 0,
                     meaningLanguageRaw: String = "",
                     available: [PracticeMode] = PracticeMode.available) -> ReviewSelection {
        let direction = PracticeDirection(rawValue: directionRaw) ?? .mixed
        let stored = modesRaw.split(separator: ",").compactMap { PracticeMode(rawValue: String($0)) }
        let meaningLanguage = meaningLanguageRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReviewSelection(direction: direction,
                               modes: Set(stored).intersection(Set(available)),
                               wordLimit: wordLimitRaw > 0 ? wordLimitRaw : nil,
                               meaningLanguage: meaningLanguage.isEmpty ? nil : meaningLanguage)
    }

    /// CSV der Modus-rawValues (stabil sortiert, damit derselbe Zustand denselben
    /// gespeicherten String ergibt) – leer = alle Modi.
    var modesRaw: String {
        modes.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// Für `@AppStorage` speicherbare Wortanzahl – 0 = alle (`nil`).
    var wordLimitRaw: Int { wordLimit ?? 0 }

    /// Für `@AppStorage` speicherbarer Sprachcode – leerer String = Standard (`nil`).
    var meaningLanguageRaw: String { meaningLanguage ?? "" }

    /// Wie viele Wörter aus einem Pool von `poolCount` fälligen tatsächlich
    /// abgefragt werden: die Begrenzung greift, sonst der ganze Pool. Spiegelt das
    /// `prefix` in `PracticeSession`, damit die Start-Bar keine zu hohe Zahl zeigt.
    func effectiveCount(poolCount: Int) -> Int {
        min(poolCount, wordLimit ?? poolCount)
    }
}

/// Wie die „Heute"-Runde geöffnet wird (#259): Die Gieß-Karte startet sie mit einem Tipp
/// sofort mit der gemerkten Auswahl (`quickStart`); „Anpassen" bzw. Deep-Links zeigen
/// zuerst den Konfigurationsschritt (`configure`).
enum ReviewLaunch: Hashable, Identifiable {
    case quickStart
    case configure

    var id: Self { self }

    /// Ob beim Öffnen direkt eine Session gestartet wird: nur beim Schnellstart, wenn keine
    /// Runde mehr läuft (die wird stattdessen fortgesetzt) und es überhaupt Wörter gibt
    /// (sonst bleibt der Leerzustand sichtbar).
    func autoStarts(hasActiveSession: Bool, hasDueWords: Bool) -> Bool {
        self == .quickStart && !hasActiveSession && hasDueWords
    }
}

/// Konfiguration eines Lernvorgangs.
struct PracticeConfig {
    /// Leere Menge = alle Status.
    var statuses: Set<LearningStatus> = []
    var direction: PracticeDirection = .wordToMeaning
    /// Leere Menge = alle Modi (= Mix über alles).
    var modes: Set<PracticeMode> = []
    /// Maximale Wortanzahl pro Durchgang. `nil` = alle.
    var wordLimit: Int?
    /// Bedeutungssprache für diese Session (Sprachcode, z.B. `"en"`) oder `nil` für die
    /// untagged Primärbedeutung. Fehlt die Sprache an einer Vokabel, greift der Fallback
    /// (siehe `Vocab.meaning(forLanguage:)`, Issue #29).
    var meaningLanguage: String?
    /// „Endgegner"-Modus: rein visuelle Kampf-Schicht (HP-Leiste, Sieg/Niederlage)
    /// über der Runde (Issue #89). Ändert die Lern-Logik nicht.
    var bossMode = false
    /// „Prüfungssimulation": zeitlimitierte TOPIK-Runde mit Prüfungs-Auswertung
    /// (Issue #94). Läuft über dieselbe Engine und zählt regulär mit (SRS/XP/Streak);
    /// nur Countdown und Ergebnis-Screen liegen darüber.
    var examMode = false

    var resolvedModes: [PracticeMode] {
        modes.isEmpty ? PracticeMode.available : Array(modes)
    }

    /// Reine Lückentext-Runde. Nur dann ist ein leeres Ergebnis auf fehlende Beispiel-
    /// sätze zurückzuführen (steuert die passende Leer-Meldung).
    var isClozeOnlySession: Bool { modes == [.cloze] }
}
