import SwiftUI
import SharedKit

/// État observable du clavier : la vue SwiftUI se redessine quand il change.
@MainActor
@Observable
final class KeyboardState {
    var settings = KeyboardSettings()
    var mode: KeyboardMode = .letters
    var shift: ShiftState = .off
    var device: DeviceKind = .phone
    var isLandscape = false
    var showsGlobeKey = false
    var hasFullAccess = false
    var keyboardAppearance: UIKeyboardAppearance = .default
    var interfaceStyle: UIUserInterfaceStyle = .unspecified

    /// Le fond moderne est fourni par iOS. Une fois la vue montée, son style
    /// prime sur une indication contradictoire ou tardive du champ de saisie.
    func colorScheme(fallback: ColorScheme) -> ColorScheme {
        if KeyMetrics.usesModernStyle, let style = ColorScheme(interfaceStyle) { return style }
        return switch keyboardAppearance {
        case .light: .light
        case .dark: .dark
        default: ColorScheme(interfaceStyle) ?? fallback
        }
    }
    var returnKey = ReturnKeyAppearance(nil)
    var isReturnKeyEnabled = true

    // Suggestions
    var language: Language = .french
    var suggestions: [Suggestion] = []
    var hasPendingAutocorrection = false
    /// Dictée Rambler prête à être insérée au retour depuis l'app compagnon.
    var pendingDictation: PendingDictation?

    /// Tracé du swipe en cours. Lu uniquement par SwipeTrailView, pour que
    /// seul le tracé se redessine à chaque mouvement du doigt.
    var swipeTrail: [CGPoint] = []

    // Retour visuel des touchers
    var pressedKeyIDs: Set<String> = []
    var previewKey: PlacedKey?
    var accentPopup: AccentPopup?

    // Emojis, presse-papiers, trackpad
    /// Contenu sous la barre du haut : touches, emojis ou presse-papiers.
    var panel: KeyboardPanel = .keys
    /// Barre d'outils (presse-papiers, emojis…) affichée à la place des suggestions.
    var showsToolbar = false
    // La touche emoji reste accessible même quand la barre principale est masquée.
    var emojiSearchQuery: String?
    var showsHeader: Bool { panel != .keys || emojiSearchQuery != nil || settings.showsMainBar }
    /// Trackpad (appui long sur espace) : les libellés des touches sont masqués.
    var isTrackpadActive = false

    var keyboardWidth: CGFloat = 0
    var expandedForSession = false
    var backgroundImage: UIImage?
    var hand: HandPosition {
        device == .phone && !isLandscape && !expandedForSession ? settings.hand : .center
    }

    var metrics: KeyMetrics {
        var result = KeyMetrics.standard(device: device, landscape: isLandscape, width: keyboardWidth)
        if !isLandscape {
            result.rowHeight *= CGFloat(settings.heightPercent) / 100
            if hand != .center { result.horizontalGap = 4 }
        }
        let gapScale = CGFloat(min(1.5, max(0.6, settings.keyGapScale)))
        result.horizontalGap *= gapScale
        result.verticalGap *= gapScale
        if !showsHeader {
            result.topBarHeight = KeyMetrics.usesModernStyle && !isLandscape ? 10 : 0
        }
        return result
    }

    var rows: [[KeySpec]] {
        LayoutProvider.rows(layout: settings.layout, mode: mode, device: device,
                            showsGlobeKey: showsGlobeKey, showsEmojiKey: settings.showsEmojiKey,
                            numberRow: settings.numberRow, periodKey: settings.showsPeriodKey)
    }

    /// Hauteur relative des rangées (rangée de chiffres plus basse).
    var rowWeights: [CGFloat] {
        LayoutProvider.rowWeights(rowCount: rows.count, numberRow: settings.numberRow, mode: mode)
    }

    /// Hauteur du clavier : identique sur toutes les pages, rangée de chiffres comprise.
    var keyboardHeight: CGFloat {
        metrics.totalHeight(rows: LayoutProvider.heightInRows(numberRow: settings.numberRow))
            + (panel == .code ? codeEditorHeight : 0)
    }

    /// Hauteur de l'éditeur du mode développeur, ajoutée au-dessus du clavier.
    var codeEditorHeight: CGFloat {
        if isLandscape { return 130 }
        return device == .pad ? 300 : 250
    }

    var isUppercase: Bool { mode == .letters && shift.isActive }

    /// Texte réellement inséré pour une touche, selon Maj.
    func text(for base: String) -> String { isUppercase ? base.uppercased() : base }

    /// N'écrit que si la valeur change : @Observable notifie même pour une valeur
    /// identique, ce qui provoquerait des redessins (voire une boucle de layout).
    func assign<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<KeyboardState, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
}

enum KeyboardPanel: Equatable {
    case keys, emoji, clipboard, snippets, ai, gif
    /// Mode développeur : éditeur de code au-dessus des touches (le clavier s'agrandit).
    case code
}

/// Libellé et style de la touche Retour, selon le champ de texte.
struct ReturnKeyAppearance: Equatable {
    let label: String
    let isPrimary: Bool

    init(_ type: UIReturnKeyType?) {
        switch type ?? .default {
        case .go: (label, isPrimary) = (tr("aller"), true)
        case .google, .yahoo, .search: (label, isPrimary) = (tr("rechercher"), true)
        case .join: (label, isPrimary) = (tr("rejoindre"), true)
        case .next: (label, isPrimary) = (tr("suivant"), false)
        case .route: (label, isPrimary) = (tr("itinéraire"), true)
        case .send: (label, isPrimary) = (tr("envoyer"), true)
        case .done: (label, isPrimary) = ("OK", true)
        case .emergencyCall: (label, isPrimary) = (tr("urgence"), true)
        case .continue: (label, isPrimary) = (tr("continuer"), true)
        default: (label, isPrimary) = (tr("retour"), false)
        }
    }

    /// Touche Retour ordinaire (pas « envoyer », « rechercher »…).
    var isDefault: Bool { label == tr("retour") }
}

/// Popup d'accents affichée par un appui long.
struct AccentPopup: Equatable {
    let keyID: String
    let anchor: CGRect
    let variants: [String]
    let cellSize: CGSize
    let originX: CGFloat
    private(set) var selectedIndex: Int

    init(key: PlacedKey, variants: [String], containerWidth: CGFloat) {
        keyID = key.id
        anchor = key.visualFrame
        self.variants = variants
        cellSize = CGSize(width: max(key.visualFrame.width, 30), height: min(key.visualFrame.height, 46))
        let width = cellSize.width * CGFloat(variants.count)
        // S'ouvre vers la droite, ou vers la gauche si ça dépasse.
        var x = key.visualFrame.minX
        if x + width > containerWidth - 2 { x = key.visualFrame.maxX - width }
        originX = min(max(x, 2), max(2, containerWidth - width - 2))
        selectedIndex = 0
        selectedIndex = index(forX: key.visualFrame.midX)
    }

    /// Cadre de la popup, juste au-dessus de la touche (déborde sur la barre du haut).
    var frame: CGRect {
        CGRect(x: originX, y: anchor.minY - cellSize.height - 2,
               width: cellSize.width * CGFloat(variants.count), height: cellSize.height)
    }

    var selected: String? { variants.indices.contains(selectedIndex) ? variants[selectedIndex] : nil }

    func index(forX x: CGFloat) -> Int {
        let raw = Int(((x - originX) / cellSize.width).rounded(.down))
        return min(max(raw, 0), variants.count - 1)
    }

    mutating func select(atX x: CGFloat) { selectedIndex = index(forX: x) }
}

extension AutocapitalizationMode {
    init(_ type: UITextAutocapitalizationType?) {
        switch type ?? .sentences {
        case .none: self = .none
        case .words: self = .words
        case .allCharacters: self = .allCharacters
        default: self = .sentences
        }
    }
}
