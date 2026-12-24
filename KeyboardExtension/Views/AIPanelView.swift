import SwiftUI
import SharedKit

/// Panneau ✨ : choix de l'action, réponse du modèle en direct, puis Remplacer / Ajouter.
struct AIPanelView: View {
    @Environment(\.colorScheme) private var colorScheme
    let state: KeyboardState
    let ai: AIController
    let feedback: KeyFeedback
    let theme: KeyboardTheme
    @State private var more = false
    @State private var showSaved = false

    nonisolated static let primary: [AIAction] = [.reply, .improve, .fix, .summarize, .shorten]
    nonisolated static let secondary: [AIAction] = [.rephrase, .formal, .friendly]

    /// La grille a deux places pour traduire. Avec trois langues actives, la langue en cours de
    /// frappe laisse la sienne : c'est celle du texte à traduire.
    nonisolated static func translations(languages: [Language], current: Language) -> [AIAction] {
        var targets = Language.allCases.filter(languages.contains)
        if targets.count > 2 { targets.removeAll { $0 == current } }
        if targets.count < 2 { targets = targets == [.english] ? [.english, .french] : [.english] + targets }
        return targets.prefix(2).map(AIAction.translate)
    }

    var body: some View {
        VStack(spacing: 8) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if ai.phase != .menu { buttons }
        }
        .onChange(of: ai.showsTools) { showSaved = false; more = false }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(theme.foreground)
    }

    @ViewBuilder
    private var content: some View {
        if !state.hasFullAccess {
            message("lock.fill", tr("Les actions IA nécessitent l'Accès complet.\nRéglages › Général › Clavier › Claviers › PixelSwyp."))
        } else if let live = ai.live {
            liveReview(live)
        } else if let studio = ai.studio {
            picturePanel(studio)
        } else if ai.phase == .menu && (ai.showsSource || ai.scope.isEmptyCodeBlock) {
            sourcePreview
        } else {
            switch ai.phase {
            case .menu:
                VStack(spacing: 6) {
                    if !ai.showsTools {
                        pixelQuickStrip
                    }
                    if showSaved && !ai.showsTools && !state.settings.savedActions.isEmpty {
                        savedMenu
                    } else {
                        menu
                    }
                }
            case .running:
                preview(placeholder: tr("\(ai.provider.displayName) réfléchit…"), showsProgress: true)
            case .result:
                preview(placeholder: "", showsProgress: false)
            case .failed(_, let error):
                message("exclamationmark.triangle", error)
            }
        }
    }

    /// Barre horizontale rapide façon PixelBoard : styles & actions en 1 tap au-dessus de la grille.
    private var pixelQuickStrip: some View {
        let hasText = ai.scope.kind != .empty
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if hasText {
                    quickPill(tr("Typo FR"), symbol: "textformat.abc.dottedunderline", accent: true) {
                        ai.applyLocalFrenchTypoFix()
                    }
                    quickPill(tr("Corriger"), symbol: "checkmark.circle") {
                        ai.run(.fix)
                    }
                    quickPill(tr("Expressif"), symbol: "sparkles.rectangle.stack") {
                        ai.run(.expressive)
                    }
                    quickPill(tr("Concis"), symbol: "arrow.down.right.and.arrow.up.left") {
                        ai.run(.shorten)
                    }
                    quickPill(tr("Formel"), symbol: "briefcase") {
                        ai.run(.formal)
                    }
                    quickPill(tr("Amical"), symbol: "face.smiling") {
                        ai.run(.friendly)
                    }
                }
                quickPill(tr("Traduire"), symbol: "character.bubble", accent: !hasText) {
                    ai.startLive()
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func quickPill(_ title: String, symbol: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            feedback.selectionChanged()
            action()
        } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accent ? theme.primaryForeground : theme.foreground)
                .padding(.horizontal, 10)
                .frame(height: 29)
                .background(Capsule().fill(accent ? theme.primaryKey : theme.key))
        }
        .buttonStyle(.plain)
    }

    private var sourcePreview: some View {
        VStack(spacing: 6) {
            ScrollView {
                Text(ai.scope.isEmptyCodeBlock
                     ? tr("Code incomplet. Dans Notes, touche la sélection puis Copier. Ici, touche Coller pour charger le bloc entier.")
                     : ai.scope.text.isEmpty ? tr("Copie le message reçu ou la conversation, touche Coller puis Actions. Tu pourras vérifier la source avant de lancer la demande.") : ai.scope.text)
                    .font(.system(size: 15))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(theme.key, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                if ai.usesPastedText {
                    panelButton(tr("Sélection"), prominent: false) { ai.useDocument() }
                }
                PasteButton(payloadType: String.self) { strings in
                    if let text = strings.first { ai.usePastedText(text) }
                }
                if !ai.scope.isEmptyCodeBlock {
                    panelButton(tr("Actions"), prominent: true) { ai.showsSource = false }
                }
            }
        }
    }

    private var savedMenu: some View {
        VStack(spacing: 7) {
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(state.settings.savedActions) { item in
                        actionButton(item.title, symbol: "star.fill", height: 44, enabled: true) {
                            ai.run(.saved(item))
                        }
                        .accessibilityHint(item.instruction)
                    }
                }
            }
            HStack(spacing: 7) {
                actionButton(tr("Retour"), symbol: "chevron.left", height: 40, enabled: true) { showSaved = false }
                actionButton(tr("Demander…"), symbol: "text.bubble", height: 40, enabled: true, prominent: true) {
                    ai.startPrompt()
                }
            }
        }
    }

    private var menu: some View {
        GeometryReader { proxy in
            let layout = ActionGrid(size: proxy.size)
            let column = GridItem(.flexible(), spacing: ActionGrid.gap)
            LazyVGrid(columns: Array(repeating: column, count: layout.columns), spacing: ActionGrid.gap) {
                if ai.showsTools {
                    ForEach(DevTool.allCases, id: \.rawValue) { tool in
                        actionButton(tool.title, symbol: tool.symbol, height: layout.height, enabled: true) {
                            if ai.scope.kind == .empty { ai.startPrompt(tool: tool) }
                            else { ai.run(.development(tool)) }
                        }
                    }
                    actionButton(tr("Créer une image"), symbol: "photo.badge.plus", height: layout.height, enabled: true) {
                        ai.openStudio()
                    }
                    actionButton(tr("Effacer le fil"), symbol: "eraser", height: layout.height, enabled: !ai.session.isEmpty) {
                        ai.clearSession()
                    }
                } else {
                    let hasSaved = !state.settings.savedActions.isEmpty
                    let presets = more ? Self.secondary + Self.translations(languages: state.settings.languages, current: state.language) : Self.primary.filter { !hasSaved || $0 != .shorten }
                    ForEach(presets, id: \.settingKey) { action in
                        actionButton(action == .improve ? tr("Améliorer") : action.title, symbol: action.symbol,
                                     height: layout.height, enabled: ai.scope.kind != .empty || action == .reply || action == .summarize) {
                            if ai.scope.kind == .empty { ai.showsSource = true }
                            else { ai.run(action) }
                        }
                        .accessibilityLabel(action.title)
                    }
                    if hasSaved && !more {
                        actionButton(tr("Mes actions"), symbol: "star.fill", height: layout.height, enabled: true) {
                            showSaved = true
                        }
                    }
                    if hasSaved && more {
                        actionButton(tr("Raccourcir"), symbol: AIAction.shorten.symbol, height: layout.height,
                                     enabled: ai.scope.kind != .empty) { ai.run(.shorten) }
                    } else {
                        actionButton(proxy.size.width / CGFloat(layout.columns) < 172 ? tr("Trad. en direct") : tr("Traduire en direct"), symbol: "character.bubble", height: layout.height, enabled: true) {
                            ai.startLive()
                        }
                        .accessibilityLabel("Traduire en direct")
                    }
                    actionButton(more ? tr("Retour") : tr("Style et langues"), symbol: more ? "chevron.left" : "ellipsis.circle",
                                 height: layout.height, enabled: true) { more.toggle() }
                }
                actionButton(tr("Demander…"), symbol: "text.bubble",
                             height: layout.height, enabled: true, prominent: true) {
                    ai.startPrompt()
                }
            }
        }
    }

    private func liveReview(_ live: LiveTranslation) -> some View {
        VStack(spacing: 6) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(live.draft).foregroundStyle(theme.secondaryText).font(.system(size: 14))
                    Text(live.error ?? (live.output.isEmpty ? tr("Traduction…") : live.output)).font(.system(size: 17))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .background(theme.key, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                panelButton(tr("Modifier"), prominent: false) { ai.editLive() }
                if live.error != nil {
                    panelButton(tr("Réessayer"), prominent: true) { live.flush() }
                } else if live.busy {
                    ProgressView().frame(maxWidth: .infinity)
                } else if live.ready {
                    panelButton(tr("Copier"), prominent: !ai.canInsertDraft) {
                        UIPasteboard.general.string = live.output
                        ai.close()
                    }
                    if ai.canInsertDraft {
                        panelButton(tr("Insérer"), prominent: true) { ai.insertDraft() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func picturePanel(_ studio: PictureStudio) -> some View {
        @Bindable var studio = studio
        if !studio.configured {
            message("key", tr("Ajoute une clé \(studio.provider.rawValue) dans PixelSwyp › Actions IA › Images."))
        } else if studio.running {
            VStack(spacing: 12) {
                ProgressView()
                Text("Création en cours…")
                panelButton(tr("Arrêter"), prominent: false) { studio.cancel() }
            }
        } else if let image = studio.preview, !studio.editing {
            let wide = state.isLandscape && state.keyboardWidth >= 540
            let actions = wide ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 5))
            VStack(spacing: 4) {
                HStack {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(spacing: 5) {
                        actions {
                            panelButton(tr("Modifier"), prominent: false) { studio.edit(); ai.describePicture() }
                            panelButton(tr("Régénérer"), prominent: false) { studio.regenerate() }
                            panelButton(tr("Nouvelle"), prominent: false) { studio.back() }
                        }
                        if wide { copyButton(studio) }
                    }
                    .frame(maxWidth: wide ? 400 : 145)
                }
                if let error = studio.error { Text(error).font(.caption).lineLimit(2) }
                if !wide { copyButton(studio) }
            }
        } else {
            VStack(spacing: 6) {
                Button { ai.describePicture() } label: {
                    HStack {
                        Image(systemName: "pencil")
                        Text(studio.prompt.isEmpty ? (studio.editing ? tr("Décris la modification…") : tr("Décris ton image…")) : studio.prompt)
                            .multilineTextAlignment(.leading).lineLimit(2)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.key, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                let options = state.isLandscape ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 4))
                options {
                    Picker("Style", selection: $studio.style) {
                        ForEach(PictureStyle.allCases, id: \.self) { Text($0.title) }
                    }
                    Picker("Format", selection: $studio.shape) {
                        ForEach(PictureShape.allCases, id: \.self) { Text($0.title) }
                    }
                }
                .pickerStyle(.segmented)
                Text(studio.error ?? (studio.prompt.count > 4000 ? tr("4 000 caractères maximum.") :
                    (studio.editing ? tr("L’image et la consigne seront envoyées à \(studio.provider.rawValue). Facturation possible.")
                        : tr("La description sera envoyée à \(studio.provider.rawValue). Facturation possible."))))
                    .font(.caption).multilineTextAlignment(.center).foregroundStyle(theme.secondaryText)
                    .lineLimit(2).minimumScaleFactor(0.85)
                HStack {
                    if studio.editing { panelButton(tr("Annuler"), prominent: false) { studio.back() } }
                    panelButton(studio.editing ? tr("Appliquer") : tr("Générer"), prominent: true) {
                        if state.hasFullAccess { studio.submit() }
                    }
                    .disabled(!studio.ready).opacity(studio.ready ? 1 : 0.5)
                }
            }
        }
    }

    private func copyButton(_ studio: PictureStudio) -> some View {
        panelButton(studio.copied ? tr("Copiée · Colle dans ton app") : tr("Copier l’image"), prominent: true) {
            studio.copy()
        }
    }

    /// Les huit boutons de chaque page tiennent dans la zone des touches, sans défilement.
    struct ActionGrid {
        static let gap: CGFloat = 7
        let columns: Int
        let height: CGFloat

        init(size: CGSize) {
            columns = size.height < 190 && size.width >= 600 ? 4 : 2
            let count = AIPanelView.primary.count + 3
            let rows = CGFloat((count + columns - 1) / columns)
            height = max(0, (size.height - (rows - 1) * Self.gap) / rows)
        }
    }

    /// Action du menu : icône teintée, titre ; « Demander… » mis en avant (seule action sans texte).
    private func actionButton(_ title: String, symbol: String, height: CGFloat, enabled: Bool,
                              prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            feedback.selectionChanged()
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(prominent ? Color.white : (enabled ? theme.primaryKey : theme.secondaryText))
                    .frame(width: 22)
                Text(title).font(.system(size: 16, weight: .medium))
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(prominent ? Color.white : (enabled ? theme.foreground : theme.secondaryText))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.primaryKey)
                }
            }
            .opacity(enabled ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelCardStyle(theme: theme))
        .disabled(!enabled)
    }

    private func preview(placeholder: String, showsProgress: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if showsProgress, ai.streamedText.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().tint(theme.foreground)
                            Text(placeholder).foregroundStyle(theme.secondaryText)
                        }
                    }
                    // Blocs ``` colorés (code) ; texte simple sinon, comme avant.
                    CodeAwareText(text: ai.streamedText, theme: theme, dark: colorScheme == .dark)
                        .textSelection(.disabled)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.key.opacity(0.6)))
            .onChange(of: ai.streamedText) {
                if showsProgress { reader.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        PanelMessage(symbol: symbol, text: text, theme: theme)
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 8) {
            switch ai.phase {
            case .menu:
                EmptyView()
            case .running:
                panelButton(tr("Arrêter"), prominent: false) { ai.stop() }
            case .result(let action, _):
                panelButton(tr("Retour"), prominent: false) { ai.stop() }
                if action == .reply {
                    panelButton(tr("Copier"), prominent: !ai.canInsertDraft) {
                        UIPasteboard.general.string = ai.streamedText
                        ai.close()
                    }
                    if ai.canInsertDraft {
                        panelButton(tr("Insérer"), prominent: true) { ai.insertDraft() }
                    } else if !ai.usesPastedText {
                        panelButton(tr("Ajouter"), prominent: true) { ai.append() }
                    }
                } else if ai.usesPastedText {
                    panelButton(tr("Copier le résultat"), prominent: true) {
                        UIPasteboard.general.string = ai.streamedText
                        ai.close()
                    }
                } else {
                    panelButton(tr("Ajouter"), prominent: false) { ai.append() }
                    panelButton(ai.scope.kind == .empty ? tr("Insérer") : tr("Remplacer"), prominent: true) { ai.replace() }
                }
            case .failed:
                panelButton(tr("Retour"), prominent: false) { ai.stop() }
                if ai.isAvailable {
                    panelButton(tr("Réessayer"), prominent: true) { ai.retry() }
                }
            }
        }
    }

    private func panelButton(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button {
            feedback.selectionChanged()
            action()
        } label: {
            Text(title)
                .font(.system(size: 16, weight: prominent ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(prominent ? Color.white : theme.foreground)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background {
                    if prominent { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.primaryKey) }
                }
        }
        .buttonStyle(PanelCardStyle(theme: theme))
    }
}
