import SwiftUI
import SharedKit

enum KeyLabel: Equatable {
    case text(String, size: CGFloat)
    case symbol(String)
    case emoji
    /// Petit texte dans le coin inférieur droit (langue sur la barre d'espace, style iOS 26).
    case corner(String)
}

enum KeyStyle {
    case character   // touche claire (lettres, espace, Maj active)
    case special     // touche foncée (Maj, ⌫, 123…)
    case primary     // Retour coloré (« envoyer », « rechercher »…)
}

/// Dessin d'une touche (aucune gestion du toucher ici : voir KeyTouchSurface).
struct KeyView: View {
    let label: KeyLabel
    let style: KeyStyle
    let isPressed: Bool
    let isEnabled: Bool
    let theme: KeyboardTheme
    let cornerRadius: CGFloat
    var shapeStyle: KeyShapeStyle = .expressive
    var bounceEnabled: Bool = true
    var rippleEnabled: Bool = true
    var hint: String? = nil

    @State private var rippleScale: CGFloat = 0.25
    @State private var rippleOpacity: Double = 0

    private var effectiveCornerRadius: CGFloat {
        if shapeStyle == .expressive && style == .primary {
            return max(12, min(28, 22))
        }
        return cornerRadius
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: effectiveCornerRadius, style: .continuous)
        shape
            .fill(fill)
            .overlay {
                if rippleEnabled && rippleOpacity > 0.01 {
                    Circle()
                        .fill((style == .primary ? theme.primaryForeground : theme.selection).opacity(rippleOpacity))
                        .scaleEffect(rippleScale)
                        .clipShape(shape)
                }
            }
            .shadow(color: shapeStyle == .borderless && !isPressed && style != .primary ? .clear : theme.shadow,
                    radius: shapeStyle == .expressive ? 0.5 : 0, x: 0, y: 1)
            .overlay {
                if let hint, style == .character {
                    Text(hint)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.secondaryText.opacity(0.75))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 2.5)
                        .padding(.trailing, 4)
                }
            }
            .overlay {
                content
                    .foregroundStyle(style == .primary ? theme.primaryForeground : theme.foreground)
                    .opacity(isEnabled ? 1 : 0.4)
            }
            .scaleEffect(bounceEnabled && isPressed ? 0.91 : 1.0)
            .animation(bounceEnabled ? .spring(response: 0.22, dampingFraction: 0.56) : nil, value: isPressed)
            .onChange(of: isPressed) { _, pressed in
                guard rippleEnabled else { return }
                if pressed {
                    rippleScale = 0.25
                    rippleOpacity = 0.24
                    withAnimation(.easeOut(duration: 0.28)) {
                        rippleScale = 1.65
                        rippleOpacity = 0
                    }
                }
            }
            .allowsHitTesting(false)
    }

    private var fill: Color {
        if shapeStyle == .borderless && !isPressed && style != .primary {
            return .clear
        }
        return switch (style, isPressed) {
        case (.character, false): theme.key
        case (.character, true): theme.keyPressed
        case (.special, false): theme.specialKey
        case (.special, true): theme.specialKeyPressed
        case (.primary, false): theme.primaryKey
        case (.primary, true): theme.primaryKey.opacity(0.75)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch label {
        case .text(let text, let size):
            Text(text)
                .font(.system(size: size, weight: style == .character ? .medium : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 2)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 19, weight: shapeStyle == .expressive ? .medium : .regular))
        case .emoji:
            // La variante inverse de ce symbole change de remplissage en mode sombre.
            Image(systemName: "face.smiling.inverse")
                .environment(\.colorScheme, .light)
                .font(.system(size: 19))
                .accessibilityLabel("Emojis")
        case .corner(let text):
            Text(text)
                .font(.system(size: 11, weight: .medium).width(.condensed))
                .foregroundStyle(theme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 7)
                .padding(.bottom, 4)
        }
    }
}

// MARK: - Libellés et styles

extension KeyboardState {
    func label(for kind: KeyKind) -> KeyLabel {
        switch kind {
        case .character(let base):
            .text(text(for: base), size: characterSize)
        case .shift:
            .symbol(shift == .capsLock ? "capslock.fill" : (shift == .on ? "shift.fill" : "shift"))
        case .delete:
            .symbol("delete.left")
        case .space:
            // iOS 26+ : barre d'espace vide, langue discrète dans le coin, comme le clavier Apple.
            KeyMetrics.usesModernStyle ? .corner(language.rawValue.uppercased()) : .text(language.displayName, size: 16)
        case .returnKey:
            KeyMetrics.usesModernStyle && returnKey.isDefault ? .symbol("return.left") : .text(returnKey.label, size: 16)
        case .modeSwitch(let target):
            .text(target == .letters ? "ABC" : (target == .symbols ? "#+=" : "123"), size: KeyMetrics.usesModernStyle ? 18 : 16)
        case .emoji:
            .emoji
        case .globe:
            .symbol("globe")
        case .dismiss:
            .symbol("keyboard.chevron.compact.down")
        }
    }

    private var characterSize: CGFloat {
        let bonus: CGFloat = settings.heightPercent >= 125 ? 2 : (settings.heightPercent >= 115 ? 1.5 : 0)
        guard device == .phone, mode == .letters else { return 23 + bonus }
        if !KeyMetrics.usesModernStyle { return 25 + bonus }
        return (isLandscape ? 23 : 25) + bonus
    }

    func style(for kind: KeyKind) -> KeyStyle {
        switch kind {
        case .character, .space: .character
        case .shift: shift.isActive ? .character : .special
        case .returnKey: returnKey.isPrimary ? .primary : .special
        default: .special
        }
    }
}
