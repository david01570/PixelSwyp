import SwiftUI
import UniformTypeIdentifiers
import SharedKit

/// Gestion des données : espace occupé, mots appris, presse-papiers, emojis,
/// sauvegarde / restauration, remise à zéro.
@MainActor
@Observable
final class DataViewModel {
    struct StoreInfo {
        var count = 0
        var bytes: Int64 = 0
    }

    private(set) var words = StoreInfo()
    private(set) var clipboard = StoreInfo()
    private(set) var snippets = StoreInfo()
    private(set) var emojiRecents = 0
    var message: String?

    private let defaults = AppGroup.userDefaults

    func refresh() {
        words = StoreInfo(count: openLexicon()?.wordCount() ?? 0, bytes: Self.size(of: PersonalLexicon.sharedURL))
        clipboard = StoreInfo(count: openClipboard()?.count() ?? 0, bytes: Self.size(of: ClipboardStore.sharedURL))
        snippets = StoreInfo(count: openSnippets()?.count() ?? 0, bytes: Self.size(of: SnippetStore.sharedURL))
        emojiRecents = defaults.stringArray(forKey: EmojiPreferences.Key.recents)?.count ?? 0
    }

    var totalBytes: Int64 { words.bytes + clipboard.bytes + snippets.bytes }

    // MARK: Sauvegarde

    func exportBackup() -> BackupDocument? {
        do {
            let data = try SwypBackup.export(defaults: defaults, lexicon: openLexicon(), snippets: openSnippets())
            return BackupDocument(data: data)
        } catch {
            message = tr("Export impossible : \(error.localizedDescription)")
            return nil
        }
    }

    /// Restaure depuis un fichier choisi dans Fichiers. Renvoie vrai si les réglages ont pu changer.
    func importBackup(from url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let report = try SwypBackup.restore(data, defaults: defaults, lexicon: openLexicon(), snippets: openSnippets())
            var lines = [tr("\(report.preferences) réglages"), tr("\(report.snippets) snippets"), tr("\(report.words) mots")]
            if report.skippedSnippets > 0 { lines.append(tr("\(report.skippedSnippets) snippets ignorés (raccourci déjà pris)")) }
            message = tr("Restauré : ") + lines.joined(separator: ", ") + "."
            refresh()
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? tr("Fichier illisible.")
            return false
        }
    }

    // MARK: Effacements

    func resetEmojis() {
        EmojiPreferences.reset(in: defaults)
        refresh()
    }

    func resetSettings() {
        SettingsStore().save(KeyboardSettings())
    }

    /// Tout effacer, sauf les clés API (Keychain).
    func eraseEverything() {
        openLexicon()?.eraseAll()
        openClipboard()?.clearAll()
        if let store = openSnippets() { store.all().forEach { store.delete(id: $0.id) } }
        EmojiPreferences.reset(in: defaults)
        resetSettings()
        refresh()
    }

    // MARK: Fichiers

    func openLexicon() -> PersonalLexicon? {
        guard let url = PersonalLexicon.sharedURL else { return nil }
        return try? PersonalLexicon(url: url)
    }

    func openClipboard() -> ClipboardStore? {
        guard let url = ClipboardStore.sharedURL else { return nil }
        return try? ClipboardStore(url: url)
    }

    private func openSnippets() -> SnippetStore? {
        guard let url = SnippetStore.sharedURL else { return nil }
        return try? SnippetStore(url: url)
    }

    /// Base SQLite + journaux (-wal, -shm).
    private static func size(of url: URL?) -> Int64 {
        guard let url else { return 0 }
        return ["", "-wal", "-shm"].reduce(0) { total, suffix in
            let path = url.path + suffix
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            return total + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct DataView: View {
    /// Appelé quand les réglages ont changé (restauration, remise à zéro) : l'écran principal les relit.
    let onSettingsChanged: () -> Void

    init(onSettingsChanged: @escaping () -> Void) {
        self.onSettingsChanged = onSettingsChanged
    }

    @State private var model = DataViewModel()
    @State private var exportDocument: BackupDocument?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var confirmation: Confirmation?
    private var cloud = CloudSyncCenter.shared

    private enum Confirmation: Identifiable {
        case resetSettings, eraseEverything
        var id: Self { self }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Mots appris", value: summary(model.words, unit: tr("mots")))
                LabeledContent("Presse-papiers", value: summary(model.clipboard, unit: tr("éléments")))
                LabeledContent("Snippets", value: summary(model.snippets, unit: tr("snippets")))
                LabeledContent("Total", value: Self.bytes(model.totalBytes))
            } header: {
                Text("Stockage")
            }

            Section("Contenu") {
                NavigationLink {
                    LearnedWordsView(model: model)
                } label: {
                    LabeledContent("Mots appris", value: "\(model.words.count)")
                }
                NavigationLink {
                    ClipboardHistoryView(model: model)
                } label: {
                    LabeledContent("Historique du presse-papiers", value: "\(model.clipboard.count)")
                }
                Button("Réinitialiser les emojis récents et les teints") { model.resetEmojis() }
                    .disabled(model.emojiRecents == 0)
            }

            if CloudSyncCenter.isAvailable {
                Section {
                    Toggle(isOn: Binding(get: { cloud.isEnabled }, set: { cloud.setEnabled($0) })) {
                        Label("Synchroniser avec iCloud", systemImage: "icloud")
                    }
                    if cloud.isEnabled {
                        Button {
                            cloud.sync()
                        } label: {
                            LabeledContent("Synchroniser maintenant", value: lastSyncText)
                        }
                        if let error = cloud.lastError {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Réglages, actions IA, snippets, mots appris et emojis récents, entre vos appareils connectés au même compte iCloud, à chaque ouverture de l'app. Les données sont fusionnées sans rien effacer. Les clés API, le fournisseur IA choisi et le presse-papiers restent sur cet appareil.")
                }
            }

            Section {
                Button {
                    exportDocument = model.exportBackup()
                    isExporting = exportDocument != nil
                } label: {
                    Label("Exporter une sauvegarde", systemImage: "square.and.arrow.up")
                }
                Button {
                    isImporting = true
                } label: {
                    Label("Restaurer une sauvegarde", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Sauvegarde")
            } footer: {
                Text("Fichier JSON avec les réglages, les snippets, les mots appris et les emojis récents. La restauration ajoute sans rien effacer. Les clés API et le presse-papiers ne sont pas inclus.")
            }

            Section {
                Button("Réinitialiser les réglages", role: .destructive) { confirmation = .resetSettings }
                Button("Tout effacer", role: .destructive) { confirmation = .eraseEverything }
            } footer: {
                Text("« Tout effacer » supprime les mots appris, le presse-papiers, les snippets, les emojis récents et remet les réglages par défaut. Les clés API restent (Actions IA › Supprimer la clé).")
            }
        }
        .navigationTitle("Données")
        .onAppear { model.refresh() }
        .onChange(of: cloud.revision) { model.refresh() }
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .json,
                      defaultFilename: SwypBackup.fileName()) { result in
            if case .failure(let error) = result { model.message = tr("Export impossible : \(error.localizedDescription)") }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                if model.importBackup(from: url) { onSettingsChanged() }
            case .failure(let error):
                model.message = error.localizedDescription
            }
        }
        .alert("Données", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
        .confirmationDialog(confirmationTitle, isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
            switch confirmation {
            case .resetSettings:
                Button("Réinitialiser", role: .destructive) {
                    model.resetSettings()
                    onSettingsChanged()
                }
            case .eraseEverything:
                Button("Tout effacer", role: .destructive) {
                    model.eraseEverything()
                    onSettingsChanged()
                }
            case nil:
                EmptyView()
            }
        }
    }

    private var confirmationTitle: String {
        switch confirmation {
        case .resetSettings: tr("Remettre tous les réglages par défaut ?")
        case .eraseEverything: tr("Tout effacer ? Exportez une sauvegarde avant si besoin.")
        case nil: ""
        }
    }

    private var lastSyncText: String {
        guard let date = cloud.lastSync else { return tr("Jamais") }
        return date.formatted(.relative(presentation: .named))
    }

    private func summary(_ info: DataViewModel.StoreInfo, unit: String) -> String {
        "\(info.count) \(unit) · \(Self.bytes(info.bytes))"
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

/// Mots appris : recherche, ajout à la main, suppression par balayage, effacement total.
struct LearnedWordsView: View {
    let model: DataViewModel
    @State private var query = ""
    @State private var entries: [PersonalEntry] = []
    @State private var newWord = ""
    @State private var isAdding = false
    @State private var confirmsErase = false

    var body: some View {
        List {
            if entries.isEmpty {
                Text(query.isEmpty ? tr("Aucun mot appris pour l'instant.") : tr("Aucun résultat."))
                    .foregroundStyle(.secondary)
            }
            ForEach(entries, id: \.lower) { entry in
                HStack {
                    Text(entry.word)
                    if entry.accepted {
                        Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(.tint)
                    }
                    Spacer()
                    Text("\(entry.count)×").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .onDelete { offsets in
                let lexicon = model.openLexicon()
                offsets.map { entries[$0].lower }.forEach { lexicon?.delete(lower: $0) }
                reload()
            }
        }
        .navigationTitle("Mots appris")
        .searchable(text: $query, prompt: "Rechercher")
        .onChange(of: query) { reload() }
        .onAppear { reload() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isAdding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Ajouter un mot")
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Tout effacer", role: .destructive) { confirmsErase = true }
                    .disabled(entries.isEmpty && query.isEmpty)
            }
        }
        .alert("Ajouter un mot", isPresented: $isAdding) {
            TextField("Mot", text: $newWord)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Ajouter") {
                if model.openLexicon()?.addWord(newWord) != true {
                    model.message = tr("« \(newWord) » n'est pas un mot valide.")
                }
                newWord = ""
                reload()
            }
            Button("Annuler", role: .cancel) { newWord = "" }
        } message: {
            Text("Il sera proposé tout de suite dans les suggestions (un seul mot, lettres, ' ou -).")
        }
        .confirmationDialog("Effacer tous les mots appris ?", isPresented: $confirmsErase, titleVisibility: .visible) {
            Button("Effacer", role: .destructive) {
                model.openLexicon()?.eraseAll()
                reload()
            }
        }
    }

    private func reload() {
        entries = model.openLexicon()?.entries(matching: query) ?? []
        model.refresh()
    }
}

/// Historique du presse-papiers : épingler, supprimer, vider.
struct ClipboardHistoryView: View {
    let model: DataViewModel
    @State private var items: [ClipboardItem] = []
    @State private var confirmsClear = false

    var body: some View {
        List {
            if items.isEmpty {
                Text("Historique vide.").foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.text).lineLimit(3)
                    HStack {
                        if item.pinned { Label("Épinglé", systemImage: "pin.fill") }
                        Text(item.created.formatted(.relative(presentation: .named)))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .swipeActions(edge: .leading) {
                    Button(item.pinned ? tr("Désépingler") : tr("Épingler")) {
                        model.openClipboard()?.setPinned(!item.pinned, id: item.id)
                        reload()
                    }
                    .tint(.orange)
                }
                .contextMenu {
                    Button("Copier", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.text }
                }
            }
            .onDelete { offsets in
                let store = model.openClipboard()
                offsets.map { items[$0].id }.forEach { store?.delete(id: $0) }
                reload()
            }
        }
        .navigationTitle("Presse-papiers")
        .onAppear { reload() }
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button("Vider…", role: .destructive) { confirmsClear = true }
                    .disabled(items.isEmpty)
            }
        }
        .confirmationDialog("Vider l'historique ?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Vider (garder les épinglés)") {
                model.openClipboard()?.clearUnpinned()
                reload()
            }
            Button("Tout vider", role: .destructive) {
                model.openClipboard()?.clearAll()
                reload()
            }
        }
    }

    private func reload() {
        items = model.openClipboard()?.items() ?? []
        model.refresh()
    }
}
