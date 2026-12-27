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

    init(portion: DailyPlan.Portion) {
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
    }

    /// Grobe Schätzung: etwa eine halbe Minute pro Wort, mindestens eine Minute.
    static func estimatedMinutes(_ count: Int) -> Int {
        max(1, Int((Double(count) * 0.5).rounded(.up)))
    }
}

/// „Heute gießen"-Karte der Startseite: offene Tagesportion, „Fertig für heute" mit
/// Bonusrunde oder „Garten gegossen" (#258).
struct WaterCard: View {
    let content: WaterCardContent
    let onStart: () -> Void

    var body: some View {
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
                    Text("→")
                        .font(.appDisplay(22, weight: .regular))
                        .foregroundStyle(Theme.vermillion)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard(padding: 14)
        }
        .buttonStyle(.plain)
        .disabled(!content.isTappable)
        .accessibilityElement(children: .combine)
        .accessibilityHint(content.isTappable ? L("home.today.a11y.hint") : "")
        .accessibilityIdentifier("garden.waterCard")
    }
}
