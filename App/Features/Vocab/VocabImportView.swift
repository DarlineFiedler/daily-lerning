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
    @State private var importError = false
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

    /// Enthält der eingefügte Text mindestens eine eingestufte Zeile? Nur dann blenden
    /// wir den Niveau-Filter ein (alte Pakete ohne Spalte bleiben unverändert).
    private var hasLevels: Bool { parsedRows.contains { $0.topik != nil } }

    /// Die tatsächlich zu importierenden Zeilen nach Anwenden des Niveau-Filters.
    private var filteredRows: [VocabCSV.Row] {
        guard let levelFilter else { return parsedRows }
        return parsedRows.filter { $0.topik == levelFilter }
    }

    private var canImport: Bool {
        guard !filteredRows.isEmpty else { return false }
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
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .font(.appBody)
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

                if !text.isEmpty {
                    Section {
                        Text(L("import.preview", filteredRows.count))
                            .foregroundStyle(filteredRows.isEmpty ? .secondary : .primary)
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
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.commaSeparatedText, .plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                loadFile(result)
            }
            .alert(L("import.error"), isPresented: $importError) {
                Button(L("common.done"), role: .cancel) {}
            }
            .alert(L("store.error.writeBlocked"), isPresented: $writeBlocked) {
                Button(L("common.done"), role: .cancel) {}
            }
        }
    }

    /// Obergrenze für importierte CSV/TXT-Dateien. Deutlich kleiner als das Backup-Limit
    /// (eine Wortliste ist nie hunderte MB groß) – verhindert, dass eine versehentlich/absichtlich
    /// riesige fremde Datei komplett in den Speicher gelesen und geparst wird (OOM-Schutz).
    nonisolated static let maxImportFileBytes = 16 * 1024 * 1024

    private func loadFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        // Security-Scope SYNCHRON im fileImporter-Callback beanspruchen: manche
        // (iCloud-/Drittanbieter-)Provider gewähren den Zugriff nur hier, nicht mehr in einem
        // später laufenden Task. Das eigentliche IO läuft trotzdem im Hintergrund, damit eine
        // große Datei den Main Actor nicht blockiert (Issue #142); der Scope wird erst nach dem
        // Lesen freigegeben. Rückgabe `nil` = Fehler (zu groß ODER Lesefehler).
        let needsStop = url.startAccessingSecurityScopedResource()
        Task {
            let content = await Task.detached { () -> String? in
                // Dateigröße VOR dem Einlesen prüfen – eine zu große Datei gar nicht erst laden.
                // Zwei Quellen, da manche Provider `.fileSizeKey` nicht liefern; greift eine, wird
                // gekappt. Liefert keine eine Größe, bleibt nur das Einlesen (selten).
                let sizeViaURL = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                let sizeViaFM = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
                if let size = sizeViaURL ?? sizeViaFM, size > Self.maxImportFileBytes { return nil }
                return try? String(contentsOf: url, encoding: .utf8)
            }.value
            if needsStop { url.stopAccessingSecurityScopedResource() }
            if let content { text = content } else { importError = true }
        }
    }

    private func performImport() {
        let rows = filteredRows
        guard !rows.isEmpty else { return }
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
