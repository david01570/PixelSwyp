import SwiftUI
import SharedKit

/// Vue racine : barre du haut + touches.
struct KeyboardRootView: View {
    let state: KeyboardState
    let coordinator: KeyTouchCoordinator
    let actions: KeyboardActionHandler
    let emoji: EmojiController
    let clipboard: ClipboardController
    let snippets: SnippetController
    let ai: AIController
    let gif: GIFController
    var code: CodeController? = nil
    var liveDictation: LiveDictationController? = nil
    let feedback: KeyFeedback
    let onSuggestion: (Suggestion) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let scheme = state.colorScheme(fallback: colorScheme)
        let theme = state.settings.resolvedTheme(dark: scheme == .dark, reduceTransparency: reduceTransparency)
        let metrics = state.metrics
        let modernPortrait = KeyMetrics.usesModernStyle && state.device == .phone && !state.isLandscape

        VStack(spacing: 0) {
            if state.panel == .code, let code {
                // Mode développeur : l'éditeur au-dessus, la barre Tab / Esc / {} à la place des suggestions.
                CodePanelView(code: code, feedback: feedback, theme: theme)
                    .frame(height: state.codeEditorHeight)
                DevBarView(code: code, feedback: feedback, theme: theme)
                    .padding(.horizontal, modernPortrait ? 6 : 0)
                    .frame(height: metrics.topBarHeight)
            } else if state.showsHeader {
                TopBarView(state: state, emoji: emoji, clipboard: clipboard, snippets: snippets, ai: ai, gif: gif, actions: actions,
                           feedback: feedback,
                           theme: theme, liveDictation: liveDictation, onSelect: onSuggestion)
                    .frame(height: metrics.topBarHeight)
            } else {
                Color.clear.frame(height: metrics.topBarHeight)
            }
            GeometryReader { proxy in
                ZStack {
                    Group {
                        switch state.panel {
                        case .keys, .code:
                            typingArea(size: proxy.size, theme: theme, metrics: metrics)
                        case .emoji:
                            EmojiPanelView(emoji: emoji, actions: actions, feedback: feedback, theme: theme, size: proxy.size)
                        case .clipboard:
                            ClipboardPanelView(state: state, clipboard: clipboard, actions: actions, feedback: feedback, theme: theme) { text in
                                ai.translateClipboard(text)
                            }
                        case .snippets:
                            SnippetPanelView(state: state, snippets: snippets, actions: actions, feedback: feedback, theme: theme)
                        case .ai:
                            AIPanelView(state: state, ai: ai, feedback: feedback, theme: theme)
                        case .gif:
                            GIFPanelView(state: state, gif: gif, actions: actions, feedback: feedback, theme: theme,
                                         size: proxy.size)
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: 5)))
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: state.panel)
            }
            Color.clear.frame(height: metrics.bottomPadding)
        }
        .background {
            // Sous tout le reste : sans elle, les zones transparentes du fond (haut et bas du
            // dégradé iOS 26) laissaient passer les touchers, et un bouton icône ne répondait
            // que si le doigt tombait sur le trait du symbole.
            TouchCatcher()
            if state.settings.useCustomBackgroundImage, let bgImage = state.backgroundImage {
                GeometryReader { proxy in
                    Image(uiImage: bgImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay((scheme == .dark ? Color.black : Color.white).opacity(state.settings.backgroundImageDim))
                }
                .allowsHitTesting(false)
            } else {
                KeyboardBackdrop(theme: theme, headerHeight: metrics.topBarHeight)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, scheme)
        .environment(\.locale, AppLanguage.locale(for: state.settings.menuLanguage))
        .id(state.settings.menuLanguage)   // les textes de `tr` ne sont pas suivis par SwiftUI
        .hidesScrollEdgeEffects()
    }

    private func typingArea(size: CGSize, theme: KeyboardTheme, metrics: KeyMetrics) -> some View {
        let inset = state.hand.inset(width: size.width)
        let width = size.width - inset
        return ZStack(alignment: .topLeading) {
            KeysLayer(state: state, coordinator: coordinator, canSubmit: actions.canSubmit, theme: theme, metrics: metrics,
                      size: CGSize(width: width, height: size.height))
                .offset(x: state.hand == .right ? inset : 0)
            if inset > 0 {
                Button {
                    feedback.selectionChanged()
                    state.expandedForSession = true
                } label: {
                    Image(systemName: state.hand == .left ? "chevron.right" : "chevron.left")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: inset, height: size.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Agrandir le clavier pour cette session")
                .offset(x: state.hand == .left ? width : 0)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

}

private extension View {
    /// iOS 26 floute les bords des zones défilantes (comme sous une barre de navigation) :
    /// dans le clavier, ça faisait une bande floue entre la barre du haut et les GIF / emojis.
    @ViewBuilder
    func hidesScrollEdgeEffects() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}

/// Touches, surface tactile et popups. Les popups débordent volontairement
/// vers le haut, sur la barre du haut, pour la rangée supérieure.
private struct KeysLayer: View {
    let state: KeyboardState
    let coordinator: KeyTouchCoordinator
    let canSubmit: Bool
    let theme: KeyboardTheme
    let metrics: KeyMetrics
    let size: CGSize

    var body: some View {
        let geometry = KeyboardGeometry(rows: state.rows, size: size, metrics: metrics, rowWeights: state.rowWeights)
        let shapeStyle = state.settings.keyShape
        let baseRadius = shapeStyle.cornerRadius(base: metrics.cornerRadius, isPhone: state.device == .phone)
        let cornerRadius = max(3, min(24, baseRadius + CGFloat(state.settings.keyCornerRadiusDelta)))
        let showNumberHints = state.settings.numberHintsEnabled && state.mode == .letters
        let showFlickHints = state.settings.punctuationFlickEnabled && state.mode == .letters

        ZStack(alignment: .topLeading) {
            ForEach(geometry.keys) { key in
                let hint: String? = {
                    guard case .character(let base) = key.kind else { return nil }
                    let parts = key.id.split(separator: "-")
                    let col = parts.count == 2 ? Int(parts[1]) : nil
                    return FrenchFlickMap.hint(
                        for: base,
                        row: key.row,
                        column: col,
                        numberRowVisible: state.settings.numberRow,
                        showNumberHints: showNumberHints,
                        showPunctuationHints: showFlickHints,
                        language: state.language
                    )
                }()
                KeyView(
                    // Trackpad actif : touches vierges, comme sur le clavier iOS.
                    label: state.isTrackpadActive ? .text("", size: 16) : state.label(for: key.kind),
                    style: state.style(for: key.kind),
                    isPressed: state.pressedKeyIDs.contains(key.id),
                    isEnabled: key.kind != .returnKey || canSubmit,
                    theme: theme,
                    cornerRadius: cornerRadius,
                    shapeStyle: shapeStyle,
                    bounceEnabled: state.settings.keyBounceEnabled,
                    rippleEnabled: state.settings.keyRippleEnabled,
                    hint: state.isTrackpadActive ? nil : hint
                )
                .frame(width: key.visualFrame.width, height: key.visualFrame.height)
                .position(x: key.visualFrame.midX, y: key.visualFrame.midY)
            }

            SwipeTrailView(state: state, color: theme.selection, glow: state.settings.swipeTrailGlow)

            KeyTouchSurface(geometry: geometry, coordinator: coordinator)

            if let preview = state.previewKey, case .character(let base) = preview.kind,
               metrics.topBarHeight + preview.visualFrame.minY >= 32 {
                KeyPreviewBubble(
                    key: preview,
                    text: state.text(for: base),
                    theme: theme,
                    containerWidth: size.width,
                    maxRise: metrics.topBarHeight + preview.visualFrame.minY - 1,
                    cornerRadius: cornerRadius
                )
            }

            if let popup = state.accentPopup {
                AccentPopupView(popup: popup, theme: theme, cornerRadius: cornerRadius)
                    .offset(y: popup.frame.minY < -metrics.topBarHeight ? popup.anchor.maxY + 2 - popup.frame.minY : 0)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Fond quasi transparent mais pas `.clear` : iOS ignore les touchers sur les pixels
/// totalement transparents d'une extension clavier (même procédé que `KeyboardTouchView`).
/// Les boutons posés dessus reçoivent ainsi les touchers sur toute leur zone.
private struct TouchCatcher: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isOpaque = false
        view.backgroundColor = UIColor(white: 0, alpha: 0.002)
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
