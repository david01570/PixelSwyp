import Testing
import UIKit
import SwiftUI
@testable import SharedKit

/// Champ en mémoire. Aucun accès à un document, au réseau ou au presse-papiers du téléphone.
@MainActor
private final class Document: NSObject, UITextDocumentProxy {
    var before = ""
    var after = ""
    var documentContextBeforeInput: String? { before }
    var documentContextAfterInput: String? { after }
    var selectedText: String?
    /// Suite de la sélection que l'app ne transmet pas (Notes coupe les longues sélections).
    var unreportedSelection = ""
    var documentInputMode: UITextInputMode? { nil }
    var documentIdentifier = UUID()
    var hasText: Bool { !before.isEmpty || !after.isEmpty }
    var keyboardType: UIKeyboardType = .webSearch
    var keyboardAppearance: UIKeyboardAppearance = .default
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var autocorrectionType: UITextAutocorrectionType = .no
    var returnKeyType: UIReturnKeyType = .search
    var enablesReturnKeyAutomatically = true
    var isSecureTextEntry = false
    func insertText(_ text: String) { selectedText = nil; unreportedSelection = ""; before += text }
    func deleteBackward() { if !before.isEmpty { before.removeLast() } }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        // Comme iOS : déplacer le curseur annule la sélection (il repart de sa fin).
        if let selected = selectedText {
            before += selected + unreportedSelection
            selectedText = nil
            unreportedSelection = ""
        }
        let text = before + after
        let index = max(0, min(text.count, before.count + offset))
        before = String(text.prefix(index))
        after = String(text.dropFirst(index))
    }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
}

@MainActor
private final class Host: UIInputViewController {
    let document = Document()
    override var textDocumentProxy: UITextDocumentProxy { document }
}

@MainActor
private final class KeyboardFixture {
    let host = Host()
    let state = KeyboardState()
    lazy var emoji = EmojiController(state: state)
    lazy var snippets = SnippetController(state: state)
    lazy var clipboard = ClipboardController(state: state)
    lazy var ai = AIController(state: state)
    lazy var gif = GIFController(state: state)
    lazy var suggestions = SuggestionController(state: state)
    lazy var code = CodeController(state: state)
    lazy var actions = KeyboardActionHandler(state: state, suggestions: suggestions,
                                             emoji: emoji, snippets: snippets, ai: ai, gif: gif, clipboard: clipboard, code: code)

    init(clipboardStore: ClipboardStore? = nil) {
        clipboard = ClipboardController(state: state, store: clipboardStore)
        host.view.frame = CGRect(x: 0, y: 0, width: 440, height: 274)
        actions.controller = host
        snippets.controller = host
        ai.controller = host
        code.controller = host
        suggestions.controller = host
        suggestions.snippets = snippets
    }
}

@Suite(.serialized) @MainActor
struct KeyboardTests {
    @Test func generateJavaFromDraft() async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let draft = "ecris la suite de fibonace"
        let result = "class Fibonacci {}"
        let editor = CodeController(state: k.state) { provider, _, action, text, key, _, _ in
            #expect(provider == .apple && key.isEmpty)
            #expect(action == .development(.code))
            #expect(text.contains("Java") && text.hasSuffix(draft))
            return result
        }
        editor.controller = k.host
        editor.open()
        editor.languageOverride = .java
        editor.appendToSearch(draft)
        editor.run(.code)
        for _ in 0..<100 where editor.phase == .running(.code) { await Task.yield() }
        try #require(editor.generatedCode == result)
        #expect(editor.buffer.text == draft)
        editor.applyGeneratedCode()
        #expect(editor.buffer.text == result)
        #expect(k.host.document.before.isEmpty)
        editor.insertIntoDocument()
        #expect(k.host.document.before == result)
    }

    @Test func codeEditorKeepsLinesClearAtScrollEdges() throws {
        guard #available(iOS 26.0, *) else { return }
        let editor = CodeTextUIView()
        let text = try #require(editor.subviews.compactMap { $0 as? UITextView }.first)
        editor.configure(line: EditableLine("écrit hello"), language: .java, dark: true,
                         textColor: .white, tint: .systemBlue)
        #expect(text.topEdgeEffect.isHidden)
        #expect(text.bottomEdgeEffect.isHidden)
        #expect(text.isScrollEnabled)
    }

    /// Mode développeur : les touches tapent dans l'éditeur, pas dans l'app ; Retour indente ;
    /// le clavier s'agrandit ; « Insérer » envoie le code dans le champ de l'app.
    @Test func developerModeEditor() {
        let k = KeyboardFixture()
        let doc = k.host.document
        doc.before = "Avant "
        let normalHeight = k.state.keyboardHeight
        k.actions.openCodeEditor()
        #expect(k.state.panel == .code)
        #expect(k.state.keyboardHeight == normalHeight + k.state.codeEditorHeight)
        for key in ["i", "f", " ", "x", " ", "{"] { k.actions.insertCharacter(key) }
        k.actions.insertNewline()
        k.actions.insertCharacter("y")
        #expect(k.code.buffer.text == "if x {\n    y\n}")
        #expect(doc.before == "Avant ")   // rien n'est parti dans l'app pendant la frappe
        k.actions.deleteBackward()
        #expect(k.code.buffer.text == "if x {\n    \n}")
        k.code.press(.tab)
        k.code.press(.escape)          // Esc sans sélection : ferme l'éditeur
        #expect(k.state.panel == .keys && k.state.keyboardHeight == normalHeight)
        k.actions.openCodeEditor()     // le code est gardé à la réouverture
        #expect(k.code.buffer.text == "if x {\n        \n}")
        k.code.insertIntoDocument()
        #expect(doc.before == "Avant if x {\n        \n}")
        #expect(k.state.panel == .keys)
    }

    @Test func documentIdentifierLoss() {
        let k = KeyboardFixture()
        #expect(k.host.document.swypDocumentID == k.host.document.documentIdentifier)
        k.host.document.selectedText = "Sélection"
        k.ai.open()
        k.ai.documentChanged(nil)
        #expect(k.state.panel == .keys && k.ai.scope.kind == .empty)
        #expect(k.ai.session.isEmpty)
    }

    @Test func partialNotesSelectionAndExplicitPaste() async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let doc = k.host.document
        let block = "```c\nint main() { return 0; }\n```"
        let ai = AIController(state: k.state) { _, _, _, input, _, _, _ in
            #expect(input == block)
            return "Explication"
        }
        ai.controller = k.host
        ai.open()
        doc.selectedText = "```c\n\n```"
        ai.refreshSelection()
        #expect(ai.scope.text.count == 9)
        ai.run(.development(.explain))
        try #require(ai.phase == .menu && ai.showsSource)
        ai.usePastedText(block)
        ai.refreshSelection()
        ai.showsSource = false
        ai.run(.development(.explain))
        for _ in 0..<100 where ai.phase == .running(.development(.explain)) { await Task.yield() }
        #expect(ai.streamedText == "Explication")
        ai.replace()
        #expect(doc.selectedText == "```c\n\n```" && doc.before.isEmpty)
        ai.close()
        #expect(ai.scope.text.isEmpty)
    }

    @Test(arguments: [true, false])
    func changedSelectionIsProtected(append: Bool) async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let doc = k.host.document
        let ai = AIController(state: k.state) { _, _, _, _, _, _, _ in "Résultat" }
        ai.controller = k.host
        doc.selectedText = "Premier passage"
        ai.open()
        ai.run(.fix)
        for _ in 0..<100 where ai.phase == .running(.fix) { await Task.yield() }
        try #require(ai.phase == .result(.fix, "Résultat"))
        doc.selectedText = "Deuxième passage"
        ai.refreshSelection()
        #expect(ai.scope.text == "Premier passage")
        if append { ai.append() } else { ai.replace() }
        if case .failed = ai.phase {} else { Issue.record("La modification aurait dû être bloquée") }
        #expect(doc.before.isEmpty && doc.selectedText == "Deuxième passage")
        ai.stop()
        #expect(ai.scope.text == "Deuxième passage")
    }


    @Test(arguments: AIAction.presets + [.custom("Explique")] + DevTool.allCases.map(AIAction.development))
    func expandedNotesSelection(action: AIAction) async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let doc = k.host.document
        doc.before = "Avant ✨\n"
        doc.after = "\nAprès"
        doc.selectedText = "123456789"
        let code = """
        ```c
        #include <stdio.h>
        int main() {
            int nombre;
            scanf("%d", &nombre);
            printf("%number", nombre);
            return 0;
        }
        ```
        """
        let ai = AIController(state: k.state) { _, _, _, text, _, _, _ in
            #expect(text == code)
            return "Résultat"
        }
        ai.controller = k.host
        ai.open()
        doc.selectedText = code
        ai.run(action)
        for _ in 0..<100 where ai.phase == .running(action) { await Task.yield() }
        try #require(ai.scope.text == code)
        ai.replace()
        for _ in 0..<50 where ai.phase == .result(action, "Résultat") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(doc.before == "Avant ✨\nRésultat")
        #expect(doc.after == "\nAprès")
        let undone = ai.undoIfPossible()
        #expect(undone && doc.before == "Avant ✨\n" + code)
    }


    @Test(arguments: AIAction.presets + [.custom("Bonjour")] + DevTool.allCases.map(AIAction.development))
    func assistantPreviewAndUndo(action: AIAction) async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        k.host.document.before = "Source"
        let ai = AIController(state: k.state) { _, _, received, text, _, _, partial in
            #expect(received == action)
            if case .custom = action { #expect(text.isEmpty) } else { #expect(text == "Source") }
            partial("Ré")
            return "Résultat"
        }
        ai.controller = k.host
        ai.open()
        ai.run(action)
        for _ in 0..<100 {
            if ai.phase != .running(action) { break }
            await Task.yield()
        }
        try #require(ai.phase == .result(action, "Résultat"))
        #expect(k.host.document.before == "Source")
        ai.replace()
        if case .custom = action { #expect(k.host.document.before == "SourceRésultat") }
        else { #expect(k.host.document.before == "Résultat") }
        let undone = ai.undoIfPossible()
        #expect(undone)
        #expect(k.host.document.before == "Source")
        ai.endSession()
        #expect(ai.session.isEmpty && ai.streamedText.isEmpty)
    }

    @Test func independentThreadsInNotes() async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let doc = k.host.document
        doc.before = "Dans Notes"
        let code = "int main() { return 0; }"
        var requests: [AIAction] = []
        let ai = AIController(state: k.state) { _, _, action, text, _, _, _ in
            #expect(text == (requests.isEmpty ? code : ""))
            requests.append(action)
            return requests.count == 1 ? "Explication du programme" : "Vers de poésie"
        }
        ai.controller = k.host
        ai.open()
        ai.switchSection()
        ai.usePastedText(code)
        ai.showsSource = false
        ai.run(.development(.explain))
        for _ in 0..<100 where ai.session.isEmpty { await Task.yield() }
        try #require(!ai.session.isEmpty)
        ai.stop()
        ai.switchSection()
        #expect(ai.session.isEmpty && !ai.usesPastedText)

        func ask(_ question: String, continuing: Bool = false) async throws -> AIAction {
            ai.startPrompt(continuing: continuing)
            ai.appendToSearch(question)
            ai.endSearch(returnToPanel: true)
            for _ in 0..<100 {
                if case .running = ai.phase { await Task.yield() } else { break }
            }
            try #require(ai.phase == .result(.custom(question), "Vers de poésie"))
            ai.stop()
            return try #require(requests.last)
        }

        let poem = try await ask("Écris un poème")
        #expect(poem == .custom("Écris un poème"))
        ai.startPrompt()
        ai.cancelPrompt()
        let followUp = try await ask("Ajoute une strophe", continuing: true)
        guard case .custom(let textRequest) = followUp else { Issue.record("Demande absente"); return }
        #expect(textRequest.contains("Écris un poème"))
        #expect(!textRequest.contains("programme"))
        let fresh = try await ask("Écris une lettre")
        #expect(fresh == .custom("Écris une lettre"))
        ai.close()
        ai.open()
        ai.switchSection()
        let tools = try await ask("Et la complexité ?", continuing: true)
        guard case .custom(let toolRequest) = tools else { Issue.record("Demande absente"); return }
        #expect(toolRequest.contains("Explication du programme"))
        #expect(!toolRequest.contains("poésie"))
        ai.clearSession()
        #expect(ai.session.isEmpty)
        ai.switchSection()
        #expect(!ai.session.isEmpty)
        ai.endSession()
        ai.open()
        #expect(ai.session.isEmpty)
        ai.switchSection()
        #expect(ai.session.isEmpty)
    }

    @Test func imageDraftIsSeparateFromNotes() throws {
        let k = KeyboardFixture()
        k.host.document.selectedText = "Privé"
        k.ai.open()
        k.ai.switchSection()
        k.ai.openStudio()
        #expect(k.ai.studio == nil)
        k.state.hasFullAccess = true
        k.ai.openStudio { provider in
            PictureStudio(provider: provider, configured: true) { _ in
                Issue.record("Envoi sans confirmation")
                return Data()
            }
        }
        let studio = try #require(k.ai.studio)
        #expect(studio.prompt.isEmpty)
        k.ai.describePicture()
        k.ai.appendToSearch("Un lac")
        k.ai.endSearch(returnToPanel: true)
        #expect(studio.prompt == "Un lac" && !studio.running)
        #expect(k.ai.session.isEmpty && k.host.document.selectedText == "Privé")
        k.ai.describePicture()
        k.ai.appendToSearch(" Bleu")
        k.ai.cancelPrompt()
        #expect(studio.prompt == "Un lac")
        k.ai.endSession()
        #expect(k.ai.studio == nil && !k.ai.isSearching)
    }

    @Test func temporaryConversation() {
        var session = AISession()
        let id = UUID()
        session.bind(document: id, provider: .apple)
        session.remember(.fix, answer: "Privé")
        #expect(session.isEmpty)
        session.remember(.custom("Une fonction Swift"), answer: "func exemple() {}")
        let followup = session.contextualize(.custom("Ajoute un test"))
        if case .custom(let prompt) = followup {
            #expect(prompt.contains("func exemple()") && prompt.contains("Ajoute un test"))
        } else { Issue.record("Contexte absent") }
        #expect(session.contextualize(.fix) == .fix)
        session.bind(document: id, provider: .claude)
        #expect(session.isEmpty)
        session.remember(.development(.debug), answer: "Test")
        session.bind(document: UUID(), provider: .claude)
        #expect(session.isEmpty)
    }

    @Test func allActionsFit() {
        #expect(DevTool.allCases.count + 3 == 8)
        #expect(AIPanelView.primary.count + 3 == 8 && AIPanelView.secondary.count + 2 + 3 == 8)
        let translations = Language.allCases.map(AIAction.translate)
        #expect(Set((AIPanelView.primary + AIPanelView.secondary + translations).map(\.settingKey)) == Set(AIAction.presets.map(\.settingKey)))
        typealias Panel = AIPanelView
        #expect(Panel.translations(languages: [.french, .english], current: .french) == [.translateFrench, .translateEnglish])
        #expect(Panel.translations(languages: Language.allCases, current: .spanish) == [.translateFrench, .translateEnglish])
        #expect(Panel.translations(languages: Language.allCases, current: .french) == [.translateEnglish, .translateSpanish])
        #expect(Panel.translations(languages: [.spanish], current: .spanish) == [.translateEnglish, .translateSpanish])
        #expect(Panel.translations(languages: [.english], current: .english) == [.translateEnglish, .translateFrench])
        for size in [CGSize(width: 304, height: 198), CGSize(width: 424, height: 216), CGSize(width: 800, height: 152)] {
            let grid = AIPanelView.ActionGrid(size: size)
            let rows = CGFloat(8 / grid.columns)
            #expect(grid.height >= 44)
            #expect(grid.height * rows + (rows - 1) * AIPanelView.ActionGrid.gap <= size.height)
        }
    }

    @Test func appearanceChangesWithoutTyping() {
        let k = KeyboardFixture()
        k.host.document.keyboardAppearance = .dark
        k.actions.refreshFromDocument()
        #expect(k.state.colorScheme(fallback: .light) == .dark)
        k.host.document.keyboardAppearance = .light
        k.actions.refreshAppearance()
        #expect(k.state.colorScheme(fallback: .dark) == .light)
        k.host.document.keyboardAppearance = .default
        k.actions.refreshFromDocument()
        #expect(k.state.colorScheme(fallback: .dark) == .dark)
        #expect(k.state.colorScheme(fallback: .light) == .light)
        k.state.interfaceStyle = .light
        #expect(k.state.colorScheme(fallback: .dark) == .light)
        k.state.interfaceStyle = .dark
        #expect(k.state.colorScheme(fallback: .light) == .dark)
    }

    @Test(arguments: KeyboardPalette.allCases)
    func keyboardTracksVisibleBackdrop(_ palette: KeyboardPalette) {
        guard KeyMetrics.usesModernStyle else { return }
        let k = KeyboardFixture()
        for dark in [true, false, true] {
            k.state.interfaceStyle = dark ? .dark : .light
            k.host.document.keyboardAppearance = dark ? .light : .dark
            k.actions.refreshAppearance()
            let scheme = k.state.colorScheme(fallback: dark ? .light : .dark)
            #expect(scheme == (dark ? ColorScheme.dark : .light))
            let theme = palette.theme(dark: scheme == .dark, reduceTransparency: false, intensity: 0.7)
            #expect(theme.foreground == (dark ? Color.white : .black))
            if palette == .system {
                let opacity = theme.key.resolve(in: EnvironmentValues()).opacity
                #expect(dark ? opacity < 0.3 : opacity > 0.9)
            }
        }
    }

    @Test func initialHeightAndRepeatedLayout() throws {
        let keyboard = KeyboardViewController()
        keyboard.loadViewIfNeeded()
        let view = try #require(keyboard.view)
        let height = try #require(view.constraints.first {
            $0.firstItem === view && $0.firstAttribute == .height && $0.secondItem == nil && $0.priority.rawValue == 999
        })
        #expect(height.isActive && height.constant > 0)
        for width: CGFloat in [440, 0, 375, 440] {
            view.frame = CGRect(x: 0, y: 0, width: width, height: 0)
            keyboard.viewWillLayoutSubviews()
            #expect(height.isActive && height.constant > 0)
        }
    }

    @Test(arguments: [false, true])
    func searchField(fullAccess: Bool) {
        let k = KeyboardFixture()
        k.state.hasFullAccess = fullAccess
        k.actions.refreshFromDocument()
        #expect(k.state.returnKey.label == "rechercher")
        #expect(!k.state.isReturnKeyEnabled)
        k.actions.toggleShift()
        k.actions.insertCharacter("s")
        k.actions.insertCharacter("w")
        k.actions.insertText("yp")
        #expect(k.host.document.before == "Swyp")
        #expect(k.state.isReturnKeyEnabled)
        k.actions.insertSpace()
        k.actions.insertSpace()
        #expect(k.host.document.before == "Swyp. ")
        k.actions.switchMode(.numbers)
        k.actions.insertCharacter("1")
        k.actions.switchMode(.symbols)
        k.actions.insertCharacter("#")
        k.actions.deleteBackward()
        k.actions.insertNewline()
        #expect(k.host.document.before == "Swyp. 1\n")
    }

    @Test func trackpad() {
        let k = KeyboardFixture()
        k.host.document.before = "une jolie ville"
        k.actions.beginTrackpad()
        k.actions.moveCursor(characters: -1, words: 0, lines: 0)
        #expect(k.host.document.after == "e")
        k.actions.moveCursor(characters: 0, words: -1, lines: 0)
        #expect(k.host.document.after == "ville")
        k.actions.moveCursor(characters: 0, words: -1, lines: 0)
        #expect(k.host.document.after == "jolie ville")
        k.actions.cursorMoved()
    }

    @Test func permissionsAndPanels() {
        let k = KeyboardFixture()
        k.ai.open()
        #expect(!k.ai.isAvailable && !k.clipboard.isAvailable && !k.snippets.isAvailable)
        k.ai.run(.fix)
        #expect(k.ai.phase == .menu)
        k.ai.close()
        k.state.hasFullAccess = true
        k.ai.open()
        #expect(k.ai.isAvailable && k.clipboard.isAvailable && k.snippets.isAvailable)
        #expect(k.ai.phase == .menu)
        k.ai.close()
        k.state.settings.clipboardHistoryEnabled = false
        #expect(!k.clipboard.isAvailable)
        k.actions.insertSnippet(Snippet(title: "Test", shortcut: ";t", content: "Bonjour"))
        #expect(k.host.document.before == "Bonjour")
        k.state.hasFullAccess = false
        k.actions.insertSnippet(Snippet(title: "Test", shortcut: ";t", content: "Interdit"))
        #expect(k.host.document.before == "Bonjour")
    }

    @Test func swipeAndUndo() throws {
        let k = KeyboardFixture()
        k.suggestions.prepare()
        k.host.document.before = "un"
        let geometry = KeyboardGeometry(rows: k.state.rows, size: CGSize(width: 390, height: 216),
                                        metrics: k.state.metrics)
        let keyboard = SwipeKeyboard(geometry: geometry)
        let sequence = try #require(keyboard.keySequence(for: "bonjour"))
        let path = sequence.compactMap { keyboard.centers[$0] }
        let inserted = k.actions.insertSwipe(path: path, geometry: geometry)
        #expect(inserted)
        #expect(k.host.document.before == "un bonjour")
        k.actions.deleteBackward()
        #expect(k.host.document.before == "un")
    }

    @Test func selectionAndPunctuation() {
        let k = KeyboardFixture()
        k.suggestions.prepare()
        k.actions.insertText("bonj")
        k.actions.selectSuggestion(Suggestion(text: "bonjour", kind: .completion))
        #expect(k.host.document.before == "bonjour ")
        k.actions.insertCharacter(",")
        #expect(k.host.document.before == "bonjour,")
        k.actions.insertSpace()
        k.actions.insertText("ami")
        k.actions.deleteWordBackward()
        #expect(k.host.document.before == "bonjour, ")
    }

    @Test func capsLockAndAccents() {
        let k = KeyboardFixture()
        k.actions.toggleShift()
        k.actions.toggleShift()
        #expect(k.state.shift == .capsLock)
        k.actions.insertCharacter("é")
        k.actions.insertCharacter("t")
        k.actions.toggleShift()
        k.actions.insertCharacter("é")
        #expect(k.host.document.before == "ÉTé")
    }

    @Test func emojiAndSearch() {
        let k = KeyboardFixture()
        k.actions.showPanel(.emoji)
        k.emoji.startSearch()
        k.actions.insertText("joie")
        #expect(k.emoji.searchQuery == "joie")
        #expect(!k.host.document.hasText)
        k.actions.insertNewline()
        #expect(k.state.panel == .emoji)
        k.actions.insertEmoji("😄")
        #expect(k.emoji.recents.first == "😄")
        #expect(k.host.document.before == "😄")
        k.actions.showPanel(.keys)
        #expect(k.state.panel == .keys)
    }

    @Test func sensitiveFields() {
        let k = KeyboardFixture()
        #expect(k.actions.canSwipe)
        k.host.document.isSecureTextEntry = true
        #expect(!k.actions.canSwipe)
        k.host.document.isSecureTextEntry = false
        for type: UIKeyboardType in [.URL, .emailAddress, .phonePad, .numberPad] {
            k.host.document.keyboardType = type
            #expect(!k.actions.canSwipe)
        }
    }

    @Test(arguments: [false, true], HandPosition.allCases)
    func visibleKeyTargets(fullAccess: Bool, hand: HandPosition) {
        checkKeyTargets(fullAccess: fullAccess, hand: hand, compact: false)
    }

    @Test func keysWithoutTopBar() {
        checkKeyTargets(fullAccess: true, hand: .center, compact: true)
    }

    private func checkKeyTargets(fullAccess: Bool, hand: HandPosition, compact: Bool) {
        let k = KeyboardFixture()
        let state = k.state
        state.settings.layout = .qwerty
        state.settings.showsEmojiKey = !fullAccess
        state.settings.barEnabled = !compact
        let mirrored = fullAccess && hand != .center
        if mirrored {
            state.settings.toolsPosition = .right
            state.settings.aiPosition = .left
            state.settings.hiddenTools = [.gif, .snippets]
        }
        state.hasFullAccess = fullAccess
        state.keyboardWidth = 440
        state.settings.hand = hand
        if hand != .center {
            state.settings.heightPercent = fullAccess ? 115 : 90
            state.settings.palette = .iris
        }
        k.actions.refreshFromDocument()
        let feedback = KeyFeedback(state: state)
        let coordinator = KeyTouchCoordinator(state: state, actions: k.actions, feedback: feedback)
        let metrics = state.metrics
        let height = metrics.totalHeight(rowCount: state.rows.count)
        let root = KeyboardRootView(state: state, coordinator: coordinator, actions: k.actions,
                                    emoji: k.emoji, clipboard: k.clipboard, snippets: k.snippets,
                                    ai: k.ai, gif: k.gif, feedback: feedback, onSuggestion: { _ in })
        let host = UIHostingController(rootView: root.frame(width: 440, height: height))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        let frame = CGRect(x: 0, y: 0, width: 440, height: height)
        let window = UIWindow(frame: frame)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = frame
        _ = host.sizeThatFits(in: frame.size)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        if compact {
            #expect(host.view.hitTest(CGPoint(x: 27, y: 24), with: nil) is KeyboardTouchView)
        } else {
            // L’icône ne doit pas être la seule partie tactile de la cellule Outils.
            let right = KeyMetrics.usesModernStyle ? 55 : 43
            for x in [1, 9, 27, right] {
                for y in [1, 24, Int(metrics.topBarHeight) - 1] {
                    let hit = host.view.hitTest(CGPoint(x: mirrored ? 440 - x : x, y: y), with: nil)
                    #expect(hit?.accessibilityIdentifier == "swyp.tools")
                }
            }
            let button = host.view.hitTest(CGPoint(x: mirrored ? 431 : 9, y: 24), with: nil) as? UIButton
            button?.sendActions(for: .primaryActionTriggered)
            #expect(state.showsToolbar)
            host.view.layoutIfNeeded()
            let close = host.view.hitTest(CGPoint(x: mirrored ? 431 : 9, y: 24), with: nil) as? UIButton
            close?.sendActions(for: .primaryActionTriggered)
            #expect(!state.showsToolbar)
            host.view.layoutIfNeeded()
        }
        let inset = hand.inset(width: 440)
        let size = CGSize(width: 440 - inset, height: metrics.rowHeight * CGFloat(state.rows.count))
        let geometry = KeyboardGeometry(rows: state.rows, size: size, metrics: metrics)
        #expect(!geometry.keys.isEmpty)
        if hand != .center {
            let margin = CGPoint(x: hand == .right ? inset / 2 : 440 - inset / 2, y: height / 2)
            #expect(!(host.view.hitTest(margin, with: nil) is KeyboardTouchView))
        }
        for key in geometry.keys {
            let point = CGPoint(x: key.visualFrame.midX + (hand == .right ? inset : 0), y: metrics.topBarHeight + key.visualFrame.midY)
            #expect(host.view.hitTest(point, with: nil) is KeyboardTouchView)
        }
    }

    @Test func portraitSizingAndHandReset() {
        let state = KeyboardState()
        state.settings.hand = .left
        let normal = state.keyboardHeight
        state.settings.heightPercent = 115
        #expect(state.keyboardHeight > normal)
        state.expandedForSession = true
        #expect(state.hand == .center && state.settings.hand == .left)
        state.expandedForSession = false
        state.isLandscape = true
        #expect(state.hand == .center)
        #expect(state.metrics == KeyMetrics.standard(device: .phone, landscape: true))
        state.isLandscape = false
        state.device = .pad
        #expect(state.hand == .center)
    }

    @Test func interruptedSession() {
        let k = KeyboardFixture()
        k.actions.insertText("Essai")
        k.actions.insertSpace()
        k.actions.switchMode(.numbers)
        k.state.hasFullAccess = true
        k.ai.open()
        k.ai.startPrompt()
        k.actions.insertText("Test")
        k.actions.endSession()
        #expect(!k.ai.isSearching && k.state.panel == .keys && k.state.mode == .letters)
        k.host.document.before = "autre champ "
        k.actions.insertSpace()
        #expect(k.host.document.before == "autre champ  ")
        k.actions.paste("ok")
        k.state.hasFullAccess = false
        k.actions.paste("interdit")
        #expect(k.host.document.before == "autre champ  ok")
    }

    @Test func clipboardTimeout() async {
        let blocked = await PasteboardReader.read(timeout: .milliseconds(10)) {
            Thread.sleep(forTimeInterval: 0.15)
            return "réponse tardive"
        }
        #expect(blocked == nil)
        let allowed = await PasteboardReader.read(timeout: .seconds(1)) { !Thread.isMainThread }
        #expect(allowed == true)
    }

    @Test func printableASCII() {
        let state = KeyboardState()
        for layout in KeyboardLayoutType.allCases {
            state.settings.layout = layout
            var available = Set(" ")
            for mode: KeyboardMode in [.letters, .numbers, .symbols] {
                state.mode = mode
                for key in state.rows.joined() {
                    guard case .character(let base) = key.kind else { continue }
                    available.formUnion(base + base.uppercased() + AccentMap.variants(for: base, uppercase: false).joined())
                }
            }
            let required = Set((32...126).map { Character(UnicodeScalar($0)!) })
            #expect(required.isSubset(of: available))
        }
    }
}

extension KeyboardTests {
    @Test func overlappingLettersAndSpace() throws {
        let k = KeyboardFixture()
        let geometry = KeyboardGeometry(rows: k.state.rows, size: CGSize(width: 390, height: 216), metrics: k.state.metrics)
        let handler = KeyTouchCoordinator(state: k.state, actions: k.actions, feedback: KeyFeedback(state: k.state))
        let view = k.host.view!
        let fingers = [UITouch(), UITouch(), UITouch()]
        let keys: [KeyKind] = [.character("a"), .space, .character("b")]
        for (finger, kind) in zip(fingers, keys) {
            let key = try #require(geometry.keys.first { $0.kind == kind })
            handler.touchBegan(finger, key: key, point: CGPoint(x: key.visualFrame.midX, y: key.visualFrame.midY),
                               geometry: geometry, view: view, event: nil)
        }
        for finger in fingers.reversed() {
            handler.touchEnded(ObjectIdentifier(finger), point: .zero, view: view, event: nil)
        }
        #expect(k.host.document.before.lowercased() == "a b")
        #expect(k.state.pressedKeyIDs.isEmpty)
    }

    @Test func edgeDriftStaysOnInitialLetter() throws {
        let k = KeyboardFixture()
        let geometry = KeyboardGeometry(rows: k.state.rows, size: CGSize(width: 390, height: 216), metrics: k.state.metrics)
        let handler = KeyTouchCoordinator(state: k.state, actions: k.actions, feedback: KeyFeedback(state: k.state))
        let view = k.host.view!
        let finger = UITouch()
        let key = try #require(geometry.keys.first { $0.kind == .character("a") })
        let start = CGPoint(x: key.touchFrame.maxX - 2, y: key.visualFrame.midY)
        let drift = CGPoint(x: start.x + 4, y: start.y)
        handler.touchBegan(finger, key: key, point: start, geometry: geometry, view: view, event: nil)
        handler.touchMoved(ObjectIdentifier(finger), point: drift, key: geometry.hitTest(drift), view: view, event: nil)
        handler.touchEnded(ObjectIdentifier(finger), point: drift, view: view, event: nil)
        #expect(k.host.document.before.lowercased() == "a")
    }

    @Test func protectedInputAndLanguage() {
        let k = KeyboardFixture()
        k.state.settings.languages = [.french, .english]
        k.suggestions.prepare()
        let doc = k.host.document
        doc.autocorrectionType = .default
        for prefix in ["@deja", "var_deja", "https://site/deja", "a.b/deja", "100deja"] {
            doc.before = prefix
            k.actions.insertSpace()
            #expect(doc.before == prefix + " ")
        }
        doc.before = "deja"
        doc.after = "vu"
        k.actions.insertSpace()
        #expect(doc.before == "deja " && doc.after == "vu")
        doc.after = ""
        doc.isSecureTextEntry = true
        doc.before = "thank you"
        k.actions.insertSpace()
        #expect(k.state.language == .french)
        doc.isSecureTextEntry = false
        doc.before = "thank you"
        k.actions.insertSpace()
        #expect(k.state.language == .english)
        doc.before += "je suis"
        k.actions.insertSpace()
        #expect(k.state.language == .french)
    }
}

extension KeyboardTests {
    @Test func replyFromPasteProtectsDocument() async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        k.state.settings.aiInstructions = ["claude": "Privé", "apple": "Simple"]
        let doc = k.host.document
        doc.before = "Brouillon "
        let ai = AIController(state: k.state) { provider, _, action, text, _, prefs, _ in
            #expect(provider == .apple && action == .reply && text == "Tu viens ?")
            #expect(prefs == "Simple")
            return "À quelle heure ?"
        }
        ai.controller = k.host
        for changed in [true, false] {
            ai.open()
            ai.usePastedText("Tu viens ?")
            ai.showsSource = false
            ai.run(.reply)
            for _ in 0..<100 where ai.phase == .running(.reply) { await Task.yield() }
            try #require(ai.phase == .result(.reply, "À quelle heure ?"))
            #expect(ai.session.isEmpty)
            if changed { doc.before = "Autre " }
            ai.insertDraft()
            #expect(doc.before == (changed ? "Autre " : "Autre À quelle heure ?"))
        }
        #expect(ai.undoIfPossible())
        #expect(doc.before == "Autre ")
    }

    @Test func liveTranslationDebouncesAndInserts() async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        k.state.settings.aiProvider = .openai
        k.state.settings.aiInstructions = ["openai": "Privé", "apple": "Tutoyer"]
        k.host.document.before = "Note privée "
        var calls: [String] = []
        let ai = AIController(state: k.state) { provider, model, action, text, key, preferences, partial in
            #expect(provider == .apple && model == AppleModel.onDevice.rawValue)
            #expect(key.isEmpty && preferences == "Tutoyer")
            calls.append(text)
            partial("…")
            return action == .translateEnglish ? "Hello" : "Bonjour"
        }
        ai.controller = k.host
        ai.open()
        ai.startLive()
        let live = try #require(ai.live)
        ai.appendToSearch("Bon")
        ai.appendToSearch("jour")
        #expect(calls.isEmpty)
        for _ in 0..<150 where live.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(calls == ["Bonjour"] && live.output == "Hello")
        #expect(k.host.document.before == "Note privée ")
        live.toggle()
        ai.editPrompt { $0 = EditableLine("Hello") }
        ai.endSearch(returnToPanel: true)
        for _ in 0..<100 where live.busy { try await Task.sleep(for: .milliseconds(3)) }
        try #require(live.output == "Bonjour" && live.ready)
        #expect(calls == ["Bonjour", "Hello"])
        ai.insertDraft()
        #expect(k.host.document.before == "Note privée Bonjour")
        #expect(ai.live == nil && ai.session.isEmpty)
        #expect(ai.undoIfPossible())
        #expect(k.host.document.before == "Note privée ")
    }

    @Test func liveTranslationCancelledOnChange() async throws {
        let k = KeyboardFixture()
        let ai = AIController(state: k.state) { _, _, _, _, _, _, _ in
            Issue.record("Le brouillon annulé a été envoyé")
            return ""
        }
        ai.controller = k.host
        ai.open()
        ai.startLive()
        #expect(ai.live == nil)
        k.state.hasFullAccess = true
        ai.startLive()
        ai.deleteInSearch()
        #expect(ai.live == nil && !ai.isSearching)
        ai.startLive()
        ai.appendToSearch("Privé")
        ai.documentChanged(UUID())
        try await Task.sleep(for: .milliseconds(500))
        #expect(ai.live == nil && !ai.isSearching && k.state.panel == .keys)
    }
}

extension KeyboardTests {
    @Test func clipboardSearchAndSequence() throws {
        let store = try ClipboardStore(url: nil)
        store.add("École")
        store.add("  Bonjour  ")
        let k = KeyboardFixture(clipboardStore: store)
        k.state.hasFullAccess = true
        k.actions.showPanel(.clipboard)
        let clips = k.clipboard
        clips.reload()
        let first = try #require(clips.items.first { $0.text.contains("Bonjour") })
        clips.startSearch(filing: first)
        k.actions.insertText("Travail")
        k.actions.insertNewline()
        #expect(clips.folders == ["Travail"])
        clips.startSearch()
        k.state.isReturnKeyEnabled = false
        #expect(k.actions.canSubmit)
        k.actions.insertText("ecolet")
        k.actions.deleteBackward()
        k.actions.insertNewline()
        #expect(k.host.document.before.isEmpty && k.state.panel == .clipboard)
        #expect(clips.visible.map(\.text) == ["École"])
        let second = try #require(clips.visible.first)
        clips.query = ""
        clips.selecting = true
        clips.toggleSelection(second.id)
        clips.toggleSelection(first.id)
        clips.pasteSelection(using: k.actions, all: false)
        #expect(k.host.document.before == "École")
        #expect(clips.selection == [first.id])
        clips.toggleSelection(second.id)
        clips.pasteSelection(using: k.actions, all: true)
        #expect(k.host.document.before == "ÉcoleBonjour\nÉcole")
        #expect(!clips.selecting && clips.selection.isEmpty)
        clips.startSearch()
        k.actions.endSession()
        #expect(!clips.isSearching && clips.query.isEmpty)
    }

    @Test func clipboardImageThumbnail() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200))
        let png = renderer.pngData { _ in UIColor.blue.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 200, height: 200)) }
        let preview = try #require(PasteboardReader.thumbnail(png))
        let image = try #require(UIImage(data: preview))
        #expect(image.size.width <= 128)
        #expect(PasteboardReader.thumbnail(Data([1, 2])) == nil)
        let store = try ClipboardStore(url: nil)
        store.addImage(png, thumbnail: preview)
        store.addImage(png, thumbnail: preview)
        let item = try #require(store.items().first)
        #expect(item.kind == .image && store.count() == 1)
        #expect(item.thumbnail == preview && store.image(id: item.id) == png)
        store.clearUnpinned()
        #expect(store.image(id: item.id) == nil)
    }
}

extension KeyboardTests {
    @Test func grammarRulesAndValidation() throws {
        for (input, expected) in [("Tu est ", "es"), ("Nous avons fini. Ils a", "ont"),
                                  ("Vous fait", "faites"), ("Ils mange ", "mangent"), ("Nous parle ", "parlons"), ("She have ", "has"), ("They is.", "are"),
                                  ("Les enfant ", "enfants"), ("She work ", "works"), ("They likes", "like")] {
            #expect(GrammarSample(input, document: nil)?.local == expected)
        }
        #expect(GrammarSample("Je vous ai ", document: nil)?.local == nil)
        #expect(GrammarSample("Il nous parle ", document: nil)?.local == nil)
        #expect(GrammarSample("Ils sont ", document: nil)?.local == nil)
        #expect(GrammarSample("foo@bar.com ", document: nil) == nil)
        #expect(GrammarSample("let x = y ", document: nil) == nil)
        let sample = try #require(GrammarSample("Les fleurs sont jolie. ", document: nil))
        #expect(sample.checkedChange("Les fleurs sont jolies.") == "jolies")
        #expect(sample.checkedChange("The flowers are beautiful.") == nil)
        #expect(sample.checkedChange("Les fleurs sont joyeuses.") == nil)
        #expect(sample.checkedChange("Les fleurs sont jolies et grandes.") == nil)
    }

    @Test func grammarAcceptanceAndUndo() async throws {
        let k = KeyboardFixture()
        let doc = k.host.document
        doc.keyboardType = .default
        doc.autocorrectionType = .yes
        doc.before = "Tu est "
        k.suggestions.prepare()
        k.suggestions.scheduleUpdate()
        try await Task.sleep(for: .milliseconds(550))
        let suggestion = try #require(k.state.suggestions.first { $0.kind == .grammar })
        #expect(doc.before == "Tu est ")
        k.actions.selectSuggestion(suggestion)
        #expect(doc.before == "Tu es ")
        k.actions.deleteBackward()
        #expect(doc.before == "Tu est ")
        doc.before = "She have. "
        k.suggestions.scheduleUpdate()
        try await Task.sleep(for: .milliseconds(550))
        let next = try #require(k.state.suggestions.first { $0.kind == .grammar })
        doc.documentIdentifier = UUID()
        k.actions.selectSuggestion(next)
        #expect(doc.before == "She have. ")
        doc.before = "Ils mange "
        k.suggestions.scheduleUpdate()
        doc.isSecureTextEntry = true
        try await Task.sleep(for: .milliseconds(550))
        #expect(k.state.suggestions.isEmpty)
        doc.isSecureTextEntry = false
        k.state.settings.grammarEnabled = false
        k.suggestions.scheduleUpdate()
        try await Task.sleep(for: .milliseconds(550))
        #expect(!k.state.suggestions.contains { $0.kind == .grammar })
        k.actions.endSession()
    }
}

extension KeyboardTests {
    @Test func savedActionRunsWithoutKey() async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let item = try #require(SavedAIAction(title: "Trois points", instruction: "Fais une liste."))
        k.state.settings.savedActions = [item]
        let doc = k.host.document
        let action = AIAction.saved(item)
        for source in ["", "Texte", "Sélection", "Collé"] {
            doc.before = source == "Texte" ? source : ""
            doc.selectedText = source == "Sélection" ? source : nil
            let ai = AIController(state: k.state) { provider, _, request, text, key, _, _ in
                #expect(provider == .apple && key.isEmpty)
                #expect(action == request && text == source)
                return "Résultat"
            }
            ai.controller = k.host
            ai.open()
            if source == "Collé" { ai.usePastedText(source); ai.showsSource = false }
            let before = doc.before
            ai.run(action)
            for _ in 0..<200 where ai.phase == .running(action) { await Task.yield() }
            try #require(ai.phase == .result(action, "Résultat"))
            #expect(doc.before == before && ai.session.isEmpty)
            if source == "Texte" {
                ai.replace()
                #expect(doc.before == "Résultat")
                #expect(ai.undoIfPossible() && doc.before == before)
            }
            ai.endSession()
        }
    }
}

extension KeyboardTests {
    /// Notes ne transmet parfois qu'une partie de la sélection et un seul paragraphe autour du
    /// curseur : « Remplacer » et « Ajouter » doivent quand même s'appliquer.
    @Test(arguments: [AIAction.fix, .summarize], [false, true])
    func partialSelectionStillApplies(action: AIAction, append: Bool) async throws {
        let k = KeyboardFixture()
        k.state.hasFullAccess = true
        let doc = k.host.document
        doc.before = "Titre\n"
        doc.after = "\nFin"
        doc.selectedText = "Premier paragraphe."
        doc.unreportedSelection = "\nSuite."
        let ai = AIController(state: k.state) { _, _, _, _, _, _, _ in "Résultat" }
        ai.controller = k.host
        ai.open()
        ai.run(action)
        for _ in 0..<100 where ai.phase == .running(action) { await Task.yield() }
        try #require(ai.phase == .result(action, "Résultat"))
        if append { ai.append() } else { ai.replace() }
        for _ in 0..<50 where ai.phase == .result(action, "Résultat") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ai.phase == .menu && k.state.panel == .keys)
        #expect(doc.before == (append ? "Titre\nPremier paragraphe.\nSuite.\nRésultat" : "Titre\nRésultat"))
        #expect(doc.after == "\nFin")
    }

    @Test func undoAfterLongResult() {
        let long = String(repeating: "Phrase. ", count: 200) + "\nDernier paragraphe."
        // L'app ne montre que le paragraphe en cours.
        #expect(AIController.endsWithInsertion(before: "Dernier paragraphe.", inserted: long))
        #expect(AIController.endsWithInsertion(before: "Avant " + long, inserted: long))
        #expect(!AIController.endsWithInsertion(before: "Autre chose.", inserted: long))
        #expect(!AIController.endsWithInsertion(before: "", inserted: long))
    }
}

extension KeyboardTests {
    @Test func compactKeyboardAndEmojiSearch() {
        let k = KeyboardFixture()
        let state = k.state
        let normal = state.keyboardHeight
        state.settings.aiPosition = .hidden
        state.settings.toolsPosition = .hidden
        state.settings.showsDictationButton = false
        #expect(state.showsHeader && state.keyboardHeight == normal)
        state.settings.predictionsEnabled = false
        #expect(!state.showsHeader && state.keyboardHeight < normal)
        state.settings.toolsPosition = .right
        #expect(state.showsHeader)
        state.settings.hiddenTools = Set(KeyboardTool.allCases)
        #expect(!state.showsHeader)
        state.settings = KeyboardSettings()
        state.settings.barEnabled = false
        let compact = state.keyboardHeight
        #expect(!state.showsHeader && compact < normal)
        k.actions.showPanel(.emoji)
        #expect(state.showsHeader && state.keyboardHeight == normal)
        k.emoji.startSearch()
        #expect(state.panel == .keys && state.showsHeader && state.keyboardHeight == normal)
        k.emoji.endSearch()
        k.actions.showPanel(.keys)
        #expect(state.keyboardHeight == compact)
        state.settings.barEnabled = true
        #expect(state.keyboardHeight == normal && state.settings.toolsButton == .left)
    }
}

extension KeyboardTests {
    @Test func nativeToolStrip() async throws {
        let k = KeyboardFixture()
        let feedback = KeyFeedback(state: k.state)
        let control = ToolSegments(frame: CGRect(x: 0, y: 0, width: 308, height: 40))
        var activations: [KeyboardTool] = []
        for tools in [KeyboardTool.allCases, [.gif, .ai, .clipboard], [.code], []] {
            control.configure(tools: tools, feedback: feedback) { activations.append($0) }
            #expect(control.numberOfSegments == tools.count)
            #expect(control.selectedSegmentIndex == UISegmentedControl.noSegment)
            for (index, tool) in tools.enumerated() {
                if tool == .gif {
                    #expect(control.titleForSegment(at: index) == tool.title)
                } else {
                    #expect(control.imageForSegment(at: index)?.accessibilityLabel == tool.title)
                }
                // Sélection sans toucher (VoiceOver) : l'outil s'ouvre, puis la sélection s'efface.
                control.selectedSegmentIndex = index
                control.sendActions(for: .valueChanged)
                for _ in 0..<40 where control.selectedSegmentIndex != UISegmentedControl.noSegment {
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(control.selectedSegmentIndex == UISegmentedControl.noSegment)
            }
            #expect(activations == tools)
            activations.removeAll()
        }
    }
}

extension KeyboardTests {
    @Test func espagnolDansLeClavier() {
        let k = KeyboardFixture()
        k.state.settings.languages = [.spanish, .english]
        k.state.language = .french
        k.suggestions.prepare()
        #expect(k.state.language == .spanish)   // le français n'est plus actif
        let doc = k.host.document
        doc.autocorrectionType = .default
        doc.before = "Hola, te veo manana"
        k.actions.insertSpace()
        #expect(doc.before == "Hola, te veo mañana ")
    }

    @Test(arguments: [("yo habla", "hablo"), ("ellos tiene", "tienen"), ("hoy nosotros va", "vamos")])
    func accordsEspagnols(phrase: String, expected: String) {
        #expect(GrammarSample(phrase, document: nil)?.local == expected)
    }

    @Test(arguments: ["para nosotros es", "uno de ellos es", "yo hablo", "ella está"])
    func accordsEspagnolsCorrects(phrase: String) {
        #expect(GrammarSample(phrase, document: nil)?.local == nil)
    }
}
