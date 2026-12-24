import Foundation

public enum BarPosition: String, CaseIterable, Sendable {
    case left, right, hidden
    public var title: String {
        switch self {
        case .left: tr("Gauche")
        case .right: tr("Droite")
        case .hidden: tr("Masqué")
        }
    }
}

/// Réglages modifiables dans l'app et lus par le clavier.
public struct KeyboardSettings: Sendable, Equatable {
    public var palette: KeyboardPalette = .pixel
    public var intensity = 0.8
    public var customAccentHex = "#1C73E8"
    public var customKeyHex = ""
    public var customBackgroundHex = ""
    public var useCustomBackgroundImage = false
    public var backgroundImageDim = 0.45
    public var keyGapScale = 0.82
    public var keyCornerRadiusDelta = 0.0
    public var keyShape: KeyShapeStyle = .expressive
    public var keyBounceEnabled = true
    public var keyRippleEnabled = true
    public var punctuationFlickEnabled = true
    public var autoFrenchAccents = true
    public var numberHintsEnabled = true
    public var swipeTrailGlow = true
    public var backspaceSwipeDelete = true
    public var showsDictationButton = true
    public var dictationMode: DictationMode = .rambler
    public var autoInsertDictation = true
    public var liveInlineDictation = true
    public var aiRamblerPolish = false
    public var hand: HandPosition = .center
    public var heightPercent = 110
    public var tools = KeyboardTool.allCases
    public var barEnabled = true
    public var toolsPosition: BarPosition = .left
    public var aiPosition: BarPosition = .right
    public var hiddenTools: Set<KeyboardTool> = []
    public var visibleTools: [KeyboardTool] { tools.filter { !hiddenTools.contains($0) } }
    public var toolsButton: BarPosition { visibleTools.isEmpty ? .hidden : toolsPosition }
    public var showsMainBar: Bool {
        barEnabled && (predictionsEnabled || toolsButton != .hidden || aiPosition != .hidden || showsDictationButton)
    }
    public var layout: KeyboardLayoutType = .azerty
    /// Langues de frappe actives, au moins une. Par défaut : Français uniquement (AZERTY).
    public var languages: [Language] = [.french]
    /// Langue des menus de l'app et du clavier ; nil : celle de l'iPhone.
    public var menuLanguage: Language?
    public var showsEmojiKey = true
    /// Rangée de chiffres 1–0 au-dessus des lettres (activée par défaut façon Gboard/Pixel).
    public var numberRow = true
    /// Touche « . » à droite de la barre d'espace (page des lettres, iPhone).
    public var showsPeriodKey = true
    public var hapticsEnabled = true
    public var soundEnabled = false
    public var autoCapitalization = true
    public var doubleSpacePeriod = true
    public var keyPreviewEnabled = true
    public var predictionsEnabled = true
    public var grammarEnabled = true
    public var autocorrectionEnabled = true
    /// Apprentissage des mots tapés (stocké sur l'appareil uniquement).
    public var learningEnabled = true
    /// Écriture gestuelle : glisser d'une lettre à l'autre.
    public var swipeEnabled = true
    /// Historique du presse-papiers (Accès complet requis).
    public var clipboardHistoryEnabled = true
    public var clipboardImages = false
    public var clipboardClean = true
    /// Effacement automatique des éléments non épinglés (jours, 0 = jamais).
    public var clipboardRetentionDays = 7
    /// Ignorer codes, cartes bancaires, IBAN et mots de passe probables.
    public var clipboardExcludesSensitive = true
    /// Expansion automatique des raccourcis de snippets (« ;adr »).
    public var snippetExpansionEnabled = true
    /// Actions IA : fournisseur utilisé par ✨ (les clés sont dans le Keychain, pas ici).
    public var imageProvider: ImageProvider = .openAI
    public var aiProvider: AIProvider = .apple
    public var savedActions: [SavedAIAction] = []
    public var aiInstructions: [String: String] = [:]
    /// Modèle choisi par fournisseur, avec repli sur le modèle par défaut.
    public var aiModels: [String: String] = [:]

    public func aiModel(for provider: AIProvider) -> String {
        aiModels[provider.rawValue] ?? provider.defaultModel
    }

    public func resolvedTheme(dark: Bool, reduceTransparency: Bool) -> KeyboardTheme {
        if palette == .custom {
            return KeyboardPalette.customTheme(
                accentHex: customAccentHex,
                keyHex: customKeyHex.isEmpty ? nil : customKeyHex,
                backgroundHex: customBackgroundHex.isEmpty ? nil : customBackgroundHex,
                dark: dark,
                reduceTransparency: reduceTransparency,
                intensity: intensity
            )
        }
        return palette.theme(dark: dark, reduceTransparency: reduceTransparency, intensity: intensity)
    }

    public init() {}

    /// Active ou désactive une langue, sans jamais vider la liste ni changer l'ordre des autres.
    public mutating func setLanguage(_ language: Language, active: Bool) {
        if active, !languages.contains(language) {
            languages.append(language)
        } else if !active, languages.count > 1 {
            languages.removeAll { $0 == language }
        }
    }
}

/// Lecture et écriture des réglages dans les UserDefaults de l'App Group.
/// Une clé par réglage : ajouter un réglage plus tard ne casse pas les anciens.
public struct SettingsStore {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = AppGroup.userDefaults) {
        self.defaults = defaults
    }

    static let savedActionsKey = "settings.savedActions"

    private enum Key {
        static let palette = "settings.palette"
        static let intensity = "settings.intensity"
        static let customAccentHex = "settings.customAccentHex"
        static let customKeyHex = "settings.customKeyHex"
        static let customBackgroundHex = "settings.customBackgroundHex"
        static let useCustomBackgroundImage = "settings.useCustomBackgroundImage"
        static let backgroundImageDim = "settings.backgroundImageDim"
        static let keyGapScale = "settings.keyGapScale"
        static let keyCornerRadiusDelta = "settings.keyCornerRadiusDelta"
        static let keyShape = "settings.keyShape"
        static let keyBounce = "settings.keyBounceEnabled"
        static let keyRipple = "settings.keyRippleEnabled"
        static let punctuationFlick = "settings.punctuationFlickEnabled"
        static let autoFrenchAccents = "settings.autoFrenchAccents"
        static let numberHints = "settings.numberHintsEnabled"
        static let swipeTrailGlow = "settings.swipeTrailGlow"
        static let backspaceSwipeDelete = "settings.backspaceSwipeDelete"
        static let showsDictationButton = "settings.showsDictationButton"
        static let dictationMode = "settings.dictationMode"
        static let autoInsertDictation = "settings.autoInsertDictation"
        static let liveInlineDictation = "settings.liveInlineDictation"
        static let aiRamblerPolish = "settings.aiRamblerPolish"
        static let hand = "settings.hand"
        static let height = "settings.heightPercent"
        static let barEnabled = "settings.barEnabled"
        static let toolsPosition = "settings.toolsPosition"
        static let aiPosition = "settings.aiPosition"
        static let hiddenTools = "settings.hiddenTools"
        static let tools = "settings.tools"
        static let layout = "settings.layout"
        static let languages = "settings.languages"
        static let menuLanguage = "settings.menuLanguage"
        static let showsEmojiKey = "settings.showsEmojiKey"
        static let numberRow = "settings.numberRow"
        static let periodKey = "settings.periodKey"
        static let haptics = "settings.haptics"
        static let sound = "settings.sound"
        static let autoCapitalization = "settings.autoCapitalization"
        static let doubleSpacePeriod = "settings.doubleSpacePeriod"
        static let keyPreview = "settings.keyPreview"
        static let predictions = "settings.predictions"
        static let grammar = "settings.grammar"
        static let autocorrection = "settings.autocorrection"
        static let learning = "settings.learning"
        static let swipe = "settings.swipe"
        static let clipboardImages = "settings.clipboardImages"
        static let clipboardClean = "settings.clipboardClean"
        static let clipboardHistory = "settings.clipboardHistory"
        static let clipboardRetention = "settings.clipboardRetentionDays"
        static let clipboardSensitive = "settings.clipboardExcludesSensitive"
        static let snippetExpansion = "settings.snippetExpansion"
        static let imageProvider = "settings.imageProvider"
        static let aiProvider = "settings.aiProvider"
        static let aiInstructions = "settings.aiInstructions"
        static let aiModels = "settings.aiModels"
    }

    /// Un ancien choix sans clé ne doit jamais bloquer les actions locales.
    public func loadForUse(hasKey: (AIProvider) -> Bool = { APIKeyStore(provider: $0).hasKey }) -> KeyboardSettings {
        var settings = load()
        if settings.aiProvider.requiresKey && !hasKey(settings.aiProvider) {
            settings.aiProvider = .apple
        }
        return settings
    }

    public func load() -> KeyboardSettings {
        var settings = KeyboardSettings()
        settings.palette = KeyboardPalette(rawValue: defaults.string(forKey: Key.palette) ?? "") ?? .pixel
        settings.hand = HandPosition(rawValue: defaults.string(forKey: Key.hand) ?? "") ?? .center
        settings.heightPercent = min(130, max(90, defaults.object(forKey: Key.height) as? Int ?? 110))
        settings.intensity = min(1, max(0, defaults.object(forKey: Key.intensity) as? Double ?? 0.8))
        settings.customAccentHex = defaults.string(forKey: Key.customAccentHex) ?? settings.customAccentHex
        settings.customKeyHex = defaults.string(forKey: Key.customKeyHex) ?? settings.customKeyHex
        settings.customBackgroundHex = defaults.string(forKey: Key.customBackgroundHex) ?? settings.customBackgroundHex
        settings.useCustomBackgroundImage = bool(Key.useCustomBackgroundImage, default: settings.useCustomBackgroundImage)
        settings.backgroundImageDim = min(0.85, max(0, defaults.object(forKey: Key.backgroundImageDim) as? Double ?? settings.backgroundImageDim))
        settings.keyGapScale = min(1.5, max(0.6, defaults.object(forKey: Key.keyGapScale) as? Double ?? settings.keyGapScale))
        settings.keyCornerRadiusDelta = min(6, max(-4, defaults.object(forKey: Key.keyCornerRadiusDelta) as? Double ?? settings.keyCornerRadiusDelta))
        settings.keyShape = KeyShapeStyle(rawValue: defaults.string(forKey: Key.keyShape) ?? "") ?? .expressive
        settings.keyBounceEnabled = bool(Key.keyBounce, default: settings.keyBounceEnabled)
        settings.keyRippleEnabled = bool(Key.keyRipple, default: settings.keyRippleEnabled)
        settings.punctuationFlickEnabled = bool(Key.punctuationFlick, default: settings.punctuationFlickEnabled)
        settings.autoFrenchAccents = bool(Key.autoFrenchAccents, default: settings.autoFrenchAccents)
        settings.numberHintsEnabled = bool(Key.numberHints, default: settings.numberHintsEnabled)
        settings.swipeTrailGlow = bool(Key.swipeTrailGlow, default: settings.swipeTrailGlow)
        settings.backspaceSwipeDelete = bool(Key.backspaceSwipeDelete, default: settings.backspaceSwipeDelete)
        settings.showsDictationButton = bool(Key.showsDictationButton, default: settings.showsDictationButton)
        settings.dictationMode = DictationMode(rawValue: defaults.string(forKey: Key.dictationMode) ?? "") ?? .rambler
        settings.autoInsertDictation = bool(Key.autoInsertDictation, default: settings.autoInsertDictation)
        settings.liveInlineDictation = bool(Key.liveInlineDictation, default: settings.liveInlineDictation)
        settings.aiRamblerPolish = bool(Key.aiRamblerPolish, default: settings.aiRamblerPolish)
        settings.barEnabled = bool(Key.barEnabled, default: true)
        settings.toolsPosition = BarPosition(rawValue: defaults.string(forKey: Key.toolsPosition) ?? "") ?? .left
        settings.aiPosition = BarPosition(rawValue: defaults.string(forKey: Key.aiPosition) ?? "") ?? .right
        settings.hiddenTools = Set((defaults.stringArray(forKey: Key.hiddenTools) ?? []).compactMap(KeyboardTool.init(rawValue:)))
        settings.tools = KeyboardTool.ordered(defaults.stringArray(forKey: Key.tools) ?? [])
        if let raw = defaults.string(forKey: Key.layout), let layout = KeyboardLayoutType(rawValue: raw) {
            settings.layout = layout
        }
        let languages = (defaults.stringArray(forKey: Key.languages) ?? []).compactMap(Language.init(rawValue:))
        if !languages.isEmpty { settings.languages = languages }
        settings.menuLanguage = defaults.string(forKey: Key.menuLanguage).flatMap(Language.init(rawValue:))
        settings.showsEmojiKey = bool(Key.showsEmojiKey, default: settings.showsEmojiKey)
        settings.numberRow = bool(Key.numberRow, default: settings.numberRow)
        settings.showsPeriodKey = bool(Key.periodKey, default: settings.showsPeriodKey)
        settings.hapticsEnabled = bool(Key.haptics, default: settings.hapticsEnabled)
        settings.soundEnabled = bool(Key.sound, default: settings.soundEnabled)
        settings.autoCapitalization = bool(Key.autoCapitalization, default: settings.autoCapitalization)
        settings.doubleSpacePeriod = bool(Key.doubleSpacePeriod, default: settings.doubleSpacePeriod)
        settings.keyPreviewEnabled = bool(Key.keyPreview, default: settings.keyPreviewEnabled)
        settings.predictionsEnabled = bool(Key.predictions, default: settings.predictionsEnabled)
        settings.grammarEnabled = bool(Key.grammar, default: settings.grammarEnabled)
        settings.autocorrectionEnabled = bool(Key.autocorrection, default: settings.autocorrectionEnabled)
        settings.learningEnabled = bool(Key.learning, default: settings.learningEnabled)
        settings.swipeEnabled = bool(Key.swipe, default: settings.swipeEnabled)
        settings.clipboardImages = bool(Key.clipboardImages, default: settings.clipboardImages)
        settings.clipboardClean = bool(Key.clipboardClean, default: settings.clipboardClean)
        settings.clipboardHistoryEnabled = bool(Key.clipboardHistory, default: settings.clipboardHistoryEnabled)
        settings.clipboardRetentionDays = defaults.object(forKey: Key.clipboardRetention) as? Int ?? settings.clipboardRetentionDays
        settings.clipboardExcludesSensitive = bool(Key.clipboardSensitive, default: settings.clipboardExcludesSensitive)
        settings.snippetExpansionEnabled = bool(Key.snippetExpansion, default: settings.snippetExpansionEnabled)
        if let raw = defaults.string(forKey: Key.aiProvider), let provider = AIProvider(rawValue: raw) {
            settings.aiProvider = provider
        }
        settings.imageProvider = ImageProvider(rawValue: defaults.string(forKey: Key.imageProvider) ?? "") ?? .openAI
        var seen = Set<UUID>()
        for row in defaults.array(forKey: Self.savedActionsKey) ?? [] {
            guard let item = row as? [String: String], let raw = item["id"], let id = UUID(uuidString: raw),
                  let action = SavedAIAction(id: id, title: item["title"] ?? "", instruction: item["instruction"] ?? ""),
                  seen.insert(id).inserted else { continue }
            settings.savedActions.append(action)
        }
        settings.aiInstructions = defaults.dictionary(forKey: Key.aiInstructions) as? [String: String] ?? [:]
        settings.aiModels = defaults.dictionary(forKey: Key.aiModels) as? [String: String] ?? [:]
        return settings
    }

    public func save(_ settings: KeyboardSettings) {
        defaults.set(settings.palette.rawValue, forKey: Key.palette)
        defaults.set(settings.hand.rawValue, forKey: Key.hand)
        defaults.set(settings.heightPercent, forKey: Key.height)
        defaults.set(settings.intensity, forKey: Key.intensity)
        defaults.set(settings.customAccentHex, forKey: Key.customAccentHex)
        defaults.set(settings.customKeyHex, forKey: Key.customKeyHex)
        defaults.set(settings.customBackgroundHex, forKey: Key.customBackgroundHex)
        defaults.set(settings.useCustomBackgroundImage, forKey: Key.useCustomBackgroundImage)
        defaults.set(settings.backgroundImageDim, forKey: Key.backgroundImageDim)
        defaults.set(settings.keyGapScale, forKey: Key.keyGapScale)
        defaults.set(settings.keyCornerRadiusDelta, forKey: Key.keyCornerRadiusDelta)
        defaults.set(settings.keyShape.rawValue, forKey: Key.keyShape)
        defaults.set(settings.keyBounceEnabled, forKey: Key.keyBounce)
        defaults.set(settings.keyRippleEnabled, forKey: Key.keyRipple)
        defaults.set(settings.punctuationFlickEnabled, forKey: Key.punctuationFlick)
        defaults.set(settings.autoFrenchAccents, forKey: Key.autoFrenchAccents)
        defaults.set(settings.numberHintsEnabled, forKey: Key.numberHints)
        defaults.set(settings.swipeTrailGlow, forKey: Key.swipeTrailGlow)
        defaults.set(settings.backspaceSwipeDelete, forKey: Key.backspaceSwipeDelete)
        defaults.set(settings.showsDictationButton, forKey: Key.showsDictationButton)
        defaults.set(settings.dictationMode.rawValue, forKey: Key.dictationMode)
        defaults.set(settings.autoInsertDictation, forKey: Key.autoInsertDictation)
        defaults.set(settings.liveInlineDictation, forKey: Key.liveInlineDictation)
        defaults.set(settings.aiRamblerPolish, forKey: Key.aiRamblerPolish)
        defaults.set(settings.barEnabled, forKey: Key.barEnabled)
        defaults.set(settings.toolsPosition.rawValue, forKey: Key.toolsPosition)
        defaults.set(settings.aiPosition.rawValue, forKey: Key.aiPosition)
        defaults.set(settings.hiddenTools.map(\.rawValue).sorted(), forKey: Key.hiddenTools)
        defaults.set(settings.tools.map(\.rawValue), forKey: Key.tools)
        defaults.set(settings.layout.rawValue, forKey: Key.layout)
        defaults.set(settings.languages.map(\.rawValue), forKey: Key.languages)
        defaults.set(settings.menuLanguage?.rawValue ?? "auto", forKey: Key.menuLanguage)
        defaults.set(settings.showsEmojiKey, forKey: Key.showsEmojiKey)
        defaults.set(settings.numberRow, forKey: Key.numberRow)
        defaults.set(settings.showsPeriodKey, forKey: Key.periodKey)
        defaults.set(settings.hapticsEnabled, forKey: Key.haptics)
        defaults.set(settings.soundEnabled, forKey: Key.sound)
        defaults.set(settings.autoCapitalization, forKey: Key.autoCapitalization)
        defaults.set(settings.doubleSpacePeriod, forKey: Key.doubleSpacePeriod)
        defaults.set(settings.keyPreviewEnabled, forKey: Key.keyPreview)
        defaults.set(settings.predictionsEnabled, forKey: Key.predictions)
        defaults.set(settings.grammarEnabled, forKey: Key.grammar)
        defaults.set(settings.autocorrectionEnabled, forKey: Key.autocorrection)
        defaults.set(settings.learningEnabled, forKey: Key.learning)
        defaults.set(settings.swipeEnabled, forKey: Key.swipe)
        defaults.set(settings.clipboardImages, forKey: Key.clipboardImages)
        defaults.set(settings.clipboardClean, forKey: Key.clipboardClean)
        defaults.set(settings.clipboardHistoryEnabled, forKey: Key.clipboardHistory)
        defaults.set(settings.clipboardRetentionDays, forKey: Key.clipboardRetention)
        defaults.set(settings.clipboardExcludesSensitive, forKey: Key.clipboardSensitive)
        defaults.set(settings.snippetExpansionEnabled, forKey: Key.snippetExpansion)
        defaults.set(settings.imageProvider.rawValue, forKey: Key.imageProvider)
        defaults.set(settings.aiProvider.rawValue, forKey: Key.aiProvider)
        defaults.set(settings.savedActions.map {
            ["id": $0.id.uuidString, "title": $0.title, "instruction": $0.instruction]
        }, forKey: Self.savedActionsKey)
        defaults.set(settings.aiInstructions, forKey: Key.aiInstructions)
        defaults.set(settings.aiModels, forKey: Key.aiModels)
    }

    private func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }
}
