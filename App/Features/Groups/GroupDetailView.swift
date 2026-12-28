import SwiftData
import SwiftUI

/// Detailansicht einer Gruppe: Kopf-Karte mit Fortschritt, Vokabelliste als Karten,
/// Status-Filter-Chips (Mehrfachauswahl), Hinzufügen, Lernen starten. Über den
/// Auswahl-Modus lassen sich mehrere Wörter markieren und ihr Status setzen oder
/// zurücksetzen; einzeln und gruppenweit geht das ebenfalls.
struct GroupDetailView: View {
    @Bindable var group: VocabGroup
    @Environment(\.modelContext) private var context
    @Query(sort: \VocabGroup.sortOrder) private var allGroups: [VocabGroup]

    @State private var selectedStatuses: Set<LearningStatus> = []
    @State private var showingNew = false
    @State private var editingVocab: Vocab?
    @State private var showingPractice = false
    @State private var showingProblemPractice = false
    @State private var pendingDelete: Vocab?

    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var showingGarden = false
    @State private var showingResetGroup = false
    @State private var pendingResetVocab: Vocab?

    private var vocabs: [Vocab] {
        group.vocabs
            .filter { selectedStatuses.isEmpty || selectedStatuses.contains($0.status) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    private var selectedVocabs: [Vocab] {
        group.vocabs.filter { selection.contains($0.id) }
    }

    /// Gruppen, in die die aktuelle Auswahl verschoben werden kann: alle aktiven
    /// Gruppen außer der aktuellen (archivierte sind pausiert und scheiden aus).
    private var moveTargets: [VocabGroup] {
        allGroups.filter { !$0.isArchived && $0.id != group.id }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.m) {
                header
                if group.vocabs.isEmpty {
                    emptyState
                } else {
                    viewModePicker
                    if showingGarden {
                        VocabGardenView(vocabs: group.vocabs, colorHex: group.colorHex)
                    } else {
                        filterChips
                        ForEach(vocabs) { vocab in
                            row(vocab)
                        }
                    }
                }
            }
            .padding(Theme.Spacing.m)
        }
        .accessibilityIdentifier("screen.groupDetail")
        .paperBackground()
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .sheet(isPresented: $showingNew) {
            VocabEditView(vocab: nil, group: group, onSelectExisting: openExisting)
        }
        .sheet(item: $editingVocab) { vocab in
            VocabEditView(vocab: vocab, group: group, onSelectExisting: openExisting)
        }
        .sheet(isPresented: $showingPractice, onDismiss: AppContentRefresh.practiceSheetDismissed) { PracticeConfigView() }
        .sheet(isPresented: $showingProblemPractice, onDismiss: AppContentRefresh.practiceSheetDismissed) {
            PracticeConfigView(preselected: [group], problemsOnly: true)
        }
        .confirmationDialog(
            L("vocab.deleteConfirm"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("common.delete"), role: .destructive) {
                if let vocab = pendingDelete { delete(vocab) }
            }
            .accessibilityIdentifier("vocab.deleteConfirm")
            Button(L("common.cancel"), role: .cancel) { pendingDelete = nil }
        }
        .confirmationDialog(
            L("vocab.resetConfirm"),
            isPresented: Binding(
                get: { pendingResetVocab != nil },
                set: { if !$0 { pendingResetVocab = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("common.reset"), role: .destructive) {
                if let vocab = pendingResetVocab { apply(.new, to: [vocab]) }
                pendingResetVocab = nil
            }
            Button(L("common.cancel"), role: .cancel) { pendingResetVocab = nil }
        }
        .confirmationDialog(
            L("group.resetAllConfirm"),
            isPresented: $showingResetGroup,
            titleVisibility: .visible
        ) {
            Button(L("common.reset"), role: .destructive) { apply(.new, to: group.vocabs) }
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    // MARK: - Zeile

    @ViewBuilder
    private func row(_ vocab: Vocab) -> some View {
        let card = VocabRow(
            vocab: vocab,
            isSelecting: isSelecting,
            isSelected: selection.contains(vocab.id)
        ) {
            if isSelecting {
                selection.toggle(vocab.id)
            } else {
                editingVocab = vocab
            }
        }
        .cardStyle(padding: Theme.Spacing.s + 4)

        if isSelecting {
            card
        } else {
            card.contextMenu { rowMenu(vocab) }
        }
    }

    @ViewBuilder
    private func rowMenu(_ vocab: Vocab) -> some View {
        Button { editingVocab = vocab } label: {
            Label(L("common.edit"), systemImage: "pencil")
        }
        Menu {
            ForEach(LearningStatus.allCases) { status in
                Button { apply(status, to: [vocab]) } label: {
                    Label(L(status.titleKey), systemImage: status.systemImage)
                }
            }
        } label: {
            Label(L("vocab.changeStatus"), systemImage: "arrow.triangle.2.circlepath")
        }
        Button { pendingResetVocab = vocab } label: {
            Label(L("common.reset"), systemImage: "arrow.counterclockwise")
        }
        Button(role: .destructive) { pendingDelete = vocab } label: {
            Label(L("common.delete"), systemImage: "trash")
        }
        .accessibilityIdentifier("vocabMenu.delete")
    }

    // MARK: - Toolbar & untere Leiste

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(L("common.cancel")) { exitSelection() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("common.selectAll")) { toggleSelectAll() }
            }
        } else {
            if !group.vocabs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { overflowMenu }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingNew = true } label: {
                    Image(systemName: "plus.circle.fill").font(.appTitle3)
                }
                .accessibilityIdentifier("groupDetail.addVocab")
            }
        }
    }

    private var overflowMenu: some View {
        Menu {
            Button { isSelecting = true } label: {
                Label(L("common.select"), systemImage: "checkmark.circle")
            }
            Button(role: .destructive) { showingResetGroup = true } label: {
                Label(L("group.resetAll"), systemImage: "arrow.counterclockwise")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    /// Einmal pro Body-Auswertung ermittelt, statt das Prädikat inline im ViewBuilder
    /// zu wiederholen (siehe [[Vocab]] `isProblemWord`).
    private var hasProblemWords: Bool { group.vocabs.contains(where: \.isProblemWord) }

    @ViewBuilder
    private var bottomBar: some View {
        if isSelecting {
            selectionBar
        } else if !group.vocabs.isEmpty {
            VStack(spacing: Theme.Spacing.s) {
                Button { showingPractice = true } label: {
                    Label(L("practice.start"), systemImage: "play.fill")
                }
                .buttonStyle(.primary)

                if hasProblemWords {
                    Button { showingProblemPractice = true } label: {
                        Label(L("practice.problems.start"), systemImage: "exclamationmark.triangle.fill")
                    }
                    .buttonStyle(.secondary(tint: Theme.wrong))
                }
            }
            .padding(Theme.Spacing.m)
            .background(
            Theme.paper.overlay(Rectangle().fill(Theme.hairline).frame(height: 1), alignment: .top)
        )
        }
    }

    private var selectionBar: some View {
        // Verschiebe-Ziele einmal auswerten (sonst für Leer-Prüfung und Menü-Liste 2×).
        let targets = moveTargets
        return HStack(spacing: Theme.Spacing.m) {
            Text(L("vocab.selectedCount", selection.count))
                .font(.appSubheadline.weight(.semibold))
            Spacer()
            Menu {
                ForEach(LearningStatus.allCases) { status in
                    Button { apply(status, to: selectedVocabs) } label: {
                        Label(L(status.titleKey), systemImage: status.systemImage)
                    }
                }
            } label: {
                Label(L("vocab.setStatus"), systemImage: "circle.lefthalf.filled")
            }
            if !targets.isEmpty {
                Menu {
                    ForEach(targets) { target in
                        Button { move(selectedVocabs, to: target) } label: {
                            Label(target.name, systemImage: "rectangle.stack.fill")
                        }
                    }
                } label: {
                    Label(L("vocab.moveToGroup"), systemImage: "folder")
                }
            }
            Button { apply(.new, to: selectedVocabs) } label: {
                Label(L("common.reset"), systemImage: "arrow.counterclockwise")
            }
        }
        .font(.appSubheadline.weight(.medium))
        .disabled(selection.isEmpty)
        .padding(Theme.Spacing.m)
        .background(
            Theme.paper.overlay(Rectangle().fill(Theme.hairline).frame(height: 1), alignment: .top)
        )
    }

    // MARK: - Kopf-Karte & Filter

    private var header: some View {
        let (learned, fraction) = group.mastery
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.name)
                    .font(.appDisplay(22))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Spacer()
                Text(L("group.wordCount", group.vocabCount))
                    .font(.appMono(11))
                    .foregroundStyle(Theme.inkMuted)
            }
            if group.vocabCount > 0 {
                PlantRow(group: group)
                MasteryBar(fraction: fraction, height: 10)
                Text("\(learned) / \(group.vocabCount) · \(L("status.learned"))")
                    .font(.appMono(11))
                    .foregroundStyle(Theme.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: Theme.Spacing.l)
        .groupAccent(Color(hex: group.colorHex))
    }

    /// Umschalter zwischen klassischer Liste und der Garten-Ansicht (Issue #92).
    private var viewModePicker: some View {
        Picker("", selection: $showingGarden) {
            Text(L("garden.list")).tag(false)
            Text(L("garden.garden")).tag(true)
        }
        .pickerStyle(.segmented)
    }

    private var filterChips: some View {
        FlowChips {
            ForEach(LearningStatus.allCases) { status in
                SelectableChip(
                    title: L(status.titleKey),
                    systemImage: status.systemImage,
                    tint: status.color,
                    isSelected: selectedStatuses.contains(status)
                ) { selectedStatuses.toggle(status) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: "text.book.closed")
                .font(.system(size: 48))
                .foregroundStyle(Color(hex: group.colorHex))
            Text(L("vocab.empty"))
                .font(.appBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button { showingNew = true } label: {
                Label(L("common.add"), systemImage: "plus")
            }
            .buttonStyle(.secondary(tint: Color(hex: group.colorHex)))
            .padding(.horizontal, Theme.Spacing.xl)
        }
        .padding(.top, Theme.Spacing.xl)
    }

    // MARK: - Aktionen

    private func toggleSelectAll() {
        let ids = Set(vocabs.map(\.id))
        if selection.isSuperset(of: ids) {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
    }

    private func exitSelection() {
        isSelecting = false
        selection.removeAll()
    }

    /// Setzt den Status für die übergebenen Wörter (inkl. Zähler & Wiederholungsplan
    /// über `setStatusManually`), speichert einmalig und verlässt den Auswahl-Modus.
    private func apply(_ status: LearningStatus, to targets: [Vocab]) {
        for vocab in targets { vocab.setStatusManually(status) }
        context.saveOrLog()
        AppContentRefresh.afterVocabChange(context: context)
        exitSelection()
    }

    private func delete(_ vocab: Vocab) {
        context.delete(vocab)
        context.saveOrLog()
        pendingDelete = nil
        AppContentRefresh.afterVocabChange(context: context)
    }

    /// Verschiebt die übergebenen Wörter in eine andere Gruppe. Lernstand/Fortschritt/
    /// Widget-Flag bleiben unverändert – nur die Gruppenzugehörigkeit ändert sich.
    /// Verschobene Wörter verschwinden automatisch aus der aktuellen Ansicht
    /// (SwiftData-Beziehung aktualisiert sich).
    private func move(_ vocabs: [Vocab], to target: VocabGroup) {
        for vocab in vocabs { vocab.group = target }
        context.saveOrLog()
        AppContentRefresh.afterVocabChange(context: context)
        exitSelection()
    }

    /// Öffnet aus dem Duplikat-Dialog heraus die bestehende Vokabel. Der aufrufende Editor
    /// schließt sich selbst (`dismiss`); wir ziehen das Bearbeiten-Sheet nach, sobald das
    /// „Neu"-Sheet zu ist, damit der Sheet-Wechsel nicht verschluckt wird.
    private func openExisting(_ vocab: Vocab) {
        showingNew = false
        DispatchQueue.main.async { editingVocab = vocab }
    }
}
