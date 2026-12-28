import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Importiert mehrere Vokabeln auf einmal – per eingefügtem Text oder Datei
/// (.csv/.txt). Format: eine Zeile pro Vokabel, `Wort ; Bedeutung ; Beispiel`.
struct VocabImportView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \VocabGroup.sortOrder) private var groups: [VocabGroup]

    enum Target: Hashable {
        case existing(VocabGroup)
        case new
    }

    @State private var text = ""
    @State private var target: Target = .new
    @State private var newGroupName = ""
    @State private var showFileImporter = false
    /// Fehlermeldung beim Einlesen einer Datei (zu groß, zu viele Zeilen, unlesbar); `nil` = kein Fehler.
    @State private var fileErrorMessage: String?
    /// Per Datei geladene, bereits geparste Zeilen. Der Dateiinhalt wird bewusst NICHT in den
    /// `TextEditor` geschrieben – ein mehrere MB großer Text friert ihn ein (Issue #209).
    @State private var loadedFile: LoadedFile?
    /// Kennung des zuletzt gestarteten Datei-Ladevorgangs: Ein langsamer älterer Lauf darf das
    /// Ergebnis einer später gewählten Datei nicht überschreiben.
    @State private var fileLoadID = UUID()
    /// Import bei flüchtigem Notfall-Store abgelehnt (Issue #163) → Hinweis statt stillem No-Op.
    @State private var writeBlocked = false
    /// Aktiver Niveau-Filter (`nil` = alle Niveaus importieren). Nur relevant, wenn die
    /// eingefügten Daten überhaupt eine TOPIK-Spalte enthalten (siehe `hasLevels`).
    @State private var levelFilter: TopikLevel?
    /// Gecachtes Parse-Ergebnis, nur bei tatsächlicher Textänderung neu berechnet (siehe
    /// `.onChange(of: text)`) statt `VocabCSV.parse(text)` mehrfach pro Tastenanschlag.
    @State private var parsedRows: [VocabCSV.Row] = []
    /// Laufender Hintergrund-Parse; wird bei erneuter Textänderung abgebrochen, damit ein
    /// veraltetes Ergebnis das aktuelle nicht überschreibt (Issue #142).
    @State private var parseTask: Task<Void, Never>?

    struct LoadedFile {
        let name: String
        let rows: [VocabCSV.Row]
    }

    /// Quelle der Zeilen: eine geladene Datei hat Vorrang vor dem eingefügten Text.
    private var sourceRows: [VocabCSV.Row] { loadedFile?.rows ?? parsedRows }

    /// Gibt es überhaupt Eingaben, zu denen eine Vorschau angezeigt werden soll?
    private var hasInput: Bool { loadedFile != nil || !text.isEmpty }

    /// Enthalten die Daten mindestens eine eingestufte Zeile? Nur dann blenden
    /// wir den Niveau-Filter ein (alte Pakete ohne Spalte bleiben unverändert).
    private var hasLevels: Bool { sourceRows.contains { $0.topik != nil } }

    /// Die tatsächlich zu importierenden Zeilen nach Anwenden des Niveau-Filters.
    private var filteredRows: [VocabCSV.Row] {
        guard let levelFilter else { return sourceRows }
        return sourceRows.filter { $0.topik == levelFilter }
    }

    /// Zu viele Zeilen für einen Import (Issue #209) – Import wird dann gesperrt.
    private var exceedsRowLimit: Bool { VocabImportFile.exceedsRowLimit(filteredRows.count) }

    private var canImport: Bool {
        guard !filteredRows.isEmpty, !exceedsRowLimit else { return false }
        switch target {
        case .existing: return true
        case .new: return !newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("vocab.group"), selection: $target) {
                        ForEach(groups) { group in
                            Text(group.name).tag(Target.existing(group))
                        }
                        Text(L("import.newGroup")).tag(Target.new)
                    }
                    if target == .new {
                        TextField(L("group.namePlaceholder"), text: $newGroupName)
                    }
                } header: {
                    Text(L("import.target"))
                }

                Section {
                    if let loadedFile {
                        HStack {
                            Label(L("import.fileLoaded", loadedFile.name, loadedFile.rows.count),
                                  systemImage: "doc.text")
                                .lineLimit(2)
                            Spacer()
                            Button(role: .destructive) {
                                self.loadedFile = nil
                                fileLoadID = UUID()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L("import.removeFile"))
                        }
                    } else {
                        TextEditor(text: $text)
                            .frame(minHeight: 140)
                            .font(.appBody)
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label(L("import.fromFile"), systemImage: "doc.badge.plus")
                    }
                } header: {
                    Text(L("import.paste"))
                } footer: {
                    Text(L("import.formatHint"))
                }

                if hasLevels {
                    Section {
                        Picker(L("import.levelFilter"), selection: $levelFilter) {
                            Text(L("import.levelAll")).tag(TopikLevel?.none)
                            ForEach(TopikLevel.allCases) { level in
                                Text(L(level.titleKey)).tag(TopikLevel?.some(level))
                            }
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text(L("import.levelSection"))
                    }
                }

                if hasInput {
                    Section {
                        Text(L("import.preview", filteredRows.count))
                            .foregroundStyle(filteredRows.isEmpty ? .secondary : .primary)
                        if exceedsRowLimit {
                            Text(L("import.tooManyRows", VocabImportFile.maxRows))
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .paperBackground()
            .navigationTitle(L("settings.data.import"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("import.action"), action: performImport).disabled(!canImport)
                }
            }
            .onAppear {
                if case .new = target, let first = groups.first { target = .existing(first) }
            }
            // Text nur bei echter Änderung parsen (auch beim Datei-Import, der `text` setzt).
            // Parse läuft im Hintergrund, damit große Einfügungen den Main Actor nicht
            // blockieren; ein veralteter Lauf wird abgebrochen (Issue #142).
            .onChange(of: text) { _, newValue in
                parseTask?.cancel()
                parseTask = Task {
                    // Entprellung: schnelle Tastenanschläge brechen den Task ab, BEVOR der
                    // teure Parse startet – so läuft nur der letzte Stand einmal durch,
                    // statt pro Anschlag eine volle Parse-Runde zu spawnen.
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    let rows = await Task.detached { VocabCSV.parse(newValue) }.value
                    guard !Task.isCancelled else { return }
                    parsedRows = rows
                }
            }
            // Verschwindet die Niveau-Auswahl (z.B. Datei entfernt), darf kein unsichtbarer Filter
            // aktiv bleiben – sonst stünde der Import ohne Ausweg auf 0 Vokabeln.
            .onChange(of: hasLevels) { _, hasLevels in
                if !hasLevels { levelFilter = nil }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.commaSeparatedText, .plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                loadFile(result)
            }
            .alert(fileErrorMessage ?? "", isPresented: fileErrorBinding) {
                Button(L("common.done"), role: .cancel) {}
            }
            .alert(L("store.error.writeBlocked"), isPresented: $writeBlocked) {
                Button(L("common.done"), role: .cancel) {}
            }
        }
    }

    private var fileErrorBinding: Binding<Bool> {
        Binding { fileErrorMessage != nil } set: { if !$0 { fileErrorMessage = nil } }
    }

    private func loadFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        // Security-Scope SYNCHRON im fileImporter-Callback beanspruchen: manche
        // (iCloud-/Drittanbieter-)Provider gewähren den Zugriff nur hier, nicht mehr in einem
        // später laufenden Task. Lesen und Parsen laufen im Hintergrund, damit eine große
        // Datei den Main Actor nicht blockiert (Issue #142); der Scope wird erst danach
        // freigegeben. Nur die geparsten Zeilen landen im State, nicht der Text (Issue #209).
        let needsStop = url.startAccessingSecurityScopedResource()
        let loadID = UUID()
        fileLoadID = loadID
        Task {
            let outcome = await Task.detached { () -> Result<[VocabCSV.Row], VocabImportFile.LoadError> in
                do {
                    return .success(try VocabImportFile.load(from: url))
                } catch let error as VocabImportFile.LoadError {
                    return .failure(error)
                } catch {
                    return .failure(.unreadable)
                }
            }.value
            if needsStop { url.stopAccessingSecurityScopedResource() }
            guard fileLoadID == loadID else { return }
            switch outcome {
            case .success(let rows):
                loadedFile = LoadedFile(name: url.lastPathComponent, rows: rows)
            case .failure(.tooLarge):
                fileErrorMessage = L("import.fileTooLarge")
            case .failure(.tooManyRows):
                fileErrorMessage = L("import.tooManyRows", VocabImportFile.maxRows)
            case .failure(.unreadable):
                fileErrorMessage = L("import.error")
            }
        }
    }

    private func performImport() {
        let rows = filteredRows
        // Defensiv: ohne Obergrenze würden alle Zeilen synchron eingefügt (Issue #209).
        guard !rows.isEmpty, !VocabImportFile.exceedsRowLimit(rows.count) else { return }
        // Nie in den flüchtigen Notfall-Store importieren (Issue #163) – wäre beim Neustart weg.
        guard !AppContentRefresh.isStoreVolatile() else {
            writeBlocked = true
            return
        }

        switch target {
        case .existing(let g) where groups.contains(g):
            // Direkt in die gewählte Gruppe – Namen sind nicht eindeutig (Issue #201).
            VocabImporter.importRows(rows, into: g, context: context)
        case .existing(let g):
            // Gruppe wurde gelöscht, während das Sheet offen war → wie früher per Name
            // auflösen bzw. neu anlegen, statt an ein gelöschtes Modell zu hängen.
            VocabImporter.importRows(rows, intoGroupNamed: g.name, context: context, existingGroups: groups)
        case .new:
            let groupName = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
            VocabImporter.importRows(rows, intoGroupNamed: groupName, context: context, existingGroups: groups)
        }
        context.saveOrLog()
        AppContentRefresh.afterVocabChange(context: context)
        dismiss()
    }
}
