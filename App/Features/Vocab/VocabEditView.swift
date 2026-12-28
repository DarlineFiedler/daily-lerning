import SwiftData
import SwiftUI

/// Anlegen oder Bearbeiten einer Vokabel.
struct VocabEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let vocab: Vocab? // nil = neue Vokabel
    let group: VocabGroup? // Zielgruppe (für neue Vokabel erforderlich)
    /// Optionaler Callback, um statt einer Dublette zur bereits bestehenden Vokabel zu
    /// springen (siehe Duplikat-Dialog). Wenn `nil`, entfällt die „Zur bestehenden
    /// Vokabel"-Aktion.
    let onSelectExisting: ((Vocab) -> Void)?

    @Query(sort: \VocabGroup.sortOrder) private var allGroups: [VocabGroup]

    @State private var word: String
    @State private var meaning: String
    /// Bearbeitbare Zusatzübersetzungen (Sprachcode + Bedeutung, Issue #29). Die
    /// untagged `meaning` bleibt die Primärbedeutung; hier gepflegte Sprachen werden
    /// zusätzlich gespeichert.
    @State private var translations: [TranslationDraft]
    @State private var example: String
    @State private var emoji: String
    @State private var status: LearningStatus
    @State private var topikLevel: TopikLevel?
    @State private var includeInWidget: Bool
    @State private var selectedGroup: VocabGroup?
    /// Sobald der Nutzer das Emoji-Feld selbst anfasst (tippen, Vorschlag übernehmen,
    /// entfernen), überschreibt die automatische Vorschlagslogik es nicht mehr.
    @State private var emojiTouchedManually: Bool
    /// Bestehende Vokabel, deren Wort mit der Eingabe in derselben Gruppe kollidiert – löst
    /// beim Speichern den Warn-Dialog aus (statt still eine Dublette anzulegen).
    @State private var pendingDuplicate: Vocab?
    /// Gecachte Kandidatenliste (alle Vokabeln aller Gruppen), einmal beim Erscheinen aus
    /// `allGroups` befüllt. Vermeidet, `allGroups.flatMap(\.vocabs)` pro Tastenanschlag neu
    /// aufzubauen; im modalen Sheet ist der Bestand stabil.
    @State private var duplicateCandidates: [Vocab] = []
    /// Gecachtes Wort-Duplikat, nur bei tatsächlicher Wort-/Gruppenänderung neu berechnet
    /// (siehe `refreshDuplicateMatch`) statt in jeder `body`-Auswertung.
    @State private var duplicateMatch: DuplicateChecker.Match?

    /// Eine bearbeitbare Zeile im Übersetzungs-Abschnitt (Sprachcode + Bedeutung).
    private struct TranslationDraft: Identifiable {
        let id = UUID()
        var code: String
        var text: String
    }

    init(vocab: Vocab?, group: VocabGroup?, onSelectExisting: ((Vocab) -> Void)? = nil) {
        self.vocab = vocab
        self.group = group ?? vocab?.group
        self.onSelectExisting = onSelectExisting
        _word = State(initialValue: vocab?.word ?? "")
        _meaning = State(initialValue: vocab?.meaning ?? "")
        _translations = State(initialValue: (vocab?.meaningsByLanguage ?? [:])
            .sorted { $0.key < $1.key }
            .map { TranslationDraft(code: $0.key, text: $0.value) })
        _example = State(initialValue: vocab?.example ?? "")
        _emoji = State(initialValue: vocab?.emoji ?? "")
        _status = State(initialValue: vocab?.status ?? .new)
        _topikLevel = State(initialValue: vocab?.topikLevel)
        _includeInWidget = State(initialValue: vocab?.includeInWidget ?? false)
        _selectedGroup = State(initialValue: group ?? vocab?.group)
        // Bestehende Vokabeln mit Emoji gelten als „vom Nutzer gesetzt", damit ein
        // späterer Bedeutungswechsel das gepflegte Emoji nicht automatisch ersetzt.
        _emojiTouchedManually = State(initialValue: (vocab?.emoji?.isEmpty == false))
    }

    /// Aktueller Vorschlag anhand der Bedeutung (oder `nil`, wenn nichts passt).
    private var emojiSuggestion: String? {
        EmojiSuggestionService.suggest(for: meaning)
    }

    private var canSave: Bool {
        !word.trimmingCharacters(in: .whitespaces).isEmpty &&
        !meaning.trimmingCharacters(in: .whitespaces).isEmpty &&
        !hasIncompleteTranslation
    }

    /// Eine Übersetzungszeile ist „halb ausgefüllt", wenn genau eines von Code/Bedeutung
    /// gesetzt ist. Solche Zeilen würden beim Speichern still verworfen (`setMeaning`
    /// ignoriert leere Codes, ein leerer Text entfernt den Eintrag) – daher blockieren sie
    /// das Speichern und werden im Abschnitt als Hinweis markiert (Issue #29).
    private var hasIncompleteTranslation: Bool {
        Self.hasIncompleteTranslation(translations.map { ($0.code, $0.text) })
    }

    /// Testbare Reinform der Prüfung (siehe `hasIncompleteTranslation`).
    static func hasIncompleteTranslation(_ rows: [(code: String, text: String)]) -> Bool {
        rows.contains { row in
            let code = row.code.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return code.isEmpty != text.isEmpty
        }
    }

    /// Berechnet das aktuelle Wort-Duplikat gegen den gecachten Bestand (eigene Vokabel
    /// ausgenommen, Zielgruppe = aktuell gewählte Gruppe) und schreibt es in `duplicateMatch`.
    /// Wird nur bei echter Wort-/Gruppenänderung aufgerufen, nicht pro Render.
    private func refreshDuplicateMatch() {
        duplicateMatch = DuplicateChecker.firstDuplicate(of: word,
                                                         in: selectedGroup ?? group,
                                                         among: duplicateCandidates,
                                                         excluding: vocab)
    }

    /// Dezenter Hinweis, wenn dasselbe Wort bereits in einer **anderen** Gruppe existiert –
    /// reine Info, kein Speicher-Stopp (gleiches Wort in mehreren Gruppen kann gewollt sein).
    private var otherGroupDuplicateHint: String? {
        guard case let .otherGroup(existing) = duplicateMatch else { return nil }
        let groupName = existing.group?.name ?? ""
        return L("vocab.duplicateOtherGroupHint", existing.word, groupName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("vocab.wordPlaceholder"), text: $word)
                        .font(.title3)
                        .accessibilityIdentifier("vocabEdit.word")
                    TextField(L("vocab.meaningPlaceholder"), text: $meaning)
                        .accessibilityIdentifier("vocabEdit.meaning")
                    TextField(L("vocab.examplePlaceholder"), text: $example, axis: .vertical)
                        .lineLimit(2 ... 5)
                } header: {
                    Text(L("vocab.details"))
                } footer: {
                    if let otherGroupDuplicateHint {
                        Label(otherGroupDuplicateHint, systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                translationsSection

                emojiSection

                if !allGroups.isEmpty {
                    Section(L("vocab.group")) {
                        Picker(L("vocab.group"), selection: $selectedGroup) {
                            ForEach(allGroups) { g in
                                Text(g.name).tag(Optional(g))
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }

                Section(L("vocab.status")) {
                    Picker(L("vocab.status"), selection: $status) {
                        ForEach(LearningStatus.allCases) { s in
                            Label(L(s.titleKey), systemImage: s.systemImage).tag(s)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section(L("topik.level")) {
                    Picker(L("topik.level"), selection: $topikLevel) {
                        Text(L("topik.none")).tag(TopikLevel?.none)
                        ForEach(TopikLevel.allCases) { level in
                            Text(L(level.titleKey)).tag(TopikLevel?.some(level))
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    Toggle(isOn: $includeInWidget) {
                        Label(L("vocab.widgetToggle"), systemImage: "lock.iphone")
                    }
                }
            }
            // Solange der Nutzer das Emoji nicht selbst angefasst hat, folgt es
            // automatisch dem Vorschlag zur (sich ändernden) Bedeutung.
            .onChange(of: meaning) {
                guard !emojiTouchedManually else { return }
                emoji = emojiSuggestion ?? ""
            }
            // Dubletten-Erkennung nur bei tatsächlicher Wort-/Gruppenänderung neu berechnen.
            .onAppear {
                duplicateCandidates = allGroups.flatMap(\.vocabs)
                refreshDuplicateMatch()
            }
            .onChange(of: word) { refreshDuplicateMatch() }
            .onChange(of: selectedGroup) { refreshDuplicateMatch() }
            .scrollContentBackground(.hidden)
            .accessibilityIdentifier("screen.vocabEdit")
            .paperBackground()
            .navigationTitle(vocab == nil ? L("vocab.new") : L("vocab.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save"), action: attemptSave)
                        .disabled(!canSave)
                        .accessibilityIdentifier("vocabEdit.save")
                }
            }
            .confirmationDialog(
                L("vocab.duplicateSameGroupTitle", word.trimmingCharacters(in: .whitespacesAndNewlines)),
                isPresented: Binding(
                    get: { pendingDuplicate != nil },
                    set: { if !$0 { pendingDuplicate = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(L("vocab.saveAnyway")) { performSave() }
                if let existing = pendingDuplicate, let onSelectExisting {
                    Button(L("vocab.goToExisting")) {
                        pendingDuplicate = nil
                        onSelectExisting(existing)
                        dismiss()
                    }
                }
                Button(L("common.cancel"), role: .cancel) { pendingDuplicate = nil }
            }
        }
    }

    /// Abschnitt für weitere Bedeutungssprachen (Issue #29): je Zeile ein Sprachcode
    /// (z.B. „en") und die zugehörige Bedeutung. Leere Zeilen werden beim Speichern
    /// verworfen (siehe `Vocab.setMeaning`).
    private var translationsSection: some View {
        Section {
            ForEach($translations) { $draft in
                HStack(spacing: Theme.Spacing.s) {
                    TextField(L("vocab.translationCode"), text: $draft.code)
                        .frame(width: 64)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Divider()
                    TextField(L("vocab.translationMeaning"), text: $draft.text)
                }
            }
            .onDelete { translations.remove(atOffsets: $0) }

            Button {
                translations.append(TranslationDraft(code: "", text: ""))
            } label: {
                Label(L("vocab.translationAdd"), systemImage: "plus.circle")
            }
        } header: {
            Text(L("vocab.translationsSection"))
        } footer: {
            if hasIncompleteTranslation {
                Label(L("vocab.translationIncomplete"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.wrong)
            } else {
                Text(L("vocab.translationsHint"))
            }
        }
    }

    /// Abschnitt für die optionale Emoji-Merkhilfe: großes Vorschau-Emoji, ein Feld für
    /// manuelle Eingabe (Standard-Emoji-Tastatur), Entfernen-Button und – falls vorhanden –
    /// ein Button, um den automatischen Vorschlag zu übernehmen.
    @ViewBuilder private var emojiSection: some View {
        Section {
            HStack(spacing: 12) {
                Text(emoji.isEmpty ? "–" : emoji)
                    .font(.largeTitle)
                    .frame(minWidth: 44)
                    .foregroundStyle(emoji.isEmpty ? Color.secondary : Color.primary)
                    .accessibilityHidden(true)

                TextField(L("vocab.emojiPlaceholder"), text: emojiBinding)

                if !emoji.isEmpty {
                    Button {
                        emoji = ""
                        emojiTouchedManually = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("vocab.emojiRemove"))
                }
            }

            if let suggestion = emojiSuggestion, suggestion != emoji {
                Button {
                    emoji = suggestion
                    emojiTouchedManually = true
                } label: {
                    Label(L("vocab.emojiSuggestion", suggestion), systemImage: "wand.and.stars")
                }
            }
        } header: {
            Text(L("vocab.emojiSection"))
        } footer: {
            Text(L("vocab.emojiHint"))
        }
    }

    /// Binding, das jede manuelle Eingabe auf genau ein Emoji begrenzt und das Feld als
    /// „vom Nutzer angefasst" markiert (siehe `emojiTouchedManually`).
    private var emojiBinding: Binding<String> {
        Binding(
            get: { emoji },
            set: { newValue in
                emojiTouchedManually = true
                // Auf das erste (Emoji-)Zeichen begrenzen – ein einzelnes Symbol als Merkhilfe.
                emoji = newValue.first.map(String.init) ?? ""
            }
        )
    }

    /// Speichern-Button: bei einer Dublette in derselben Gruppe erst warnen (Dialog), sonst
    /// direkt speichern. Ein Treffer in einer anderen Gruppe ist erlaubt (nur Inline-Hinweis).
    private func attemptSave() {
        if case let .sameGroup(existing) = duplicateMatch {
            pendingDuplicate = existing
        } else {
            performSave()
        }
    }

    private func performSave() {
        pendingDuplicate = nil
        let trimmedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMeaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExample = example.trimmingCharacters(in: .whitespacesAndNewlines)

        let target: Vocab
        if let vocab {
            target = vocab
            target.word = trimmedWord
            target.meaning = trimmedMeaning
        } else {
            target = Vocab(word: trimmedWord, meaning: trimmedMeaning, group: selectedGroup ?? group)
            context.insert(target)
        }
        // Zusatzübersetzungen aus den Zeilen neu aufbauen (leere Code-/Textzeilen fallen
        // über `setMeaning` weg; bei doppeltem Code gewinnt die letzte Zeile).
        target.meaningsByLanguage = [:]
        for draft in translations {
            target.setMeaning(draft.text, forLanguage: draft.code)
        }
        target.example = trimmedExample.isEmpty ? nil : trimmedExample
        let trimmedEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        target.emoji = trimmedEmoji.isEmpty ? nil : trimmedEmoji
        target.topikLevel = topikLevel
        target.includeInWidget = includeInWidget
        // Gruppe zuweisen/verschieben (auch aus der Suche heraus möglich).
        if let selectedGroup { target.group = selectedGroup }

        // Status nur überschreiben, wenn manuell geändert.
        if status != target.status {
            target.setStatusManually(status)
        }

        context.saveOrLog()
        AppContentRefresh.afterVocabChange(context: context)
        dismiss()
    }
}
