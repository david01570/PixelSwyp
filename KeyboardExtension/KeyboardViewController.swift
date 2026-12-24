import UIKit
import SwiftUI
import SharedKit

/// Point d'entrée de l'extension (NSExtensionPrincipalClass).
/// Héberge la vue SwiftUI et relaie les évènements du système.
final class KeyboardViewController: UIInputViewController {
    private let state = KeyboardState()
    private lazy var suggestions = SuggestionController(state: state)
    private lazy var emoji = EmojiController(state: state)
    private lazy var clipboard = ClipboardController(state: state)
    private lazy var snippets = SnippetController(state: state)
    private lazy var ai = AIController(state: state)
    private lazy var liveDictation = LiveDictationController(state: state)
    private lazy var gif = GIFController(state: state)
    private lazy var code = CodeController(state: state)
    private lazy var actions = KeyboardActionHandler(state: state, suggestions: suggestions, emoji: emoji,
                                                     snippets: snippets, ai: ai, gif: gif, clipboard: clipboard, code: code)
    private lazy var feedback = KeyFeedback(state: state)
    private lazy var touchCoordinator = KeyTouchCoordinator(state: state, actions: actions, feedback: feedback)
    private var heightConstraint: NSLayoutConstraint?
    private var isPresentingKeyboard = false

    // MARK: Cycle de vie

    override func viewDidLoad() {
        super.viewDidLoad()
        // Un changement de mode peut se produire sans frappe ni nouvel appel à textDidChange.
        view.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIView, _) in
            guard let self, self.isPresentingKeyboard else { return }
            self.refreshKeyboardStyle()
            self.actions.refreshAppearance()
        }
        // Le système peut mesurer le clavier avant viewWillAppear, avec une largeur encore nulle.
        // Réglages lus d'abord : la rangée de chiffres change la hauteur, et iOS (puis l'app derrière)
        // retient la hauteur annoncée à l'ouverture. Une hauteur qui change pendant l'apparition
        // laissait le clavier recouvrir le champ.
        state.assign(\.settings, SettingsStore().loadForUse())
        AppLanguage.setMenus(state.settings.menuLanguage)
        // L'Info.plist annonce le français ; un iPhone dans une autre langue attend un clavier de cette langue.
        switch AppLanguage.current {
        case .french: break
        case .english: primaryLanguage = "en-US"
        case .spanish: primaryLanguage = "es-ES"
        }
        updateHeight()
        actions.controller = self
        feedback.attach(to: view)
        suggestions.controller = self
        snippets.controller = self
        suggestions.snippets = snippets
        // Expansion asynchrone ({presse-papiers}) terminée : majuscule et barre à jour.
        snippets.onTextChanged = { [weak self] in self?.actions.refreshFromDocument() }
        ai.controller = self
        ai.onTextChanged = { [weak self] in self?.actions.refreshFromDocument() }
        // Dictée progressive : le texte s'écrit dans le champ pendant qu'on parle,
        // avec retour haptique/sonore au démarrage et à l'arrêt.
        liveDictation.onStarted = { [weak self] in
            guard let self else { return }
            self.feedback.dictationStarted()
            self.ai.beginDictationSegment()
        }
        liveDictation.onPartial = { [weak self] text in
            self?.ai.updateDictationSegment(text)
        }
        liveDictation.onFinal = { [weak self] text in
            self?.ai.endDictationSegment(finalText: text)
        }
        liveDictation.onCancelled = { [weak self] in
            self?.ai.cancelDictationSegment()
        }
        // Édition vocale du brouillon : « efface ça », « remplace X par Y »…
        liveDictation.onVoiceEdit = { [weak self] command in
            self?.ai.applyVoiceEdit(command)
        }
        liveDictation.onStopped = { [weak self] in
            self?.feedback.dictationStopped()
        }
        // Session micro morte entre l'affichage du point vert et le toucher :
        // rouvrir l'app compagnon une fois plutôt que ne rien faire.
        liveDictation.onHostUnavailable = { [weak self] in
            DictationLauncher.open(from: self)
        }
        // GIF copié : retour aux lettres pour le coller tout de suite.
        gif.onCopied = { [weak self] in self?.actions.showPanel(.keys) }
        code.controller = self
        code.onTextChanged = { [weak self] in self?.actions.refreshFromDocument() }
        // L'éditeur de code agrandit le clavier : la hauteur suit le panneau affiché.
        observePanelHeight()

        let root = KeyboardRootView(state: state, coordinator: touchCoordinator, actions: actions, emoji: emoji,
                                    clipboard: clipboard, snippets: snippets, ai: ai, gif: gif, code: code,
                                    liveDictation: liveDictation,
                                    feedback: feedback) { [weak self] suggestion in
            self?.feedback.keyDown(.space)
            self?.actions.selectSuggestion(suggestion)
        }
        let host = UIHostingController(rootView: root)
        host.view.isOpaque = false
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isPresentingKeyboard = true
        state.expandedForSession = false
        // Les réglages ont pu changer dans l'app depuis la dernière apparition : relus avant
        // de calculer la hauteur, pour ne l'annoncer qu'une fois, déjà juste.
        reloadSettings()
        refreshEnvironment()
        actions.refreshFromDocument()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshKeyboardStyle()
        // Sans ça, iOS retarde les touchers près des bords de l'écran (gestes système).
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        if state.hasFullAccess != hasFullAccess {
            reloadSettings()
            actions.refreshFromDocument()
        } else {
            actions.refreshAppearance()
        }
        feedback.prepare()
        snippets.reload()
        suggestions.scheduleUpdate()
        suggestions.loadSupplementaryLexicon()
        suggestions.warmUpSpellChecker()
        clipboard.startMonitoring()
        // Surveillance continue du snapshot : le point vert (dictée directe)
        // reste juste tant que le clavier est visible.
        liveDictation.startMonitoring()
        // Insertion automatique directe dans le champ au retour depuis l'app de dictée
        // (filet de sécurité ; jamais un texte déjà inséré en direct).
        if hasFullAccess,
           state.settings.autoInsertDictation,
           textDocumentProxy.isSecureTextEntry != true,
           let dictation = state.pendingDictation,
           !DictationBridgeStore().isHandled(dictation.id) {
            state.pendingDictation = nil
            PendingDictationStore().clear()
            let text = dictation.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                ai.insertDictation(text)
            }
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        suggestions.releaseCaches()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isPresentingKeyboard = false
        state.assign(\.interfaceStyle, .unspecified)
        state.assign(\.keyboardAppearance, .default)
        touchCoordinator.reset()
        feedback.stopTrackpadEngine()
        clipboard.stopMonitoring()
        liveDictation.stopMonitoring()
        // Clavier caché : une demande en cours est abandonnée (rien n'est inséré).
        actions.endSession()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        refreshEnvironment()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        guard isPresentingKeyboard, !state.isTrackpadActive else { return }
        ai.refreshSelection()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        // Pendant le trackpad, chaque pas du curseur déclenche textDidChange : on attend
        // la fin du geste (cursorMoved) au lieu de recalculer les suggestions à chaque caractère.
        guard isPresentingKeyboard, !state.isTrackpadActive else { return }
        actions.refreshFromDocument()
    }

    // MARK: Environnement

    private func reloadSettings() {
        state.assign(\.settings, SettingsStore().loadForUse())
        AppLanguage.setMenus(state.settings.menuLanguage)
        state.assign(\.hasFullAccess, hasFullAccess)
        // Pour l'app : « clavier actif, Accès complet » (sans Accès complet, l'App Group est illisible).
        if hasFullAccess {
            AppGroup.userDefaults.set(Date().timeIntervalSince1970, forKey: AppGroup.keyboardLastSeenKey)
            state.pendingDictation = PendingDictationStore().load()
            state.backgroundImage = state.settings.useCustomBackgroundImage ? BackgroundImageStore.load() : nil
        } else {
            state.pendingDictation = nil
            state.backgroundImage = nil
        }
        suggestions.prepare()
        emoji.prepare()
    }

    private func refreshKeyboardStyle() {
        guard isPresentingKeyboard else { return }
        let style = view.traitCollection.userInterfaceStyle
        state.assign(\.interfaceStyle, style == .unspecified ? view.window?.traitCollection.userInterfaceStyle ?? .unspecified : style)
    }

    /// Appareil, orientation et touche 🌐, puis hauteur du clavier.
    private func refreshEnvironment() {
        refreshKeyboardStyle()
        state.assign(\.device, traitCollection.userInterfaceIdiom == .pad ? .pad : .phone)
        state.assign(\.isLandscape, isLandscape)
        state.assign(\.keyboardWidth, view.bounds.width)
        state.assign(\.showsGlobeKey, needsInputModeSwitchKey)
        updateHeight()
    }

    private var isLandscape: Bool {
        if let screen = view.window?.windowScene?.screen {
            return screen.bounds.width > screen.bounds.height
        }
        return traitCollection.verticalSizeClass == .compact
    }

    /// Rappelé à chaque changement de panneau (suivi d'observation à usage unique, réarmé).
    private func observePanelHeight() {
        withObservationTracking {
            _ = state.panel
            _ = state.showsHeader
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateHeight()
                self?.observePanelHeight()
            }
        }
    }

    private func updateHeight() {
        let height = state.keyboardHeight
        if let heightConstraint {
            if heightConstraint.constant != height { heightConstraint.constant = height }
            if !heightConstraint.isActive { heightConstraint.isActive = true }
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: height)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            heightConstraint = constraint
        }
    }
}
