import SwiftData

/// Eine fertig aufgebaute Runde, die `PracticeConfigView` beim Tipp auf „Start"
/// einmalig erzeugt und als Navigationsziel hält (Issue #208). Vorher entstand die
/// Session im `navigationDestination`-Builder bei jeder Body-Auswertung neu (Mischen,
/// `buildItems`, Confusion-Fetch) – und wurde sofort wieder verworfen.
@MainActor
enum PracticeLaunch: Identifiable, Hashable {
    /// Reguläre Übungsrunde.
    case practice(PracticeSession)
    /// Prüfungssimulation: reguläre Engine mit Countdown und Prüfungs-Auswertung.
    case exam(PracticeSession, level: TopikLevel?)
    /// Endgegner-Kampf, von den Lern-Statistiken getrennt.
    case boss(BossSession)

    nonisolated var id: ObjectIdentifier {
        switch self {
        case let .practice(session), let .exam(session, _): ObjectIdentifier(session)
        case let .boss(session): ObjectIdentifier(session)
        }
    }

    // `navigationDestination(item:)` verlangt `Hashable`; Gleichheit = dieselbe Session.
    nonisolated static func == (lhs: PracticeLaunch, rhs: PracticeLaunch) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Baut die passende Runde. Die Prüfung hat Vorrang vor dem Endgegner-Modus
    /// (wie bisher in der View).
    static func make(
        vocabs: [Vocab],
        distractorPool: [Vocab],
        config: PracticeConfig,
        examLevel: TopikLevel?,
        context: ModelContext
    ) -> PracticeLaunch {
        if config.examMode {
            return .exam(
                PracticeSession(vocabs: vocabs, distractorPool: distractorPool, config: config, context: context),
                level: examLevel
            )
        }
        if config.bossMode {
            return .boss(BossSession(vocabs: vocabs, distractorPool: distractorPool, config: config, context: context))
        }
        return .practice(
            PracticeSession(vocabs: vocabs, distractorPool: distractorPool, config: config, context: context)
        )
    }
}
