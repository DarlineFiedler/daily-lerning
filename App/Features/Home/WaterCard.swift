import SwiftUI

/// Texte und Zustand der „Heute gießen"-Karte, abgeleitet aus der Tagesportion (#258).
/// Aus der View herausgezogen, damit die Zustandslogik ohne UI testbar ist.
struct WaterCardContent: Equatable {
    /// Inhalt des runden Badges links (Wortzahl bzw. Haken).
    let badge: String
    let title: String
    let subtitle: String
    /// Ob ein Tipp eine Runde startet (offene Portion oder Bonusrunde).
    let isTappable: Bool
    /// Ob der Link „Anpassen" erscheint (#259). Nicht bei einer pausierten Runde: Das Sheet
    /// setzt dann diese Runde fort, eine geänderte Auswahl käme also gar nicht zum Tragen.
    let showsCustomize: Bool

    init(portion: DailyPlan.Portion, hasPausedRound: Bool = false) {
        switch portion.state {
        case .open:
            let count = portion.words.count
            badge = "\(count)"
            title = L("garden.water.title")
            subtitle = L("garden.water.subtitle", count, Self.estimatedMinutes(count))
            isTappable = true
        case .portionDone:
            badge = "✓"
            title = L("garden.water.done.title")
            subtitle = L("garden.water.done.bonus", portion.bonusWords.count)
            isTappable = true
        case .allDone, .none:
            badge = "0"
            title = L("garden.water.none.title")
            subtitle = L("garden.water.none.subtitle")
            isTappable = false
        }
        showsCustomize = isTappable && !hasPausedRound
    }

    /// Grobe Schätzung: etwa eine halbe Minute pro Wort, mindestens eine Minute.
    static func estimatedMinutes(_ count: Int) -> Int {
        max(1, Int((Double(count) * 0.5).rounded(.up)))
    }
}

/// „Heute gießen"-Karte der Startseite: offene Tagesportion, „Fertig für heute" mit
/// Bonusrunde oder „Garten gegossen" (#258). Ein Tipp auf die Karte startet die Runde sofort
/// mit der gemerkten Auswahl; „Anpassen" öffnet vorher die Konfiguration (#259).
struct WaterCard: View {
    let content: WaterCardContent
    let onStart: () -> Void
    let onCustomize: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            startButton
            if content.showsCustomize {
                Button(L("garden.water.customize"), action: onCustomize)
                    .font(.appMono(12))
                    .foregroundStyle(Theme.inkSecondary)
                    .underline()
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("garden.waterCard.customize")
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .paperCard(padding: 14)
    }

    private var startButton: some View {
        Button { if content.isTappable { onStart() } } label: {
            HStack(spacing: 14) {
                Text(content.badge)
                    .font(.appDisplay(18))
                    .foregroundStyle(Color(hex: "#F2E9D8"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 44, height: 44)
                    .background(content.isTappable ? Theme.leaf : Theme.inkFaint, in: Circle())
                    // Feste Badge-Größe: Zahl im Kreis halten statt ihn zu sprengen.
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title)
                        .font(.appHeadline)
                        .foregroundStyle(Theme.ink)
                    Text(content.subtitle)
                        .font(.appMono(13))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 4)
                if content.isTappable {
                    Text(L("garden.water.go") + " →")
                        .font(.appDisplay(18, weight: .regular))
                        .foregroundStyle(Theme.vermillion)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!content.isTappable)
        .accessibilityElement(children: .combine)
        .accessibilityHint(content.isTappable ? L("home.today.a11y.hint") : "")
        .accessibilityIdentifier("garden.waterCard")
    }
}
