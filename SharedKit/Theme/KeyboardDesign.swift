import SwiftUI

public enum HandPosition: String, CaseIterable, Sendable {
    case left, center, right
    public var title: String {
        switch self {
        case .left: tr("Gauche")
        case .center: tr("Centré")
        case .right: tr("Droite")
        }
    }

    public func inset(width: CGFloat) -> CGFloat {
        self == .center ? 0 : max(0, min(width - 276, (width * 0.17).rounded()))
    }
}

public enum KeyboardTool: String, CaseIterable, Sendable {
    case clipboard, emoji, snippets, ai, code, gif

    public var title: String {
        switch self {
        case .clipboard: tr("Presse-papiers")
        case .emoji: tr("Emojis")
        case .snippets: tr("Snippets")
        case .ai: tr("Actions IA")
        case .code: tr("Mode développeur")
        case .gif: "GIF"
        }
    }

    public var symbol: String {
        switch self {
        case .clipboard: "doc.on.clipboard"
        case .emoji: "face.smiling"
        case .snippets: "text.quote"
        case .ai: "sparkles"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .gif: "photo.on.rectangle"
        }
    }

    public static func ordered(_ ids: [String]) -> [Self] {
        var seen = Set<Self>()
        return (ids.compactMap(Self.init(rawValue:)) + allCases).filter { seen.insert($0).inserted }
    }
}

public enum KeyShapeStyle: String, CaseIterable, Sendable, Identifiable {
    case expressive, classic, borderless

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .expressive: tr("Material 3 Expressive")
        case .classic: tr("Classique")
        case .borderless: tr("Sans bordures")
        }
    }

    public var shortTitle: String {
        switch self {
        case .expressive: tr("Pixel M3")
        case .classic: tr("Classique")
        case .borderless: tr("Épuré")
        }
    }

    public func cornerRadius(base: CGFloat, isPhone: Bool) -> CGFloat {
        switch self {
        case .expressive: isPhone ? 12 : 14
        case .classic: base
        case .borderless: 10
        }
    }
}

public enum KeyboardPalette: String, CaseIterable, Sendable {
    case pixel, sage, terracotta, amoled, custom, system, iris, ocean, mint, rose, graphite
    public var title: String {
        switch self {
        case .pixel: tr("Pixel You")
        case .sage: tr("Sauge Pixel")
        case .terracotta: tr("Corail Pixel")
        case .amoled: tr("Noir OLED")
        case .custom: tr("Perso")
        case .system: tr("Système")
        case .iris: tr("Iris")
        case .ocean: tr("Océan")
        case .mint: tr("Menthe")
        case .rose: tr("Rose")
        case .graphite: tr("Graphite")
        }
    }
    public var color: Color {
        switch self {
        case .pixel: Color(red: 0.11, green: 0.45, blue: 0.91)       // Google Pixel M3 blue
        case .sage: Color(red: 0.24, green: 0.50, blue: 0.36)        // Pixel Sage green
        case .terracotta: Color(red: 0.80, green: 0.34, blue: 0.24)  // Material You Coral
        case .amoled: Color(red: 0.08, green: 0.08, blue: 0.10)      // Pure OLED dark
        case .custom: Color(red: 0.40, green: 0.31, blue: 0.64)      // Material You custom violet fallback
        case .system: .blue
        case .iris: Color(red: 0.40, green: 0.26, blue: 0.88)
        case .ocean: Color(red: 0, green: 0.38, blue: 0.75)
        case .mint: Color(red: 0, green: 0.46, blue: 0.38)
        case .rose: Color(red: 0.77, green: 0.17, blue: 0.38)
        case .graphite: Color(white: 0.31)
        }
    }

    public func theme(dark: Bool, reduceTransparency: Bool, intensity: Double) -> KeyboardTheme {
        var theme = KeyboardTheme.system(dark: dark, reduceTransparency: reduceTransparency)
        guard self != .system else { return theme }
        let strength = min(1, max(0, intensity))
        if self == .amoled {
            let accent = Color(red: 0.42, green: 0.65, blue: 1.0)
            if dark {
                theme.background = Color.black.opacity(reduceTransparency ? 1 : 0.85 + 0.15 * strength)
                theme.key = Color(red: 0.11, green: 0.11, blue: 0.13)
                theme.keyPressed = Color(red: 0.22, green: 0.24, blue: 0.29)
                theme.specialKey = Color(red: 0.06, green: 0.07, blue: 0.09)
                theme.specialKeyPressed = Color(red: 0.16, green: 0.18, blue: 0.23)
                theme.primaryKey = accent
                theme.primaryForeground = .black
                theme.selection = accent
                theme.popup = Color(red: 0.16, green: 0.17, blue: 0.20)
                theme.shadow = .clear
            } else {
                theme.background = Color(white: 0.94).opacity(reduceTransparency ? 1 : 0.88 + 0.12 * strength)
                theme.key = .white
                theme.keyPressed = Color(white: 0.86)
                theme.specialKey = Color(white: 0.86)
                theme.specialKeyPressed = Color(white: 0.78)
                theme.primaryKey = Color(red: 0.08, green: 0.08, blue: 0.10)
                theme.primaryForeground = .white
                theme.selection = Color(red: 0.11, green: 0.45, blue: 0.91)
                theme.popup = .white
                theme.shadow = Color.black.opacity(0.08)
            }
            return theme
        }
        let rgb = color.resolve(in: EnvironmentValues())
        func shade(_ white: Double, _ amount: Double) -> Color {
            func channel(_ component: Float) -> Double { Double(component) * (1 - amount) + white * amount }
            return Color(red: channel(rgb.red), green: channel(rgb.green), blue: channel(rgb.blue))
        }
        let isPixelFamily = self == .pixel || self == .sage || self == .terracotta || self == .custom
        let base = dark ? shade(0, isPixelFamily ? 0.80 : 0.72) : shade(1, isPixelFamily ? 0.86 : 0.78)
        theme.background = base.opacity(reduceTransparency ? 1 : (isPixelFamily ? 0.72 + 0.28 * strength : 0.25 + 0.75 * strength))
        theme.key = dark ? shade(0, (isPixelFamily ? 0.62 : 0.42) - strength * 0.16) : shade(1, 1 - strength * 0.05)
        theme.keyPressed = shade(1, dark ? 0.24 : 0.68)
        // Touches spéciales en conteneur tonal Material 3 (différenciation subtile façon Pixel/Gboard).
        theme.specialKey = isPixelFamily
            ? (dark ? shade(0, 0.70 - strength * 0.10) : shade(1, 0.78 - strength * 0.10))
            : theme.key
        theme.specialKeyPressed = isPixelFamily
            ? (dark ? shade(1, 0.18) : shade(1, 0.60))
            : theme.keyPressed
        theme.primaryKey = dark ? shade(1, isPixelFamily ? 0.22 : 0.14) : color
        theme.primaryForeground = dark && isPixelFamily ? Color(white: 0.08) : .white
        theme.selection = theme.primaryKey
        theme.popup = dark ? shade(0, isPixelFamily ? 0.50 : 0.42) : .white
        theme.shadow = dark ? .clear : Color.black.opacity(0.08)
        return theme
    }

    /// Construit un thème complet à partir de couleurs HEX choisies par l'utilisateur.
    public static func customTheme(accentHex: String, keyHex: String?, backgroundHex: String?,
                                   dark: Bool, reduceTransparency: Bool, intensity: Double) -> KeyboardTheme {
        var theme = KeyboardTheme.system(dark: dark, reduceTransparency: reduceTransparency)
        let strength = min(1, max(0, intensity))
        let accent = Color(hex: accentHex) ?? KeyboardPalette.pixel.color
        let accentRGB = accent.resolve(in: EnvironmentValues())
        func shade(_ rgb: Color.Resolved, _ white: Double, _ amount: Double) -> Color {
            func channel(_ component: Float) -> Double { Double(component) * (1 - amount) + white * amount }
            return Color(red: channel(rgb.red), green: channel(rgb.green), blue: channel(rgb.blue))
        }
        let customBg = backgroundHex.flatMap { Color(hex: $0) }
        let baseBg = customBg ?? (dark ? shade(accentRGB, 0, 0.80) : shade(accentRGB, 1, 0.86))
        theme.background = baseBg.opacity(reduceTransparency ? 1 : 0.72 + 0.28 * strength)

        if let customKey = keyHex.flatMap({ Color(hex: $0) }) {
            let keyRGB = customKey.resolve(in: EnvironmentValues())
            theme.key = customKey
            theme.keyPressed = dark ? shade(keyRGB, 1, 0.24) : shade(keyRGB, 0, 0.16)
            theme.specialKey = dark ? shade(keyRGB, 0, 0.22) : shade(keyRGB, 0, 0.10)
            theme.specialKeyPressed = dark ? shade(keyRGB, 1, 0.18) : shade(keyRGB, 0, 0.22)
            theme.popup = customKey
            theme.foreground = keyRGB.isLightColor ? .black : .white
        } else {
            theme.key = dark ? shade(accentRGB, 0, 0.62 - strength * 0.16) : shade(accentRGB, 1, 1 - strength * 0.05)
            theme.keyPressed = shade(accentRGB, 1, dark ? 0.24 : 0.68)
            theme.specialKey = dark ? shade(accentRGB, 0, 0.70 - strength * 0.10) : shade(accentRGB, 1, 0.78 - strength * 0.10)
            theme.specialKeyPressed = dark ? shade(accentRGB, 1, 0.18) : shade(accentRGB, 1, 0.60)
            theme.popup = dark ? shade(accentRGB, 0, 0.50) : .white
        }

        theme.primaryKey = accent
        theme.primaryForeground = accentRGB.isLightColor ? Color(white: 0.08) : .white
        theme.selection = accent
        theme.shadow = dark ? .clear : Color.black.opacity(0.08)
        return theme
    }
}

public extension Color {
    /// Initialise une couleur depuis une chaîne HEX (`#RRGGBB` ou `RRGGBB`).
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    /// Représentation `#RRGGBB` normalisée.
    func toHex() -> String {
        let resolved = resolve(in: EnvironmentValues())
        let r = Int(max(0, min(255, (resolved.red * 255).rounded())))
        let g = Int(max(0, min(255, (resolved.green * 255).rounded())))
        let b = Int(max(0, min(255, (resolved.blue * 255).rounded())))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

extension Color.Resolved {
    var isLightColor: Bool {
        (0.299 * Double(red) + 0.587 * Double(green) + 0.114 * Double(blue)) > 0.58
    }
}

/// iOS dessine le contour et la zone du globe en dehors de l’extension.
/// La teinte reste sous les touches et se fond dans le matériau système aux deux extrémités.
public struct KeyboardBackdrop: View {
    let color: Color
    let headerHeight: CGFloat

    public init(theme: KeyboardTheme, headerHeight: CGFloat) {
        color = theme.background
        self.headerHeight = headerHeight
    }

    public var body: some View {
        if !KeyMetrics.usesModernStyle {
            color
        } else {
            GeometryReader { proxy in
                let top = min(0.28, headerHeight / max(1, proxy.size.height))
                LinearGradient(stops: [
                    .init(color: color.opacity(0), location: 0),
                    .init(color: color.opacity(0), location: top * 0.75),
                    .init(color: color, location: top * 1.55),
                    .init(color: color, location: 0.76),
                    .init(color: color.opacity(0), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }
}
