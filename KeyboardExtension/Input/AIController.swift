import UIKit
import SharedKit

/// Actions IA dans le clavier (✨). Rien n'est envoyé sans un toucher explicite sur une action :
/// ouvrir le panneau ne fait que montrer quel texte serait concerné.
///
/// Le résultat s'affiche d'abord en aperçu ; il ne remplace le texte qu'avec « Remplacer »
/// (ou s'ajoute avec « Ajouter »), et « Annuler » (ou ⌫ juste après) remet le texte d'origine.
@MainActor
@Observable
final class AIController: KeyboardSearchField {
    enum Phase: Equatable {
        case menu
        case running(AIAction)
        case result(AIAction, String)
        case failed(AIAction, String)
    }

    private let state: KeyboardState
    @ObservationIgnored weak var controller: UIInputViewController?
    /// Texte modifié : majuscule et barre à rafraîchir.
    @ObservationIgnored var onTextChanged: (() -> Void)?

    private(set) var studio: PictureStudio?

    func openStudio(makeStudio: (ImageProvider) -> PictureStudio = { PictureStudio(provider: $0) }) {
        guard state.hasFullAccess, phase == .menu, showsTools else { return }
        studio = makeStudio(state.settings.imageProvider)
    }

    func closeStudio() {
        studio?.cancel()
        studio = nil
    }

    func describePicture() {
        guard let studio, !studio.running else { return }
        startPrompt()
        prompt = EditableLine(studio.prompt)
    }

    private(set) var showsTools = false
    private(set) var continuing = false

    func switchSection() {
        guard phase == .menu, !isSearching else { return }
        closeStudio()
        showsTools.toggle()
        showsSource = false
        // Un bloc collé pour le développement ne doit pas suivre une nouvelle demande de rédaction.
        if !showsTools { useDocument() }
    }

    var showsSource = false
    private(set) var usesPastedText = false

    func refreshSelection() {
        guard live == nil, studio == nil, phase == .menu, state.panel == .ai || isSearching, !usesPastedText else { return }
        captureScope()
    }

    func usePastedText(_ text: String) {
        guard state.hasFullAccess, state.panel == .ai, phase == .menu, !text.isEmpty else { return }
        usesPastedText = true
        showsSource = true
        scope = AITextScope(selected: text, before: nil, after: nil)
    }

    func useDocument() {
        usesPastedText = false
        captureScope()
    }

    var sourceLabel: String {
        if usesPastedText { return tr("Collé · \(scope.text.count) car.") }
        if scope.kind == .context { return tr("Curseur · \(scope.text.count) car.") }
        return scope.label
    }

    private var textSession = AISession()
    private var toolsSession = AISession()
    private(set) var session: AISession {
        get { showsTools ? toolsSession : textSession }
        set {
            if showsTools { toolsSession = newValue } else { textSession = newValue }
        }
    }

    private var sessionDefault: AIProvider?

    private func bindSessions() {
        if sessionDefault != state.settings.aiProvider || documentID == nil {
            textSession = AISession()
            toolsSession = AISession()
        }
        sessionDefault = state.settings.aiProvider
        textSession.bind(document: documentID, provider: textSession.provider ?? provider)
        toolsSession.bind(document: documentID, provider: toolsSession.provider ?? provider)
    }

    private(set) var promptTool: DevTool?
    @ObservationIgnored private var documentID: UUID?

    func clearSession() {
        session = AISession()
        streamedText = ""
    }

    func endSession() {
        close()
        textSession = AISession()
        toolsSession = AISession()
        forgetUndo()
        documentID = nil
        scope = AITextScope(selected: nil, before: nil, after: nil)
    }

    func documentChanged(_ id: UUID?) {
        if documentID != id && (documentID != nil || state.panel == .ai || isSearching) { endSession() }
    }

    private(set) var phase: Phase = .menu
    private(set) var streamedText = ""
    private(set) var scope = AITextScope(selected: nil, before: nil, after: nil)
    private(set) var activeProvider: AIProvider?
    /// Demande libre tapée sur les touches (texte, curseur, sélection).
    private(set) var prompt: EditableLine? {
        didSet {
            if let line = prompt, line.text != oldValue?.text { live?.update(line.text) }
        }
    }
    /// Modifications annulables (pile multi-niveaux façon PixelBoard, jusqu'à 10).
    private(set) var undoCount = 0
    var canUndo: Bool { undoCount > 0 }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var undoStack: [Undo] = []
    private static let maxUndoLevels = 10

    private struct Undo {
        /// Texte inséré, juste avant le curseur.
        let inserted: String
        /// Ce qu'il faut remettre à sa place.
        let original: String
        /// Après la remise, reculer le curseur de ce nombre de caractères (texte qui suivait le curseur).
        let cursorBack: Int
    }

    private func pushUndo(_ entry: Undo) {
        undoStack.append(entry)
        if undoStack.count > Self.maxUndoLevels {
            undoStack.removeFirst(undoStack.count - Self.maxUndoLevels)
        }
        undoCount = undoStack.count
    }

    typealias Stream = @MainActor (AIProvider, String, AIAction, String, String, String, @escaping @MainActor (String) -> Void) async throws -> String
    private let stream: Stream

    static let defaultStream: Stream = { provider, model, action, text, key, preferences, onText in
        try await AIClient.stream(provider: provider, model: model, action: action, text: text, apiKey: key, preferences: preferences, onText: onText)
    }

    init(state: KeyboardState, stream: @escaping Stream = AIController.defaultStream) {
        self.stream = stream
        self.state = state
    }

    private var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }
    var isAvailable: Bool { state.hasFullAccess && (!provider.requiresKey || APIKeyStore(provider: provider).hasKey) }
    var provider: AIProvider { activeProvider ?? state.settings.aiProvider }
    var threadProvider: AIProvider { session.provider ?? state.settings.aiProvider }

    private func destination(continuing: Bool) -> AIProvider {
        continuing && !session.isEmpty ? threadProvider : state.settings.aiProvider
    }

    private(set) var live: LiveTranslation?
    private var insertionAnchor: AITextScope?

    private func documentScope() -> AITextScope? {
        guard let proxy, proxy.swypDocumentID == documentID else { return nil }
        return AITextScope(selected: proxy.selectedText, before: proxy.documentContextBeforeInput,
                           after: proxy.documentContextAfterInput)
    }

    func startLive() {
        guard state.hasFullAccess, phase == .menu, !showsTools, let anchor = documentScope() else { return }
        insertionAnchor = anchor
        // Une seule langue active : on propose quand même l'anglais, ou le français depuis l'anglais.
        var languages = state.settings.languages
        if languages.count < 2 { languages.append(languages.first == .english ? .french : .english) }
        let start = languages.first { $0 != state.language } ?? .english
        live = LiveTranslation(target: start, languages: languages,
                               preferences: state.settings.aiInstructions[AIProvider.apple.rawValue] ?? "", stream: stream)
        startPrompt()
    }

    func editLive() {
        guard let live else { return }
        prompt = EditableLine(live.draft)
        state.panel = .keys
    }

    func stopLive() {
        activeProvider = nil
        live?.cancel()
        live = nil
        prompt = nil
        insertionAnchor = nil
        state.panel = .ai
    }

    var canInsertDraft: Bool { insertionAnchor?.kind != .selection && insertionAnchor != nil }

    func insertDraft() {
        guard state.hasFullAccess, let proxy, canInsertDraft, let insertionAnchor,
              documentScope() == insertionAnchor else {
            self.insertionAnchor = nil
            return
        }
        let draft: String
        if let live, live.ready { draft = live.output }
        else if case .result(.reply, let result) = phase, usesPastedText { draft = result }
        else { return }
        proxy.insertText(draft)
        pushUndo(Undo(inserted: draft, original: "", cursorBack: 0))
        close()
        finishApplying()
    }

    /// Ouvre la traduction rapide d'un texte venu du presse-papiers (style PixelBoard Clipboard Translate).
    func translateClipboard(_ text: String) {
        guard state.hasFullAccess else { return }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        documentID = proxy?.swypDocumentID
        insertionAnchor = documentScope()
        showsTools = false
        showsSource = false
        usesPastedText = true
        scope = AITextScope(selected: cleaned, before: nil, after: nil)
        let languages = state.settings.languages
        let target: Language = languages.contains(.english) && state.language == .french ? .english : (state.language == .french ? .english : .french)
        var targetLanguages = languages.count >= 2 ? languages : [.french, .english]
        if !targetLanguages.contains(target) { targetLanguages.append(target) }
        live = LiveTranslation(target: target, languages: targetLanguages,
                               preferences: state.settings.aiInstructions[AIProvider.apple.rawValue] ?? "", stream: stream)
        prompt = EditableLine(cleaned)
        live?.update(cleaned)
        state.panel = .ai
        live?.flush()
    }

    /// Correction typographique française 100 % locale et instantanée (sans IA ni clé API).
    func applyLocalFrenchTypoFix() {
        guard let proxy, proxy.swypDocumentID == documentID else { return }
        captureScope()
        let text = scope.text
        guard !text.isEmpty else { return }
        let fixed = FrenchTypoFixer.fix(text)
        guard fixed != text else {
            phase = .failed(.fix, tr("Aucune correction typographique nécessaire."))
            return
        }
        streamedText = fixed
        phase = .result(.fix, fixed)
    }

    /// Insère une dictée Rambler depuis l'app compagnon et l'ajoute à la pile d'annulation.
    /// Le raccordement (espace, majuscule, ponctuation française) est le même que
    /// pour la dictée progressive : voir `DictationInsertion`.
    func insertDictation(_ text: String) {
        guard let proxy else { return }
        // Une dictée qui est une commande d'édition (« efface ça »…) corrige
        // le brouillon au lieu d'être insérée telle quelle.
        if let command = VoiceEditCommand.parse(text) {
            applyVoiceEdit(command)
            return
        }
        let payload = DictationInsertion.payload(before: proxy.documentContextBeforeInput ?? "", dictated: text)
        guard !payload.isEmpty else { return }
        proxy.insertText(payload)
        pushUndo(Undo(inserted: payload, original: "", cursorBack: 0))
        canUndoChanged()
    }

    // MARK: Dictée progressive (le texte s'écrit dans le champ pendant qu'on parle)

    /// Contexte avant le curseur capturé au démarrage de la dictée, et segment
    /// déjà inséré dans le champ pour la phrase en cours.
    @ObservationIgnored private var dictationBefore: String?
    @ObservationIgnored private var dictationSegment = ""
    /// Le champ ne correspond plus au segment (frappe manuelle, curseur déplacé) :
    /// on cesse d'écrire en progressif et on ne réinsérera rien à la fin, pour ne
    /// jamais doubler un texte déjà présent.
    @ObservationIgnored private var dictationSegmentBroken = false

    /// Démarre un segment de dictée progressive : mémorise le texte avant le curseur
    /// pour calculer le raccordement une seule fois, sur le contexte d'origine.
    func beginDictationSegment() {
        dictationBefore = proxy?.documentContextBeforeInput ?? ""
        dictationSegment = ""
        dictationSegmentBroken = proxy == nil
    }

    /// Écrit le texte dicté jusqu'ici dans le champ, en ne remplaçant que la partie
    /// du segment qui a changé depuis la transcription partielle précédente.
    func updateDictationSegment(_ dictated: String) {
        guard let dictationBefore, !dictationSegmentBroken else { return }
        let payload = DictationInsertion.payload(before: dictationBefore, dictated: dictated)
        applyDictationSegment(payload)
    }

    /// Valide le segment avec le texte final et l'ajoute à la pile d'annulation.
    /// Si le segment progressif est cassé mais déjà présent dans le champ, on ne
    /// réinsère rien (anti-doublon) ; s'il est vide, repli sur l'insertion finale.
    func endDictationSegment(finalText: String) {
        let before = dictationBefore
        let segment = dictationSegment
        let broken = dictationSegmentBroken
        dictationBefore = nil
        dictationSegment = ""
        dictationSegmentBroken = false
        guard let before else {
            insertDictation(finalText)
            return
        }
        if broken {
            if segment.isEmpty { insertDictation(finalText) }
            return
        }
        let payload = DictationInsertion.payload(before: before, dictated: finalText)
        // Remet le segment en place le temps d'appliquer le texte final.
        dictationBefore = before
        dictationSegment = segment
        applyDictationSegment(payload)
        dictationBefore = nil
        let inserted = dictationSegment
        dictationSegment = ""
        if !inserted.isEmpty, !dictationSegmentBroken {
            pushUndo(Undo(inserted: inserted, original: "", cursorBack: 0))
            canUndoChanged()
        }
        dictationSegmentBroken = false
    }

    /// Annule la dictée en cours : retire du champ le segment déjà inséré.
    func cancelDictationSegment() {
        let segment = dictationSegment
        let broken = dictationSegmentBroken
        dictationBefore = nil
        dictationSegment = ""
        dictationSegmentBroken = false
        guard !broken, !segment.isEmpty, let proxy,
              (proxy.documentContextBeforeInput ?? "").hasSuffix(segment) else { return }
        for _ in 0..<segment.count { proxy.deleteBackward() }
    }

    /// Applique une commande d'édition vocale au texte avant le curseur
    /// (« efface la dernière phrase », « remplace X par Y », « à la ligne »…)
    /// et l'ajoute à la pile d'annulation. Sans effet si la commande ne peut
    /// rien faire dans le champ actuel.
    func applyVoiceEdit(_ command: VoiceEditCommand) {
        if command == .undo {
            _ = undoIfPossible()
            return
        }
        guard let proxy,
              let edit = command.edit(before: proxy.documentContextBeforeInput ?? "") else { return }
        for _ in 0..<edit.deleteCount { proxy.deleteBackward() }
        if !edit.insert.isEmpty { proxy.insertText(edit.insert) }
        pushUndo(Undo(inserted: edit.insert, original: edit.removed, cursorBack: 0))
        canUndoChanged()
    }

    /// Applique `payload` à la place du segment actuel, après avoir vérifié que le
    /// champ se termine bien par ce segment (sinon, segment cassé : on n'y touche plus).
    private func applyDictationSegment(_ payload: String) {
        guard let proxy, payload != dictationSegment else { return }
        let context = proxy.documentContextBeforeInput ?? ""
        guard dictationSegment.isEmpty || context.hasSuffix(dictationSegment) else {
            dictationSegmentBroken = true
            return
        }
        let diff = DictationInsertion.replacement(current: dictationSegment, next: payload)
        for _ in 0..<diff.deleteCount { proxy.deleteBackward() }
        if !diff.insert.isEmpty { proxy.insertText(diff.insert) }
        dictationSegment = payload
    }

    private func canUndoChanged() {
        undoCount = undoStack.count
        onTextChanged?()
    }

    // MARK: Panneau

    /// ✨ : capture le texte concerné et ouvre le menu (aucun envoi).
    func open() {
        close()
        showsTools = false
        showsSource = false
        usesPastedText = false
        documentID = proxy?.swypDocumentID
        bindSessions()
        activeProvider = nil
        captureScope()
        phase = .menu
        streamedText = ""
        state.panel = .ai
    }

    func close() {
        live?.cancel()
        live = nil
        insertionAnchor = nil
        activeProvider = nil
        closeStudio()
        cancelRunning()
        prompt = nil
        promptTool = nil
        continuing = false
        showsSource = false
        usesPastedText = false
        scope = AITextScope(selected: nil, before: nil, after: nil)
        streamedText = ""
        phase = .menu
        if state.panel == .ai { state.panel = .keys }
    }

    private func captureScope() {
        guard let proxy else { return }
        let current = AITextScope(selected: proxy.selectedText,
                                  before: proxy.documentContextBeforeInput,
                                  after: proxy.documentContextAfterInput)
        if current != scope { scope = current }
    }

    // MARK: Envoi (toucher explicite uniquement)

    func run(_ action: AIAction, continuing: Bool = false) {
        self.continuing = continuing
        guard state.hasFullAccess, let proxy, proxy.swypDocumentID == documentID else { return }
        // Les poignées de sélection peuvent bouger après l’ouverture du panneau, sans frappe.
        if !usesPastedText {
            let expectedSelection = scope.kind == .selection
            captureScope()
            if expectedSelection && scope.kind != .selection {
                phase = .failed(action, tr("La sélection a disparu. Sélectionne à nouveau le passage."))
                return
            }
        }
        if scope.isEmptyCodeBlock {
            showsSource = true
            return
        }
        bindSessions()
        let provider = destination(continuing: continuing)
        activeProvider = provider
        let model = state.settings.aiModel(for: provider)
        let preferences = state.settings.aiInstructions[provider.rawValue] ?? ""
        insertionAnchor = action == .reply && usesPastedText ? documentScope() : nil
        let key = provider.requiresKey ? APIKeyStore(provider: provider).read() ?? "" : ""
        guard !provider.requiresKey || !key.isEmpty else {
            phase = .failed(action, AIError.missingKey(provider).localizedDescription)
            return
        }
        // Demande libre sans sélection : écrire au curseur, sans envoyer le texte autour
        // (le modèle le recopiait au lieu de répondre, et « Remplacer » l'aurait effacé).
        if case .custom = action, scope.kind == .context {
            scope = AITextScope(selected: nil, before: nil, after: nil)
        }
        switch action {
        case .custom, .saved: break
        default:
            guard !scope.text.isEmpty else {
                phase = .failed(action, tr("Sélectionne ou saisis un texte à transformer."))
                return
            }
        }
        if scope.isTooLong {
            phase = .failed(action, tr("Texte trop long (plus de \(AIConfiguration.maxInputCharacters) caractères). Sélectionnez une partie."))
            return
        }
        cancelRunning()
        streamedText = ""
        phase = .running(action)
        let contextualAction = continuing && documentID != nil ? session.contextualize(action) : action
        let text = scope.text
        let stream = stream
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let result = try await stream(provider, model, contextualAction, text, key, preferences) { partial in
                    guard !Task.isCancelled else { return }
                    self?.streamedText = partial
                }
                guard let self, !Task.isCancelled else { return }
                if result.isEmpty {
                    self.phase = .failed(action, tr("Réponse vide."))
                } else {
                    if self.documentID != nil, action.keepsThread {
                        self.session.bind(document: self.documentID, provider: provider)
                        self.session.remember(action, answer: result, startingNewThread: !continuing)
                    }
                    self.streamedText = result
                    self.phase = .result(action, result)
                }
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = .failed(action, Self.message(for: error))
            }
        }
    }

    func retry() {
        switch phase {
        case .failed(let action, _), .result(let action, _): run(action, continuing: continuing)
        default: break
        }
    }

    /// Arrête la réponse en cours et revient au menu.
    func stop() {
        activeProvider = nil
        insertionAnchor = nil
        cancelRunning()
        if !usesPastedText { captureScope() }
        streamedText = ""
        phase = .menu
    }

    private func cancelRunning() {
        task?.cancel()
        task = nil
    }

    private static func message(for error: Error) -> String {
        if let error = error as? AIError { return error.localizedDescription }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost: return tr("Pas de connexion Internet.")
            case .timedOut: return tr("Délai dépassé. Réessayez.")
            default: return tr("Erreur réseau : \(error.localizedDescription)")
            }
        }
        return error.localizedDescription
    }

    // MARK: Application

    /// Remplace le texte concerné par le résultat.
    func replace() {
        guard case .result(let action, let result) = phase, let proxy else { return }
        guard stillMatches(proxy) else {
            phase = .failed(action, tr("Le texte a changé depuis la demande. Rouvrez ✨ pour recommencer."))
            return
        }
        switch scope.kind {
        case .selection:
            proxy.insertText(result)   // remplace la sélection
            pushUndo(Undo(inserted: result, original: scope.selected, cursorBack: 0))
        case .context:
            if scope.forwardOffset > 0 { proxy.adjustTextPosition(byCharacterOffset: scope.forwardOffset) }
            for _ in 0..<scope.deleteCount { proxy.deleteBackward() }
            proxy.insertText(result)
            pushUndo(Undo(inserted: result, original: scope.text, cursorBack: scope.after.count))
        case .empty:
            proxy.insertText(result)
            pushUndo(Undo(inserted: result, original: "", cursorBack: 0))
        }
        finishApplying()
    }

    /// Ajoute le résultat à la suite du texte concerné, sans rien effacer.
    func append() {
        guard case .result(let action, let result) = phase, let proxy else { return }
        guard stillMatches(proxy) else {
            phase = .failed(action, tr("Le texte ou la sélection a changé. Rouvre le panneau pour recommencer."))
            return
        }
        if scope.kind == .selection {
            appendAfterSelection(result, action: action)
            return
        }
        if scope.kind == .context, scope.forwardOffset > 0 {
            proxy.adjustTextPosition(byCharacterOffset: scope.forwardOffset)
        }
        let before = proxy.documentContextBeforeInput ?? ""
        let separator = before.isEmpty || before.hasSuffix("\n") ? "" : "\n"
        proxy.insertText(separator + result)
        pushUndo(Undo(inserted: separator + result, original: "", cursorBack: 0))
        finishApplying()
    }

    /// Avec une sélection active, insertText la remplacerait : on annule d'abord la sélection
    /// (+1 puis −1), on retrouve où est le curseur, on l'amène après la sélection, puis on insère.
    /// Le document se met à jour de façon asynchrone : courtes attentes entre les étapes.
    private func appendAfterSelection(_ result: String, action: AIAction) {
        let selected = scope.selected
        let separator = selected.hasSuffix("\n") ? "" : "\n"
        task = Task { [weak self] in
            guard !Task.isCancelled, let proxy = self?.proxy, self?.stillMatches(proxy) == true else { return }
            proxy.adjustTextPosition(byCharacterOffset: 1)
            proxy.adjustTextPosition(byCharacterOffset: -1)
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self, let proxy = self.proxy, proxy.swypDocumentID == self.documentID else { return }
            // Sélection restée active : insérer l'effacerait, alors qu'« Ajouter » ne doit rien effacer.
            guard proxy.selectedText?.isEmpty != false else {
                self.phase = .failed(action, tr("Impossible d'ajouter après la sélection. Place le curseur à la fin du texte, puis recommence."))
                return
            }
            // Beaucoup d'apps ne montrent qu'un paragraphe autour du curseur : fin introuvable,
            // on insère là où le curseur est arrivé.
            let offset = AITextScope.offsetToSelectionEnd(selected: selected,
                                                          before: proxy.documentContextBeforeInput ?? "",
                                                          after: proxy.documentContextAfterInput ?? "")
            if offset != 0 {
                proxy.adjustTextPosition(byCharacterOffset: offset)
                try? await Task.sleep(for: .milliseconds(80))
            }
            guard !Task.isCancelled, proxy.swypDocumentID == self.documentID,
                  proxy.selectedText?.isEmpty != false else { return }
            proxy.insertText(separator + result)
            self.pushUndo(Undo(inserted: separator + result, original: "", cursorBack: 0))
            self.finishApplying()
        }
    }

    private func finishApplying() {
        undoCount = undoStack.count
        phase = .menu
        streamedText = ""
        state.panel = .keys
        onTextChanged?()
    }

    /// Le texte autour du curseur est-il toujours celui envoyé ?
    private func stillMatches(_ proxy: UITextDocumentProxy) -> Bool {
        guard !usesPastedText, proxy.swypDocumentID == documentID else { return false }
        if scope.kind != .selection, proxy.selectedText?.isEmpty == false { return false }
        switch scope.kind {
        case .selection:
            return proxy.selectedText == scope.selected
                && (proxy.documentContextBeforeInput ?? "") == scope.before
                && (proxy.documentContextAfterInput ?? "") == scope.after
        case .context:
            return (proxy.documentContextBeforeInput ?? "") == scope.before
                && (proxy.documentContextAfterInput ?? "") == scope.after
        case .empty:
            return true
        }
    }

    // MARK: Annulation

    /// Remet le texte d'origine (chip « Annuler » ou ⌫ juste après).
    func undoIfPossible() -> Bool {
        guard let undo = undoStack.popLast(), let proxy else { return false }
        undoCount = undoStack.count
        guard Self.endsWithInsertion(before: proxy.documentContextBeforeInput ?? "", inserted: undo.inserted) else {
            undoStack.removeAll()
            undoCount = 0
            return false
        }
        for _ in 0..<undo.inserted.count { proxy.deleteBackward() }
        if !undo.original.isEmpty { proxy.insertText(undo.original) }
        if undo.cursorBack > 0 { proxy.adjustTextPosition(byCharacterOffset: -undo.cursorBack) }
        onTextChanged?()
        return true
    }

    /// Le texte inséré est-il juste avant le curseur ? L'app ne montre qu'une partie du texte
    /// qui précède (souvent le paragraphe en cours) : pour un long résultat, on vérifie ce qui est visible.
    static func endsWithInsertion(before: String, inserted: String) -> Bool {
        if before.hasSuffix(inserted) { return true }
        return !before.isEmpty && before.count < inserted.count && inserted.hasSuffix(before)
    }

    func forgetUndo() {
        guard !undoStack.isEmpty || undoCount > 0 else { return }
        undoStack.removeAll()
        undoCount = 0
    }

    // MARK: Demande libre (tapée sur les touches, curseur et sélection gérés ici)

    var isSearching: Bool { prompt != nil }

    func startPrompt(tool: DevTool? = nil, continuing: Bool = false) {
        self.continuing = continuing
        promptTool = tool
        activeProvider = live == nil ? destination(continuing: continuing) : .apple
        prompt = EditableLine()
        state.panel = .keys
        state.assign(\.mode, .letters)
        state.assign(\.shift, .on)
    }

    func appendToSearch(_ text: String) {
        prompt?.insert(text)
        if state.shift == .on { state.assign(\.shift, .off) }
    }

    func deleteInSearch() {
        guard let line = prompt else { return }
        if line.isEmpty {
            endSearch(returnToPanel: true)
        } else {
            prompt?.deleteBackward()
        }
    }

    /// Trackpad (appui long sur espace) : déplace le curseur dans la demande.
    func moveInSearch(characters: Int, words: Int) {
        if words != 0 {
            prompt?.moveCaret(words: words)
        } else {
            prompt?.moveCaret(by: characters)
        }
    }

    /// Gestes sur la barre (toucher, double toucher, glisser, menu Copier / Coller).
    func editPrompt(_ change: (inout EditableLine) -> Void) {
        guard var line = prompt else { return }
        change(&line)
        prompt = line
    }

    /// Retour : envoie la demande (si elle n'est pas vide) ; `returnToPanel` faux = abandon.
    func endSearch(returnToPanel: Bool) {
        guard let line = prompt else { return }
        prompt = nil
        if let live {
            if returnToPanel && line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                stopLive()
            } else if returnToPanel {
                state.panel = .ai
                live.flush()
            } else { live.cancel(); self.live = nil }
            return
        }
        if let studio {
            activeProvider = nil
            if returnToPanel {
                studio.prompt = line.text
                state.panel = .ai
            } else { closeStudio() }
            return
        }
        guard returnToPanel else { return }
        state.panel = .ai
        let request = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { activeProvider = nil; return }
        if let tool = promptTool {
            run(.custom(tool.instruction + "\n" + request))
        } else {
            run(.custom(request), continuing: continuing)
        }
    }

    func cancelPrompt() {
        if live != nil { stopLive() }
        activeProvider = nil
        prompt = nil
        state.panel = .ai
    }
}

private extension AIAction {
    var keepsThread: Bool {
        switch self {
        case .custom, .development: true
        default: false
        }
    }
}

/// Brouillon isolé du document et des fils de discussion. Aucun repli réseau.
@MainActor @Observable
final class LiveTranslation {
    private(set) var target: Language
    private(set) var draft = ""
    private(set) var output = ""
    private(set) var error: String?
    private(set) var busy = false
    var ready: Bool { !busy && error == nil && !output.isEmpty }
    var targetLabel: String { target.rawValue.uppercased() }
    private let languages: [Language]
    private let stream: AIController.Stream
    private let preferences: String
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(target: Language, languages: [Language], preferences: String, stream: @escaping AIController.Stream) {
        self.preferences = preferences
        self.target = target
        self.languages = languages
        self.stream = stream
    }

    func toggle() {
        let index = languages.firstIndex(of: target) ?? -1
        target = languages[(index + 1) % languages.count]
        translate(delay: .zero)
    }

    func update(_ text: String) {
        guard draft != text else { return }
        draft = text
        translate(delay: .milliseconds(450))
    }

    func flush() {
        if waiting || error != nil { translate(delay: .zero) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        waiting = false
        busy = false
    }

    private func translate(delay: Duration) {
        cancel()
        error = nil
        output = ""
        let source = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        guard source.count <= AIConfiguration.maxInputCharacters else {
            error = tr("Brouillon trop long. Raccourcis le texte.")
            return
        }
        busy = true
        let action = AIAction.translate(to: target)
        waiting = true
        task = Task { [weak self, stream, preferences] in
            do {
                try await Task.sleep(for: delay)
                try Task.checkCancellation()
                self?.waiting = false
                let result = try await stream(.apple, AppleModel.onDevice.rawValue, action, source, "", preferences) { partial in
                    guard !Task.isCancelled else { return }
                    self?.output = partial
                }
                guard !Task.isCancelled else { return }
                self?.output = result.trimmingCharacters(in: .whitespacesAndNewlines)
                if self?.output.isEmpty == true { self?.error = tr("Traduction vide. Réessaie.") }
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = error.localizedDescription
            }
            self?.busy = false
        }
    }
}
