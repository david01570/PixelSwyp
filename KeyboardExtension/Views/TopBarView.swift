import SwiftUI
import SharedKit

/// Barre au-dessus des touches. Selon le contexte :
/// recherche (emojis, snippets), en-tête du panneau, barre d'outils, ou 3 suggestions (la meilleure au milieu).
/// Sans suggestion et sans Accès complet, elle signale le mode dégradé.
struct TopBarView: View {
    let state: KeyboardState
    let emoji: EmojiController
    let clipboard: ClipboardController
    let snippets: SnippetController
    let ai: AIController
    let gif: GIFController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme
    var liveDictation: LiveDictationController? = nil
    let onSelect: (Suggestion) -> Void

    private var sideMargin: CGFloat {
        KeyMetrics.usesModernStyle && state.device == .phone && !state.isLandscape ? 6 : 0
    }

    var body: some View {
        Group {
            if let liveDictation, liveDictation.isInlineActive {
                InlineDictationBar(dictation: liveDictation, theme: theme)
            } else if let line = clipboard.prompt {
                let search = clipboard.filingID == nil
                promptBar(line, symbol: search ? "magnifyingglass" : "folder",
                          placeholder: search ? tr("Rechercher dans les copies") : tr("Nom du dossier"),
                          cancelLabel: tr("Annuler"), allowsEmpty: search, edit: clipboard.edit,
                          cancel: { clipboard.endSearch(returnToPanel: false) },
                          submit: { clipboard.endSearch(returnToPanel: true) })
            } else if emoji.isSearching {
                EmojiSearchBar(emoji: emoji, actions: actions, feedback: feedback, theme: theme)
            } else if snippets.isSearching {
                SnippetSearchBar(snippets: snippets, actions: actions, feedback: feedback, theme: theme)
            } else if let live = ai.live {
                translationBar(live)
            } else if let prompt = ai.prompt {
                promptBar(prompt, symbol: ai.studio == nil ? "sparkles" : "photo", placeholder: ai.studio != nil ? tr("Décris ton image…") : ai.continuing ? tr("Continuer le fil…") : ai.promptTool?.title ?? tr("Demandez à \(ai.provider.displayName)…"),
                          cancelLabel: tr("Annuler la demande"), edit: ai.editPrompt,
                          cancel: ai.cancelPrompt, submit: { ai.endSearch(returnToPanel: true) })
            } else if let search = gif.search {
                // « Rechercher sur KLIPY » : texte imposé par KLIPY pour sa recherche.
                promptBar(search, symbol: "magnifyingglass", placeholder: tr("Rechercher sur KLIPY"),
                          cancelLabel: tr("Annuler la recherche"), allowsEmpty: true, edit: gif.editSearch,
                          cancel: gif.cancelSearch, submit: { gif.endSearch(returnToPanel: true) })
            } else if state.panel == .emoji {
                emojiHeader
            } else if state.panel == .clipboard {
                clipboardHeader
            } else if state.panel == .snippets {
                snippetsHeader
            } else if state.panel == .ai, let studio = ai.studio {
                HStack {
                    Button { ai.closeStudio() } label: { Label("Outils", systemImage: "chevron.left") }
                    Spacer()
                    Label(studio.provider.rawValue, systemImage: "photo")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    abcButton { ai.close() }
                }
                .foregroundStyle(theme.foreground)
                .padding(.horizontal, 12)
            } else if state.panel == .ai {
                aiHeader
            } else if state.panel == .gif {
                gifHeader
            } else if gif.showsCopiedNotice {
                gifCopiedNotice
            } else if state.showsToolbar && state.settings.toolsButton != .hidden {
                // Les outils passent avant la pastille « Annuler » : le bouton Outils doit toujours répondre.
                // La pastille revient à la fermeture des outils tant que l'annulation est possible.
                toolbar
            } else {
                HStack(spacing: 0) {
                    if state.settings.toolsButton == .left { toolbarToggle }
                    if state.settings.aiPosition == .left { sparkleButton }
                    if let dictation = state.pendingDictation {
                        pendingDictationChip(dictation)
                    } else if ai.canUndo {
                        aiUndoChip
                    } else {
                        suggestionsOrBanner
                    }
                    if state.settings.showsDictationButton && state.hasFullAccess { micButton }
                    if state.settings.aiPosition == .right { sparkleButton }
                    if state.settings.toolsButton == .right { toolbarToggle }
                }
            }
        }
        .padding(.horizontal, sideMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Barre d'outils

    private var toolbarToggle: some View {
        ToolbarControl(open: state.showsToolbar, onRight: state.settings.toolsButton == .right, tint: UIColor(theme.secondaryText)) { [state, feedback] in
            state.showsToolbar.toggle()
            feedback.selectionChanged()
        }
        .frame(width: 44 + 2 * sideMargin, height: state.metrics.topBarHeight)
        .padding(state.settings.toolsButton == .right ? .trailing : .leading, -sideMargin)
    }

    // MARK: Dictée Rambler

    @ViewBuilder
    private var micButton: some View {
        if let liveDictation, liveDictation.isHostReady {
            Button {
                // Retour haptique/sonore géré par le contrôleur (démarrage de dictée).
                liveDictation.startInline()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(theme.primaryKey)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                        .offset(x: -7, y: 9)
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(state.settings.dictationMode == .rambler
                       ? "Passer en dictée Verbatim (exacte)"
                       : "Passer en dictée Rambler (intelligente)") {
                    liveDictation.toggleDictationMode()
                }
                Button("Couper le micro continu", role: .destructive) {
                    liveDictation.shutdownBackgroundMic()
                }
            }
            .accessibilityIdentifier("pixelswyp.mic")
            .accessibilityLabel("Dictée directe dans le champ")
        } else {
            Link(destination: DictationLauncher.url) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 40, height: 44)
                    .background(Color.black.opacity(0.002))
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("pixelswyp.mic")
            .accessibilityLabel("Dictée vocale Rambler")
        }
    }

    private func pendingDictationChip(_ dictation: PendingDictation) -> some View {
        HStack(spacing: 6) {
            Button {
                feedback.keyDown(.space)
                ai.insertDictation(dictation.text)
                PendingDictationStore().clear()
                state.pendingDictation = nil
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.primaryForeground)
                    Text(dictation.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.primaryForeground)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(theme.primaryKey))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insérer la dictée : \(dictation.text)")

            Button {
                feedback.selectionChanged()
                PendingDictationStore().clear()
                state.pendingDictation = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 30, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ignorer la dictée")
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions IA

    /// ✨ : ouvre le menu des actions IA (aucun envoi tant qu'aucune action n'est touchée).
    private var sparkleButton: some View {
        Button {
            feedback.selectionChanged()
            ai.open()
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 20))
                .foregroundStyle(theme.secondaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("swyp.ai")
        .accessibilityLabel("Actions IA")
    }

    private func translationBar(_ live: LiveTranslation) -> some View {
        HStack(spacing: 4) {
            Button { ai.stopLive() } label: {
                Image(systemName: "xmark").frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Fermer la traduction")
            Button { live.toggle() } label: {
                HStack(spacing: 3) {
                    Text(live.targetLabel).font(.system(size: 14, weight: .semibold))
                    Image(systemName: "arrow.left.arrow.right").font(.caption2)
                }
                .frame(width: 52, height: 32).background(theme.key, in: Capsule())
            }
            .accessibilityLabel("Traduire en \(live.target.displayName). Changer de langue")
            if let prompt = ai.prompt {
                VStack(alignment: .leading, spacing: 1) {
                    PromptField(line: prompt, placeholder: tr("Écris ici…"), theme: theme, edit: ai.editPrompt)
                        .frame(height: 23)
                    Text(live.error ?? (live.output.isEmpty ? (live.busy ? tr("Traduction…") : tr("Apple · Sur l’iPhone")) : live.output))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1).truncationMode(.head)
                        .foregroundStyle(live.error == nil ? theme.secondaryText : theme.foreground)
                }
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.key, in: RoundedRectangle(cornerRadius: 10))
                Button { ai.endSearch(returnToPanel: true) } label: {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 28))
                        .foregroundStyle(prompt.isEmpty ? theme.secondaryText : theme.primaryKey)
                        .frame(width: 42, height: 44)
                }
                .disabled(prompt.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Voir la traduction")
            } else {
                Text("Traduction · Apple").font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.75)
                abcButton { ai.close() }
            }
        }
        .foregroundStyle(theme.foreground)
        .padding(.horizontal, 5)
    }

    private var aiHeader: some View {
        HStack(spacing: 6) {
            if ai.phase == .menu && state.hasFullAccess {
                HStack(spacing: 0) {
                    aiTab(tr("Texte"), tools: false)
                    aiTab(tr("Outils"), tools: true)
                }
                .background(theme.secondaryText.opacity(0.12), in: Capsule())
            } else {
                Image(systemName: "sparkles").font(.system(size: 19))
                Text(ai.showsTools ? tr("Outils") : tr("Texte")).font(.headline)
            }
            Button {
                ai.refreshSelection()
                ai.showsSource.toggle()
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text(ai.provider.displayName).font(.system(size: 14, weight: .semibold))
                        if ai.phase == .menu {
                            Image(systemName: ai.showsSource ? "chevron.up" : "chevron.down").font(.caption2)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        Text(ai.sourceLabel).fixedSize()
                        Text("\(ai.scope.text.count) car.")
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityLabel(ai.sourceLabel)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(ai.phase != .menu)
            .accessibilityHint("Vérifier le texte à envoyer ou coller une sélection")
            if ai.phase == .menu {
                if state.hasFullAccess && !ai.session.isEmpty {
                    Button {
                        feedback.selectionChanged()
                        ai.showsSource = false
                        ai.startPrompt(continuing: true)
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            VStack(spacing: 0) {
                                Text("Continuer").font(.system(size: 14, weight: .semibold))
                                if ai.threadProvider != state.settings.aiProvider {
                                    Text(ai.threadProvider.displayName).font(.caption2)
                                }
                            }.fixedSize()
                            Image(systemName: "bubble.left.and.bubble.right")
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .foregroundStyle(Color.blue)
                    .accessibilityLabel("Continuer le fil")
                    .contextMenu {
                        Button("Effacer le fil", role: .destructive) { ai.clearSession() }
                    }
                }
                abcButton { ai.close() }
            }
        }
        .foregroundStyle(theme.foreground)
        .padding(.leading, 10)
        .padding(.trailing, 6)
    }

    private func aiTab(_ title: String, tools: Bool) -> some View {
        let selected = ai.showsTools == tools
        return Button {
            guard !selected else { return }
            feedback.selectionChanged()
            ai.switchSection()
        } label: {
            Text(title)
                .lineLimit(1).minimumScaleFactor(0.7)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .frame(width: title.count > 8 ? 80 : 54, height: 34)   // « Herramientas »
                .background(selected ? theme.key : Color.clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var aiUndoChip: some View {
        HStack(spacing: 0) {
            Button {
                feedback.selectionChanged()
                _ = ai.undoIfPossible()
            } label: {
                Label(ai.undoCount > 1 ? "\(undoTitle) (\(ai.undoCount))" : undoTitle, systemImage: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.foreground)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(theme.key))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    /// Saisie dans le clavier lui-même (demande ✨, recherche de GIF) : tapée sur les touches,
    /// envoyée avec la touche retour ou ➤.
    private func promptBar(_ prompt: EditableLine, symbol: String, placeholder: String, cancelLabel: String,
                           allowsEmpty: Bool = false, edit: @escaping ((inout EditableLine) -> Void) -> Void,
                           cancel: @escaping () -> Void, submit: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button {
                cancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(cancelLabel)
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .foregroundStyle(prompt.isEmpty ? theme.secondaryText : theme.foreground)
                // Texte, curseur et sélection gérés par le clavier (toucher, double toucher, appui long).
                PromptField(line: prompt, placeholder: placeholder, theme: theme, edit: edit)
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 36)
            .background(Capsule().fill(theme.key))
            Button {
                feedback.selectionChanged()
                submit()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 29))
                    .foregroundStyle(prompt.isEmpty && !allowsEmpty ? theme.secondaryText : theme.primaryKey)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!allowsEmpty && prompt.text.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityLabel("Envoyer")
        }
        .padding(.horizontal, 4)
    }

    /// La flèche de fermeture conserve le côté choisi dans les réglages.
    private var toolbar: some View {
        HStack(spacing: 0) {
            if state.settings.toolsButton == .left { toolbarToggle }

            ToolStrip(tools: state.settings.visibleTools, feedback: feedback) { tool in
                switch tool {
                case .clipboard: actions.showPanel(.clipboard)
                case .emoji: actions.showPanel(.emoji)
                case .snippets: actions.showPanel(.snippets)
                case .ai: ai.open()
                case .code: actions.openCodeEditor()
                case .gif:
                    actions.showPanel(.gif)
                    gif.open()
                }
            }
            .frame(height: state.metrics.topBarHeight)
            if state.settings.toolsButton == .right { toolbarToggle }
        }
        .padding(state.settings.toolsButton == .right ? .leading : .trailing, 6)
        // Icônes au trait partout (le contexte du clavier peut imposer la variante pleine).
        .environment(\.symbolVariants, .none)
    }

    // MARK: En-têtes des panneaux

    /// « ABC » en haut à droite de chaque panneau (✨, emojis, GIF, presse-papiers, snippets) : retour aux lettres.
    private func abcButton(_ action: (() -> Void)? = nil) -> some View {
        Button {
            feedback.selectionChanged()
            if let action { action() } else { actions.showPanel(.keys) }
        } label: {
            Text("ABC")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme.foreground)
                .frame(width: 68, height: 34)
                .background(theme.key, in: Capsule())
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Retour au clavier")
    }

    private var gifHeader: some View {
        HStack(spacing: 0) {
            searchPill(gif.query.isEmpty ? tr("Rechercher sur KLIPY") : gif.query) { gif.startSearch() }
            if !gif.query.isEmpty {
                Button {
                    feedback.selectionChanged()
                    gif.clearQuery()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Revenir aux tendances")
            }
            abcButton().padding(.trailing, 6)
        }
    }

    /// Après la copie d'un GIF, quelques secondes : rappel de le coller.
    private var gifCopiedNotice: some View {
        Button {
            gif.dismissNotice()
        } label: {
            Label("GIF copié · appui long dans le champ › Coller", systemImage: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(theme.foreground)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emojiHeader: some View {
        HStack(spacing: 0) {
            searchPill(tr("Rechercher des emojis")) { emoji.startSearch() }
            abcButton().padding(.trailing, 6)
        }
    }

    private var snippetsHeader: some View {
        HStack(spacing: 0) {
            if state.hasFullAccess, !snippets.snippets.isEmpty {
                searchPill(tr("Rechercher des snippets")) { snippets.startSearch() }
            } else {
                Text("Snippets")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.foreground)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            abcButton().padding(.trailing, 6)
        }
    }

    private func searchPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(theme.key))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
    }

    private var clipboardHeader: some View {
        HStack(spacing: 5) {
            Button { clipboard.startSearch() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    Text(clipboard.query.isEmpty ? tr("Rechercher") : clipboard.query)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 34)
                .background(theme.key, in: Capsule())
            }
            .disabled(!clipboard.isAvailable)
            if !clipboard.query.isEmpty {
                Button { clipboard.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Effacer la recherche")
            }
            Button {
                if clipboard.selecting { clipboard.endSelection() }
                else { clipboard.selecting = true }
            } label: {
                Image(systemName: clipboard.selecting ? "xmark.circle" : "checklist")
                    .font(.system(size: 19)).frame(width: 34, height: 40)
            }
            .disabled(!clipboard.isAvailable || clipboard.items.isEmpty)
            .accessibilityLabel(clipboard.selecting ? tr("Annuler la sélection") : tr("Collage multiple"))
            Menu {
                Button("Tous les dossiers") { clipboard.folder = nil }
                ForEach(clipboard.folders, id: \.self) { name in
                    Button(name) { clipboard.folder = name }
                }
                Divider()
                Button("Effacer hors favoris", role: .destructive) { clipboard.clearUnpinned() }
            } label: {
                Image(systemName: clipboard.folder == nil ? "folder" : "folder.fill")
                    .frame(width: 34, height: 40)
            }
            .disabled(!clipboard.isAvailable)
            .accessibilityLabel("Dossiers et historique")
            abcButton()
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.foreground)
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 8)
    }

    // MARK: Suggestions

    @ViewBuilder
    private var suggestionsOrBanner: some View {
        Group {
            if state.settings.predictionsEnabled && !state.suggestions.isEmpty {
                suggestionRow
            } else if !state.hasFullAccess {
                Label("Accès complet désactivé : haptique, réglages et apprentissage indisponibles", systemImage: "lock.fill")
                    .font(.footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 12)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var suggestionRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(state.suggestions.enumerated()), id: \.offset) { index, suggestion in
                if index > 0 {
                    Rectangle()
                        .fill(theme.secondaryText.opacity(0.32))
                        .frame(width: 0.65, height: 22)
                }
                Button {
                    onSelect(suggestion)
                } label: {
                    suggestionLabel(suggestion)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(theme.foreground)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SuggestionButtonStyle(theme: theme))
            }
        }
    }

    /// Snippet : éclair devant son titre, pour le distinguer d'un mot.
    @ViewBuilder
    private func suggestionLabel(_ suggestion: Suggestion) -> some View {
        if suggestion.kind == .grammar {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14))
                Text(suggestion.text).font(.system(size: 17, weight: .semibold))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Correction grammaticale, \(suggestion.text)")
        } else if suggestion.kind == .snippet {
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill").font(.system(size: 12)).foregroundStyle(theme.secondaryText)
                Text(suggestion.text).font(.system(size: 17, weight: .medium))
            }
        } else {
            Text(label(for: suggestion))
                .font(.system(size: 17.5, weight: suggestion.isAutocorrection ? .semibold : .regular))
        }
    }

    /// Le mot tapé est entre guillemets quand une correction l'attend : le toucher le garde.
    private func label(for suggestion: Suggestion) -> String {
        guard suggestion.kind == .typed, state.hasPendingAutocorrection else { return suggestion.text }
        return state.language == .french ? "« \(suggestion.text) »" : "“\(suggestion.text)”"
    }
}

/// Recherche d'emoji : la requête (tapée sur les touches) puis les résultats, ou les récents si elle est vide.
private struct EmojiSearchBar: View {
    let emoji: EmojiController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme

    var body: some View {
        let query = emoji.searchQuery ?? ""
        let values = query.isEmpty ? emoji.recents : emoji.searchResults.map(emoji.displayedValue(for:))

        HStack(spacing: 6) {
            Button {
                emoji.endSearch()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Fermer la recherche")

            HStack(spacing: 0) {
                Image(systemName: "magnifyingglass").padding(.trailing, 4)
                if query.isEmpty {
                    SearchCursor(theme: theme).padding(.trailing, 2)
                    Text("Rechercher").lineLimit(1)
                } else {
                    // Curseur collé au texte : pas d'espace fantôme après le dernier caractère.
                    Text(query).lineLimit(1)
                    SearchCursor(theme: theme).padding(.leading, 1)
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(query.isEmpty ? theme.secondaryText : theme.foreground)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(theme.key))
            .layoutPriority(1)

            if !query.isEmpty, values.isEmpty {
                Text(emoji.catalog == nil ? "…" : tr("Aucun résultat"))
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                            Button {
                                feedback.keyDown(.character(value))
                                actions.insertEmoji(value)
                            } label: {
                                Text(value).font(.system(size: 26)).frame(width: 40, height: 40)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Recherche de snippets : la requête puis les résultats (titres) ; toucher un résultat l'insère.
private struct SnippetSearchBar: View {
    let snippets: SnippetController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme

    var body: some View {
        let query = snippets.searchQuery ?? ""

        HStack(spacing: 6) {
            Button {
                snippets.endSearch()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Fermer la recherche")

            HStack(spacing: 0) {
                Image(systemName: "magnifyingglass").padding(.trailing, 4)
                if query.isEmpty {
                    SearchCursor(theme: theme).padding(.trailing, 2)
                    Text("Snippets").lineLimit(1)
                } else {
                    // Curseur collé au texte : pas d'espace fantôme après le dernier caractère.
                    Text(query).lineLimit(1)
                    SearchCursor(theme: theme).padding(.leading, 1)
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(query.isEmpty ? theme.secondaryText : theme.foreground)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(theme.key))
            .layoutPriority(1)

            if snippets.searchResults.isEmpty {
                Text("Aucun résultat")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(snippets.searchResults) { snippet in
                            Button {
                                feedback.keyDown(.space)
                                actions.insertSnippet(snippet)
                            } label: {
                                Text(snippet.displayTitle)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(theme.foreground)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .frame(height: 32)
                                    .background(Capsule().fill(theme.key))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Une cible UIKit de la pleine hauteur de la barre, indépendante du dessin du symbole.
private struct ToolbarControl: UIViewRepresentable {
    let open: Bool
    let onRight: Bool
    let tint: UIColor
    let activate: () -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        // Même traitement que KeyboardTouchView, limité à la cible du bouton.
        button.backgroundColor = UIColor(white: 0, alpha: 0.002)
        button.accessibilityIdentifier = "swyp.tools"
        button.addAction(UIAction { [activate] _ in activate() }, for: .primaryActionTriggered)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        let name = open ? (onRight ? "chevron.right" : "chevron.left") : "ellipsis.circle"
        let config = UIImage.SymbolConfiguration(pointSize: 18, weight: open ? .semibold : .regular)
        button.setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
        button.accessibilityLabel = open ? tr("Fermer les outils") : tr("Outils")
        button.tintColor = tint
    }
}

/// UIKit gère le suivi du doigt, la loupe de sélection et le rendu Liquid Glass.
private struct ToolStrip: UIViewRepresentable {
    let tools: [KeyboardTool]
    let feedback: KeyFeedback
    let activate: (KeyboardTool) -> Void
    @Environment(\.colorScheme) private var scheme

    func makeUIView(context: Context) -> ToolSegments {
        let control = ToolSegments(frame: .zero)
        control.accessibilityIdentifier = "swyp.toolStrip"
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: ToolSegments, context: Context) {
        control.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        control.configure(tools: tools, feedback: feedback, activate: activate)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ToolSegments, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: min(40, proposal.height ?? 40))
    }
}

/// Bande d'outils : le contrôle segmenté du système, pour son vrai rendu Liquid Glass.
/// La goutte de verre (la loupe qui suit le doigt) n'existe que sur le segment sélectionné :
/// le segment touché est donc sélectionné dès le contact, la goutte apparaît sous le doigt et
/// suit le glissé ; au relâchement, l'outil sous le doigt s'ouvre. Ce sont des actions, pas
/// des onglets : la sélection disparaît ensuite.
final class ToolSegments: UISegmentedControl, UIGestureRecognizerDelegate {
    private var tools: [KeyboardTool] = []
    private weak var feedback: KeyFeedback?
    private var activate: ((KeyboardTool) -> Void)?
    private var lastIndex: Int?
    /// Un doigt est posé, ou son outil est en train de s'ouvrir.
    private var touching = false
    private var clearTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // VoiceOver et accès clavier : la sélection passe par ici, sans toucher.
        addAction(UIAction { [weak self] _ in self?.selectedWithoutTouch() }, for: .valueChanged)
        // Quand la goutte de verre suit le doigt, le système reprend le toucher au contrôle :
        // le relâchement n'arrive plus jusqu'à lui. Ce suivi parallèle, qui ne bloque rien,
        // voit toujours où le doigt se lève.
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.cancelsTouchesInView = false
        press.delaysTouchesBegan = false
        press.delaysTouchesEnded = false
        press.delegate = self
        addGestureRecognizer(press)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    func configure(tools: [KeyboardTool], feedback: KeyFeedback, activate: @escaping (KeyboardTool) -> Void) {
        self.activate = activate
        self.feedback = feedback
        guard self.tools != tools else { return }
        self.tools = tools
        removeAllSegments()
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        for (index, tool) in tools.enumerated() {
            if tool == .gif {
                insertSegment(withTitle: tool.title, at: index, animated: false)
            } else {
                let image = UIImage(systemName: tool.symbol, withConfiguration: config)
                image?.accessibilityLabel = tool.title
                insertSegment(with: image, at: index, animated: false)
            }
        }
        selectedSegmentIndex = UISegmentedControl.noSegment
    }

    // Garder une grande cible tactile sans étirer le contrôle système.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -4).contains(point)
    }

    /// Segments de largeur égale.
    private func index(at point: CGPoint) -> Int? {
        guard bounds.width > 0, !tools.isEmpty, self.point(inside: point, with: nil) else { return nil }
        return min(tools.count - 1, max(0, Int(point.x / bounds.width * CGFloat(tools.count))))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first, let index = index(at: touch.location(in: self)) {
            clearTask?.cancel()
            touching = true
            // Avant le traitement du système : le toucher commence sur le segment sélectionné,
            // ce qui fait naître la goutte de verre sous le doigt.
            selectedSegmentIndex = index
        }
        super.touchesBegan(touches, with: event)
    }

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        let index = index(at: press.location(in: self))
        switch press.state {
        case .began, .changed:
            touching = true
            clearTask?.cancel()
            if let index, index != lastIndex { feedback?.selectionChanged() }
            lastIndex = index ?? lastIndex
        case .ended:
            lastIndex = nil
            guard let index, tools.indices.contains(index) else { return finishTouch() }
            let tool = tools[index]
            // Un court instant pour voir la goutte se poser sur l'outil choisi.
            clearTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self else { return }
                self.activate?(tool)
                self.finishTouch(after: .milliseconds(250))
            }
        default:
            lastIndex = nil
            finishTouch()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    private func selectedWithoutTouch() {
        guard !touching, tools.indices.contains(selectedSegmentIndex) else { return }
        feedback?.selectionChanged()
        activate?(tools[selectedSegmentIndex])
        clearSelection(after: .milliseconds(250))
    }

    private func finishTouch(after delay: Duration = .zero) {
        touching = false
        clearSelection(after: delay)
    }

    private func clearSelection(after delay: Duration) {
        clearTask?.cancel()
        clearTask = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self, !self.touching else { return }
            self.selectedSegmentIndex = UISegmentedControl.noSegment
        }
    }
}

private struct SuggestionButtonStyle: ButtonStyle {
    let theme: KeyboardTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed ? theme.specialKey.opacity(0.6) : .clear)
                    .padding(.vertical, 4)
            }
    }
}

/// Curseur dessiné des barres de recherche (le texte tapé n'est pas un vrai champ de saisie).
struct SearchCursor: View {
    let theme: KeyboardTheme
    var body: some View {
        Rectangle().fill(theme.primaryKey).frame(width: 2, height: 18)
    }
}
