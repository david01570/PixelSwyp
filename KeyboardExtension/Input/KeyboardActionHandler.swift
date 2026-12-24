import UIKit
import SharedKit

/// Applique les actions du clavier au champ de texte (`textDocumentProxy`).
/// Toute la logique de frappe passe ici ; les règles pures sont dans SharedKit.
@MainActor
final class KeyboardActionHandler {
    private let state: KeyboardState
    private let suggestions: SuggestionController
    private let clipboard: ClipboardController
    private let emoji: EmojiController
    private let snippets: SnippetController
    private let ai: AIController
    private let gif: GIFController
    private let code: CodeController?
    weak var controller: UIInputViewController?

    private var lastActionWasSpace = false
    private var lastShiftTap: Date?

    /// Signes qui terminent un mot (déclenchent l'autocorrection).
    private static let wordEndingPunctuation: Set<String> = [".", ",", ";", ":", "!", "?", ")", "…", "\""]

    init(state: KeyboardState, suggestions: SuggestionController, emoji: EmojiController,
         snippets: SnippetController, ai: AIController, gif: GIFController, clipboard: ClipboardController, code: CodeController? = nil) {
        self.clipboard = clipboard
        self.code = code
        self.state = state
        self.suggestions = suggestions
        self.emoji = emoji
        self.snippets = snippets
        self.ai = ai
        self.gif = gif
    }

    private var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }

    /// Recherche en cours (emojis ou snippets) : les touches tapées vont dans sa requête.
    private var activeSearch: KeyboardSearchField? {
        // Mode développeur : toutes les touches vont dans l'éditeur.
        if let code, code.isSearching { return code }
        if clipboard.isSearching { return clipboard }
        if emoji.isSearching { return emoji }
        if snippets.isSearching { return snippets }
        if ai.isSearching { return ai }
        if gif.isSearching { return gif }
        return nil
    }

    // MARK: Insertion

    func insertCharacter(_ base: String) {
        guard let proxy else { return }
        let text = state.text(for: base)
        // Recherche (emojis, snippets) : les lettres vont dans la requête, pas dans le champ.
        if let search = activeSearch { search.appendToSearch(text); return }
        if Self.wordEndingPunctuation.contains(text) {
            // « ;adr » puis « , » : le snippet remplace le raccourci, la virgule suit.
            if snippets.expandBeforeSeparator(text) {
                resetTransientState(keepSnippetUndo: true)
                afterTextChange()
                return
            }
            let record = suggestions.finishWord(separator: text)
            if record == nil { applyAutoFrenchAccent(in: proxy) }
            // « mot␣» venu de la barre puis « , » → « mot, »
            if suggestions.removesSpace(before: text), proxy.documentContextBeforeInput?.hasSuffix(" ") == true {
                proxy.deleteBackward()
            }
            insertText(text)
            suggestions.pendingUndo = record
        } else {
            insertText(text)
        }
        // iOS revient aux lettres après une apostrophe tapée depuis les chiffres ;
        // de même après un déclencheur de snippet (« ; » de « ;adr »).
        if state.mode != .letters, base == "'" || snippets.isTrigger(text) { state.mode = .letters }
    }

    /// Corrige localement un mot français sans homographe non accentué (« tres » → « très »).
    private func applyAutoFrenchAccent(in proxy: UITextDocumentProxy) {
        guard state.settings.autoFrenchAccents, state.language == .french,
              state.panel == .keys,
              proxy.isSecureTextEntry != true,
              proxy.autocorrectionType != .no,
              proxy.keyboardType != .emailAddress,
              proxy.keyboardType != .URL,
              let before = proxy.documentContextBeforeInput, !before.isEmpty else { return }
        if let after = proxy.documentContextAfterInput, let first = after.first, !first.isWhitespace {
            return
        }
        let chars = Array(before)
        var start = chars.count
        while start > 0, chars[start - 1].isLetter || chars[start - 1] == "-" { start -= 1 }
        guard start < chars.count else { return }
        // Ignore les mots collés à @, /, ., _, ou un chiffre (email, URL, code, identifiant).
        if start > 0 {
            let prev = chars[start - 1]
            if "@/._:".contains(prev) || prev.isNumber { return }
        }
        let word = String(chars[start...])
        guard let accented = FrenchTypoFixer.autoAccent(word: word), accented != word else { return }
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(accented)
    }

    func insertText(_ text: String) {
        guard let proxy else { return }
        if let search = activeSearch { search.appendToSearch(text); return }
        proxy.insertText(text)
        resetTransientState()
        if state.shift == .on { state.shift = .off }
        // Raccourci complet qui commence par un signe (« ;adr ») : développé tout de suite.
        if snippets.expandAfterTyping() {
            afterTextChange()
            return
        }
        refreshReturnKeyEnabled()
        suggestions.scheduleUpdate()
    }

    func insertSpace() {
        guard let proxy else { return }
        if let search = activeSearch { search.appendToSearch(" "); return }
        if snippets.expandBeforeSeparator(" ") {
            resetTransientState(keepSnippetUndo: true)
            state.assign(\.mode, .letters)
            afterTextChange()
            return
        }
        let record = suggestions.finishWord(separator: " ")
        if record == nil { applyAutoFrenchAccent(in: proxy) }
        if record == nil, state.settings.doubleSpacePeriod, lastActionWasSpace,
           TextRules.shouldConvertDoubleSpace(before: proxy.documentContextBeforeInput) {
            proxy.deleteBackward()
            proxy.insertText(". ")
            resetTransientState()
        } else {
            proxy.insertText(" ")
            resetTransientState()
            lastActionWasSpace = true
            suggestions.pendingUndo = record
        }
        state.assign(\.mode, .letters)
        afterTextChange()
    }

    var canSubmit: Bool { activeSearch != nil || state.isReturnKeyEnabled }

    func insertNewline() {
        guard let proxy else { return }
        // Dans l'éditeur de code, Retour va à la ligne (avec indentation) au lieu de valider.
        if let code, code.isSearching { code.newline(); return }
        if let search = activeSearch { search.endSearch(returnToPanel: true); return }
        if snippets.expandBeforeSeparator("\n") {
            resetTransientState(keepSnippetUndo: true)
            afterTextChange()
            return
        }
        let record = suggestions.finishWord(separator: "\n")
        proxy.insertText("\n")
        resetTransientState()
        suggestions.pendingUndo = record
        afterTextChange()
    }

    /// Suggestion touchée dans la barre.
    func selectSuggestion(_ suggestion: Suggestion) {
        if suggestion.kind == .snippet, let id = suggestion.reference {
            resetTransientState()
            snippets.expandFromSuggestion(id: id)
            afterTextChange()
            return
        }
        if suggestion.kind == .grammar { resetTransientState() }
        let addedSpace = suggestions.accept(suggestion)
        lastActionWasSpace = addedSpace   // double espace ensuite → « . »
        afterTextChange()
    }

    // MARK: Suppression

    func deleteBackward() {
        guard let proxy else { return }
        if let search = activeSearch { search.deleteInSearch(); return }
        if !ai.undoIfPossible(), !snippets.undoExpansionIfPossible(), !suggestions.undoAutocorrectionIfPossible(),
           !suggestions.deleteSwipedWordIfPossible() {
            proxy.deleteBackward()
        }
        resetTransientState()
        afterTextChange()
    }

    /// Efface le mot précédent (suppression accélérée en maintien).
    func deleteWordBackward() {
        guard let proxy else { return }
        if let search = activeSearch { search.deleteInSearch(); return }
        let count = TextRules.wordDeletionLength(before: proxy.documentContextBeforeInput)
        for _ in 0..<count { proxy.deleteBackward() }
        resetTransientState()
        afterTextChange()
    }

    /// Toute nouvelle action fait oublier l'annulation possible, l'espace automatique et le dernier swipe.
    private func resetTransientState(keepSnippetUndo: Bool = false) {
        if !keepSnippetUndo { snippets.forgetUndo() }
        ai.forgetUndo()
        lastActionWasSpace = false
        suggestions.pendingUndo = nil
        suggestions.lastInsertWasSuggestion = false
        suggestions.activeSwipe = nil
        state.assign(\.showsToolbar, false)
    }

    // MARK: Emojis, presse-papiers, trackpad

    /// Emoji touché (panneau ou résultats de recherche) : inséré tel quel et ajouté aux récents.
    func insertEmoji(_ value: String) {
        guard let proxy else { return }
        proxy.insertText(value)
        resetTransientState()
        emoji.record(value)
        afterTextChange()
    }

    /// Texte de l'historique du presse-papiers.
    func paste(_ text: String) {
        guard state.hasFullAccess, state.settings.clipboardHistoryEnabled, let proxy else { return }
        proxy.insertText(text)
        resetTransientState()
        afterTextChange()
    }

    /// Snippet choisi dans le panneau ou la recherche.
    func insertSnippet(_ snippet: Snippet) {
        guard snippets.isAvailable else { return }
        snippets.endSearch(returnToPanel: false)
        resetTransientState()
        snippets.insert(snippet)
        state.assign(\.panel, .keys)
        afterTextChange()
    }

    /// Ferme les panneaux sans interroger le document que l'hôte est en train de retirer.
    func endSession() {
        ai.endSession()
        gif.close()
        code?.close()
        snippets.endSession()
        suggestions.endSession()
        resetTransientState()
        trackpadModel = nil
        lastShiftTap = nil
        closeSearch()
        state.assign(\.panel, .keys)
        state.assign(\.mode, .letters)
    }

    private func closeSearch() {
        clipboard.resetPanel()
        emoji.endSearch(returnToPanel: false)
        snippets.endSearch(returnToPanel: false)
        ai.endSearch(returnToPanel: false)
        gif.endSearch(returnToPanel: false)
        emoji.tonePicker = nil
    }

    /// Mode développeur (bouton </> des outils) : l'éditeur de code s'ouvre au-dessus des touches.
    func openCodeEditor() {
        closeSearch()
        resetTransientState()
        code?.open()
    }

    func showPanel(_ panel: KeyboardPanel) {
        closeSearch()
        state.assign(\.showsToolbar, false)
        state.assign(\.panel, panel)
        if panel == .keys {
            state.assign(\.mode, .letters)
            updateAutoCapitalization()
        }
    }

    // MARK: Trackpad

    /// Instantané du texte pris au début du geste. Le contexte du proxy se met à jour de façon
    /// asynchrone après chaque déplacement : s'y fier ferait attendre ou sauter des lignes.
    /// On suit donc nous-mêmes la position du curseur dans ce texte figé.
    private struct TrackpadModel {
        var layout: VisualLineLayout?
        let words: TrackpadWords
        var cursor: Int
        /// Reprendre le contexte au prochain déplacement par mot ou par ligne.
        var needsResync = false
        /// Colonne gardée pendant un déplacement vertical (oubliée dès qu'on bouge horizontalement).
        var goalX: CGFloat?
    }
    private var trackpadModel: TrackpadModel?

    func beginTrackpad() {
        guard activeSearch == nil else { return }
        trackpadModel = makeTrackpadModel()
    }

    private func makeTrackpadModel() -> TrackpadModel? {
        guard let proxy, let view = controller?.view else { return nil }
        let before = proxy.documentContextBeforeInput ?? ""
        let after = proxy.documentContextAfterInput ?? ""
        // Champ supposé pleine largeur, marges de UITextView/Notes (~20 pt de chaque côté).
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: controller?.traitCollection)
        let text = before + after
        let layout = VisualLineLayout(text: text, width: view.bounds.width - 40, font: font)
        let cursor = layout?.characterIndex(forUTF16: (before as NSString).length) ?? before.count
        return TrackpadModel(layout: layout, words: TrackpadWords(text: text), cursor: cursor)
    }

    /// Calcule la diagonale dans l'instantané et envoie un seul déplacement à l'app.
    func moveCursor(characters: Int, words: Int, lines: Int) {
        // Éditeur de code : le trackpad y déplace le curseur, lignes comprises.
        if let code, code.isSearching { code.moveCaret(characters: characters, words: words, lines: lines); return }
        // Demande à l'IA en cours : le trackpad déplace son curseur à elle, pas celui de l'app.
        if let search = activeSearch { search.moveInSearch(characters: characters, words: words); return }
        if words != 0 || lines != 0, trackpadModel == nil || trackpadModel?.needsResync == true {
            trackpadModel = makeTrackpadModel()
        }
        // Un champ peut masquer le texte autour du curseur. Dans ce cas, avancer à la lettre.
        var offset = words == 0 ? characters : words
        if var model = trackpadModel {
            if words != 0, model.words.count > 0 {
                let target = model.words.position(from: model.cursor, by: words)
                offset = target - model.cursor
            }
            if offset != 0 {
                model.cursor += offset
                model.goalX = nil
                if model.cursor < 0 || model.cursor > model.words.count {
                    model.needsResync = true
                }
            }
            if lines != 0, !model.needsResync {
                offset += verticalOffset(lines: lines, model: &model, canRefresh: offset == 0)
            }
            if words != 0, model.cursor == 0 || model.cursor == model.words.count {
                model.needsResync = true
            }
            trackpadModel = model
        }
        if offset != 0 { proxy?.adjustTextPosition(byCharacterOffset: offset) }
    }

    private func verticalOffset(lines: Int, model: inout TrackpadModel, canRefresh: Bool) -> Int {
        guard var layout = model.layout else { return 0 }
        if model.goalX == nil { model.goalX = layout.caretX(at: model.cursor) }
        let up = lines < 0
        var offset = 0
        for _ in 0..<abs(lines) {
            var target = layout.position(from: model.cursor, up: up, goalX: model.goalX)
            // Au bord, le proxy peut connaître davantage de texte. Ne le relire qu'avant
            // le premier pas, car les suivants n'ont pas encore été envoyés à l'app.
            if target == nil, canRefresh, offset == 0, let fresh = makeTrackpadModel(),
               let freshLayout = fresh.layout, freshLayout.text != layout.text {
                let goalX = model.goalX
                model = fresh
                model.goalX = goalX
                layout = freshLayout
                target = layout.position(from: model.cursor, up: up, goalX: goalX)
            }
            guard let target else { break }
            offset += target - model.cursor
            model.cursor = target
        }
        return offset
    }

    /// Fin du trackpad : le contexte a changé, on repart de zéro.
    func cursorMoved() {
        guard activeSearch == nil else { return }
        trackpadModel = nil
        resetTransientState()
        afterTextChange()
    }

    // MARK: Swipe

    var canSwipe: Bool { suggestions.allowsSwipe && activeSearch == nil }

    /// Fin d'un swipe : insère le mot reconnu. Renvoie vrai si un mot a été inséré.
    func insertSwipe(path: [CGPoint], geometry: KeyboardGeometry) -> Bool {
        resetTransientState()
        let inserted = suggestions.insertSwipe(path: path, geometry: geometry)
        if inserted, state.shift == .on { state.shift = .off }
        afterTextChange()
        return inserted
    }

    private func afterTextChange() {
        updateAutoCapitalization()
        refreshReturnKeyEnabled()
        suggestions.scheduleUpdate()
    }

    // MARK: Majuscule et pages

    /// Un tap bascule Maj ; deux taps rapprochés verrouillent ; un tap sur le verrou le retire.
    func toggleShift() {
        let now = Date()
        if state.shift == .capsLock {
            state.shift = .off
            lastShiftTap = now
        } else if let last = lastShiftTap, now.timeIntervalSince(last) < 0.35 {
            state.shift = .capsLock
            lastShiftTap = nil
        } else {
            state.shift = state.shift == .off ? .on : .off
            lastShiftTap = now
        }
    }

    func switchMode(_ mode: KeyboardMode) {
        state.assign(\.mode, mode)
        if mode == .letters { updateAutoCapitalization() }
    }

    // MARK: Système

    func dismissKeyboard() {
        controller?.dismissKeyboard()
    }

    func handleInputModeList(from view: UIView, event: UIEvent) {
        controller?.handleInputModeList(from: view, with: event)
    }

    // MARK: Contexte

    /// Majuscule automatique en début de phrase (si le champ et les réglages le permettent).
    func updateAutoCapitalization() {
        guard state.shift != .capsLock, activeSearch == nil, let proxy else { return }
        let mode = AutocapitalizationMode(proxy.autocapitalizationType)
        let shouldCapitalize = state.settings.autoCapitalization
            && TextRules.shouldAutoCapitalize(before: proxy.documentContextBeforeInput, mode: mode)
        state.assign(\.shift, shouldCapitalize ? .on : .off)
    }

    func refreshAppearance() {
        state.assign(\.keyboardAppearance, proxy?.keyboardAppearance ?? .default)
    }

    /// À appeler quand le champ change (apparition, textDidChange).
    func refreshFromDocument() {
        guard let proxy else { return }
        ai.documentChanged(proxy.swypDocumentID)
        ai.refreshSelection()
        state.assign(\.returnKey, ReturnKeyAppearance(proxy.returnKeyType))
        refreshAppearance()
        afterTextChange()
    }

    private func refreshReturnKeyEnabled() {
        guard let proxy else { return }
        let automatic = proxy.enablesReturnKeyAutomatically == true
        state.assign(\.isReturnKeyEnabled, !automatic || proxy.hasText)
    }
}

extension UITextDocumentProxy {
    /// Au changement de champ, UIKit peut renvoyer nil malgré la signature non optionnelle.
    /// Lire le getter public comme un objet avant la conversion en UUID évite un trap Swift.
    var swypDocumentID: UUID? {
        let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
        let object: NSObjectProtocol = self
        guard object.responds(to: getter) else { return nil }
        return object.perform(getter)?.takeUnretainedValue() as? UUID
    }
}
