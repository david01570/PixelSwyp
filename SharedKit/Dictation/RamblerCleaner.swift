import Foundation

/// Mode de dictée vocale : nettoyage intelligent façon Rambler ou transcription exacte.
public enum DictationMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case rambler
    case verbatim

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rambler: tr("Rambler (intelligent)")
        case .verbatim: tr("Verbatim (exact)")
        }
    }

    public var shortTitle: String {
        switch self {
        case .rambler: tr("Rambler")
        case .verbatim: tr("Verbatim")
        }
    }

    public var summary: String {
        switch self {
        case .rambler: tr("Supprime les hésitations, corrige les reprises et ponctue automatiquement.")
        case .verbatim: tr("Garde exactement tes mots tels qu’ils sont prononcés.")
        }
    }
}

/// Nettoyage local, déterministe et hors ligne du texte français (dictée Rambler & typographie rapide).
public enum RamblerCleaner {
    /// Nettoie une transcription vocale selon le mode choisi.
    public static func clean(_ input: String, mode: DictationMode) -> String {
        let base = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "" }
        switch mode {
        case .verbatim:
            return base
        case .rambler:
            return processRambler(base)
        }
    }

    private static func processRambler(_ raw: String) -> String {
        var text = raw

        // 1. Ponctuation vocale française (du plus spécifique au plus court).
        let spokenPunctuation: [(pattern: String, replacement: String)] = [
            (#"\bpoints\s+de\s+suspension\b"#, "…"),
            (#"\bpoint\s+d['’]interrogation\b"#, "?"),
            (#"\bpoint\s+d['’]exclamation\b"#, "!"),
            (#"\bpoint[\s-]+virgule\b"#, ";"),
            (#"\bdeux\s+points\b"#, ":"),
            (#"\bnouveau\s+paragraphe\b"#, "\n\n"),
            (#"\bretour\s+(?:à|a)\s+la\s+ligne\b"#, "\n"),
            (#"\b(?:à|a)\s+la\s+ligne\b"#, "\n"),
            (#"\bouvrir\s+les\s+guillemets\b"#, "« "),
            (#"\bfermer\s+les\s+guillemets\b"#, " »"),
            (#"\bvirgule\b"#, ","),
            (#"\bpoint\b"#, "."),
        ]
        for rule in spokenPunctuation {
            text = replacing(text, pattern: rule.pattern, with: rule.replacement, options: [.caseInsensitive])
        }

        // 2. Auto-corrections parlées :
        //    - « on se voit mardi non plutôt mercredi » -> « on se voit mercredi »
        text = replacing(
            text,
            pattern: #"(?i)\b\p{L}+\s+(?:non\s+plutôt|enfin\s+plutôt)\s+"#,
            with: "",
            options: []
        )
        //    - « demain pardon je veux dire jeudi » / « ... rectification ... » -> garde la reprise.
        text = replacing(
            text,
            pattern: #"(?i)(?:^|(?<=[.!?\n]\s))[^.!?\n]{1,30}\b(?:pardon\s+je\s+veux\s+dire|rectification)\s+"#,
            with: "",
            options: []
        )

        // 3. Suppression des tics de langage et hésitations isolées.
        let fillers: [String] = [
            #"(?i)\benfin\s+bon\b[,\s]*"#,
            #"(?i)\btu\s+vois\b[,\s]*"#,
            #"(?i)\bvous\s+voyez\b[,\s]*"#,
            #"(?i)\b(?:euh+|hum+|hmm+|heu+|ben|bah)\b[,\s]*"#,
            #"(?i)(?:^|,\s*)\b(?:genre)\b\s*,"#,
        ]
        for pattern in fillers {
            text = replacing(text, pattern: pattern, with: " ", options: [])
        }

        // 4. Suppression des répétitions immédiates (« je je veux » -> « je veux », « de de » -> « de »).
        text = replacing(
            text,
            pattern: #"(?i)\b(\p{L}{1,12})\s+\1\b"#,
            with: "$1",
            options: []
        )
        // Seconde passe au cas où un mot a été répété trois fois.
        text = replacing(
            text,
            pattern: #"(?i)\b(\p{L}{1,12})\s+\1\b"#,
            with: "$1",
            options: []
        )

        // 5. Nettoyage typographique français complet + ponctuation finale.
        text = FrenchTypoFixer.fix(text, ensureFinalPeriod: true)
        return text
    }

    private static func replacing(
        _ input: String,
        pattern: String,
        with replacement: String,
        options: NSRegularExpression.Options
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: replacement)
    }
}

/// Correcteur typographique français 100 % local et instantané (hors ligne, sans clé API).
public enum FrenchTypoFixer {
    public static func fix(_ input: String, ensureFinalPeriod: Bool = false) -> String {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")

        // Espaces multiples (préserve les sauts de ligne).
        text = replace(text, pattern: #"[ \t\u{00A0}\u{202F}]{2,}"#, with: " ")
        // Supprimer les espaces en début/fin de ligne.
        text = replace(text, pattern: #"(?m)^[ \t]+|[ \t]+$"#, with: "")
        // Pas d'espace avant , . … ) ]
        text = replace(text, pattern: #"[ \t]+([,\.…\)\]])"#, with: "$1")
        // Pas d'espace juste après ( [
        text = replace(text, pattern: #"([\(\[])[ \t]+"#, with: "$1")
        // Espace fine insécable avant ? ! ; et insécable avant : (typographie française).
        text = replace(text, pattern: #"[ \t\u{00A0}\u{202F}]*([;!?])"#, with: "\u{202F}$1")
        text = replace(text, pattern: #"[ \t\u{00A0}\u{202F}]*(:)"#, with: "\u{00A0}$1")
        // Pas de doublon sur les virgules/points accidentels (hors points de suspension).
        text = replace(text, pattern: #",{2,}"#, with: ",")
        text = replace(text, pattern: #"(?<![\.])\.\.(?![\.])"#, with: ".")
        // Espace après ponctuation suivie immédiatement d'une lettre (évite de casser les URL/emails/nombres).
        text = replace(text, pattern: #"([,;\?!])(\p{L})"#, with: "$1 $2")
        text = replace(text, pattern: #"(?<!\d)\.(\p{Lu})"#, with: ". $1")
        // Espaces autour des guillemets français.
        text = replace(text, pattern: #"«[ \t]*"#, with: "«\u{00A0}")
        text = replace(text, pattern: #"[ \t]*»"#, with: "\u{00A0}»")
        // Pas plus de deux sauts de ligne consécutifs.
        text = replace(text, pattern: #"\n{3,}"#, with: "\n\n")
        // Apostrophe typographique dans les élisions françaises courantes.
        text = replace(text, pattern: #"(?i)\b(l|d|j|m|n|s|t|c|qu)'(?=\p{L})"#, with: "$1’")
        // Majuscule après début de texte, point, point d'interrogation, d'exclamation ou saut de ligne.
        text = capitalizeSentences(text)
        // Nettoyage des espaces devant les sauts de ligne ou virgules orphelines en début.
        text = replace(text, pattern: #"^[,;:\.\s\u{00A0}\u{202F}]+"#, with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if ensureFinalPeriod, let last = text.last, !".!?…\n»".contains(last) {
            text.append(".")
        }
        return text
    }

    private static func capitalizeSentences(_ input: String) -> String {
        var chars = Array(input)
        var capitalizeNext = true
        for index in chars.indices {
            let ch = chars[index]
            if ch == "." || ch == "!" || ch == "?" || ch == "\n" {
                capitalizeNext = true
                continue
            }
            if ch.isWhitespace || ch == "\u{00A0}" || ch == "\u{202F}" || ch == "«" || ch == "(" || ch == "[" {
                continue
            }
            if capitalizeNext, ch.isLetter {
                let upper = String(ch).uppercased()
                if let first = upper.first, upper.count == 1 {
                    chars[index] = first
                }
                capitalizeNext = false
            } else {
                capitalizeNext = false
            }
        }
        return String(chars)
    }

    private static func replace(_ input: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: replacement)
    }
}

/// Passage de texte dicté depuis l'app compagnon (micro) vers l'extension clavier via App Group.
public struct PendingDictation: Codable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let rawText: String
    public let mode: DictationMode
    public let createdAt: Date

    public init(id: UUID = UUID(), text: String, rawText: String, mode: DictationMode, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.rawText = rawText
        self.mode = mode
        self.createdAt = createdAt
    }

    public var isFresh: Bool {
        Date().timeIntervalSince(createdAt) < 60 * 15   // valable 15 minutes
    }
}

public struct PendingDictationStore {
    private static let key = "dictation.pending"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = AppGroup.userDefaults) {
        self.defaults = defaults
    }

    public func save(_ dictation: PendingDictation) {
        guard let data = try? JSONEncoder().encode(dictation) else { return }
        defaults.set(data, forKey: Self.key)
    }

    public func load() -> PendingDictation? {
        guard let data = defaults.data(forKey: Self.key),
              let item = try? JSONDecoder().decode(PendingDictation.self, from: data),
              item.isFresh else {
            return nil
        }
        return item
    }

    public func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
