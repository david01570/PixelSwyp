import Foundation

/// Commande d'édition vocale du brouillon (idée « in-draft voice edit » de
/// PixelBoard/Gboard, réimplémentée pour PixelSwyp) : une dictée entière qui
/// correspond à une commande corrige le texte déjà dans le champ au lieu d'être
/// insérée. Exemples : « efface ça », « efface le dernier mot »,
/// « remplace mardi par mercredi », « à la ligne », « nouveau paragraphe ».
///
/// Logique pure (sans UIKit) pour être testée unitairement. Volontairement
/// prudente : seule une dictée qui est **entièrement** une commande est
/// interprétée, pour ne jamais manger une phrase normale qui contiendrait
/// « efface » au milieu.
public enum VoiceEditCommand: Equatable, Sendable {
    case deleteLastSentence
    case deleteLastWord
    case deleteLastTwoWords
    case deleteAll
    case undo
    case capitalizeLastWord
    case wrapInQuotes
    case appendPunctuation(String)
    case newLine
    case newParagraph
    case replace(from: String, to: String)

    /// Modification à appliquer au champ : effacer `deleteCount` caractères
    /// avant le curseur, puis insérer `insert`. `removed` est le texte effacé,
    /// pour alimenter la pile d'annulation.
    public struct Edit: Equatable, Sendable {
        public let deleteCount: Int
        public let insert: String
        public let removed: String
    }

    /// Phrases reconnues, sous forme normalisée (minuscules, sans accents ni
    /// ponctuation finale). Plusieurs formulations par commande, car la
    /// reconnaissance vocale varie.
    private static let phrases: [(String, VoiceEditCommand)] = [
        ("efface ca", .deleteLastSentence),
        ("supprime ca", .deleteLastSentence),
        ("enleve ca", .deleteLastSentence),
        ("efface la derniere phrase", .deleteLastSentence),
        ("supprime la derniere phrase", .deleteLastSentence),
        ("enleve la derniere phrase", .deleteLastSentence),
        ("efface cette phrase", .deleteLastSentence),
        ("efface la phrase", .deleteLastSentence),
        ("efface les deux derniers mots", .deleteLastTwoWords),
        ("supprime les deux derniers mots", .deleteLastTwoWords),
        ("efface le dernier mot", .deleteLastWord),
        ("supprime le dernier mot", .deleteLastWord),
        ("enleve le dernier mot", .deleteLastWord),
        ("efface tout", .deleteAll),
        ("supprime tout", .deleteAll),
        ("tout effacer", .deleteAll),
        ("annule ca", .undo),
        ("annuler", .undo),
        ("annule", .undo),
        ("defais ca", .undo),
        ("reviens en arriere", .undo),
        ("annule la derniere action", .undo),
        ("mets une majuscule", .capitalizeLastWord),
        ("mets en majuscule", .capitalizeLastWord),
        ("majuscule", .capitalizeLastWord),
        ("mets entre guillemets", .wrapInQuotes),
        ("entre guillemets", .wrapInQuotes),
        ("point d'interrogation", .appendPunctuation("\u{202F}?")),
        ("point d'exclamation", .appendPunctuation("\u{202F}!")),
        ("point virgule", .appendPunctuation("\u{202F};")),
        ("points de suspension", .appendPunctuation("…")),
        ("point final", .appendPunctuation(".")),
        ("point", .appendPunctuation(".")),
        ("a la ligne", .newLine),
        ("nouvelle ligne", .newLine),
        ("retour a la ligne", .newLine),
        ("saut de ligne", .newLine),
        ("nouveau paragraphe", .newParagraph),
        ("paragraphe suivant", .newParagraph),
    ]

    /// Interprète une dictée complète comme commande, ou `nil` si c'est du texte.
    public static func parse(_ dictated: String) -> VoiceEditCommand? {
        let normalized = normalize(dictated)
        guard !normalized.isEmpty else { return nil }
        if let match = phrases.first(where: { $0.0 == normalized }) {
            return match.1
        }
        // « remplace X par Y » : on garde X et Y tels que dictés (casse et
        // accents), seule la détection se fait sur la forme normalisée.
        let words = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?…"))
            .split(separator: " ").map(String.init)
        guard words.count >= 4,
              ["remplace", "remplacer"].contains(normalize(words[0])),
              let separator = words.indices.dropFirst().first(where: { normalize(words[$0]) == "par" }),
              separator > 1, separator < words.count - 1 else { return nil }
        let from = words[1..<separator].joined(separator: " ")
        let to = words[(separator + 1)...].joined(separator: " ")
        guard !from.isEmpty, !to.isEmpty else { return nil }
        return .replace(from: from, to: to)
    }

    /// Vrai si la transcription partielle peut encore devenir une commande :
    /// on ne l'écrit pas dans le champ tant que le doute existe, pour éviter
    /// de voir « Efface ça » apparaître puis disparaître. Si la phrase
    /// continue autrement (« efface ça de la liste »), le texte complet est
    /// ensuite inséré normalement.
    public static func couldBeCommand(_ partial: String) -> Bool {
        let normalized = normalize(partial)
        guard !normalized.isEmpty else { return false }
        if phrases.contains(where: { $0.0.hasPrefix(normalized) }) { return true }
        // « remplace … » en cours de dictée.
        return "remplace".hasPrefix(normalized) || normalized.hasPrefix("remplace ")
            || "remplacer".hasPrefix(normalized) || normalized.hasPrefix("remplacer ")
    }

    /// Calcule la modification à appliquer au texte `before` situé avant le
    /// curseur. `nil` si la commande ne peut rien faire (champ vide, mot à
    /// remplacer introuvable…) : dans ce cas on ne touche pas au champ.
    public func edit(before: String) -> Edit? {
        let chars = Array(before)
        switch self {
        case .undo:
            return nil

        case .deleteAll:
            guard !chars.isEmpty else { return nil }
            return Edit(deleteCount: chars.count, insert: "", removed: before)

        case .deleteLastWord:
            return Self.deleteWords(chars, count: 1)

        case .deleteLastTwoWords:
            return Self.deleteWords(chars, count: 2)

        case .capitalizeLastWord:
            var end = chars.count
            while end > 0, chars[end - 1].isWhitespace { end -= 1 }
            guard end > 0 else { return nil }
            var start = end
            while start > 0, !chars[start - 1].isWhitespace { start -= 1 }
            let word = String(chars[start..<end])
            let suffix = String(chars[end...])
            let capitalized = word.prefix(1).uppercased() + word.dropFirst()
            guard capitalized != word else { return nil }
            return Edit(deleteCount: chars.count - start, insert: capitalized + suffix,
                        removed: String(chars[start...]))

        case .wrapInQuotes:
            var end = chars.count
            while end > 0, chars[end - 1].isWhitespace { end -= 1 }
            guard end > 0 else { return nil }
            var start = 0
            var index = end
            while index > 0 {
                let ch = chars[index - 1]
                if ".!?…".contains(ch) || ch.isNewline {
                    start = index
                    break
                }
                index -= 1
            }
            while start < end, chars[start].isWhitespace { start += 1 }
            guard start < end else { return nil }
            let sentence = String(chars[start..<end])
            let suffix = String(chars[end...])
            return Edit(deleteCount: chars.count - start,
                        insert: "«\u{00A0}" + sentence + "\u{00A0}»" + suffix,
                        removed: String(chars[start...]))

        case .appendPunctuation(let symbol):
            var end = chars.count
            while end > 0, chars[end - 1] == " " || chars[end - 1] == "\t" { end -= 1 }
            guard end > 0 else { return nil }
            return Edit(deleteCount: chars.count - end, insert: symbol, removed: String(chars[end...]))

        case .deleteLastSentence:
            var end = chars.count
            while end > 0, chars[end - 1].isWhitespace { end -= 1 }
            guard end > 0 else { return nil }
            // Cherche la fin de la phrase précédente, en ignorant la
            // ponctuation finale de la phrase à effacer.
            var probe = end
            while probe > 0, ".!?…".contains(chars[probe - 1]) { probe -= 1 }
            var start = 0
            var index = probe
            while index > 0 {
                let ch = chars[index - 1]
                if ".!?…".contains(ch) || ch.isNewline {
                    start = index
                    break
                }
                index -= 1
            }
            // Ne laisse pas d'espace orphelin en fin de champ.
            while start > 0, start < end, chars[start] == " " { start += 1 }
            if start > 0, chars[start - 1] == " " || chars[start - 1].isNewline { start -= 1 }
            return Edit(deleteCount: chars.count - start, insert: "",
                        removed: String(chars[start...]))

        case .newLine, .newParagraph:
            var end = chars.count
            while end > 0, chars[end - 1] == " " || chars[end - 1] == "\t" { end -= 1 }
            let breaks = self == .newLine ? "\n" : "\n\n"
            return Edit(deleteCount: chars.count - end, insert: breaks,
                        removed: String(chars[end...]))

        case .replace(let from, let to):
            // Dernière occurrence, insensible à la casse et aux accents,
            // cherchée dans une fenêtre raisonnable avant le curseur.
            let window = String(chars.suffix(2000))
            guard let range = window.range(of: from,
                                           options: [.caseInsensitive, .diacriticInsensitive, .backwards])
            else { return nil }
            let matched = String(window[range])
            let suffix = String(window[range.upperBound...])
            var replacement = to
            if matched.first?.isUppercase == true, replacement.first?.isLowercase == true {
                replacement = replacement.prefix(1).uppercased() + replacement.dropFirst()
            }
            let deleteCount = window.distance(from: range.lowerBound, to: window.endIndex)
            return Edit(deleteCount: deleteCount, insert: replacement + suffix,
                        removed: matched + suffix)
        }
    }

    private static func deleteWords(_ chars: [Character], count: Int) -> Edit? {
        var cursor = chars.count
        var removedAny = false
        for _ in 0..<count {
            while cursor > 0, chars[cursor - 1].isWhitespace { cursor -= 1 }
            guard cursor > 0 else { break }
            removedAny = true
            while cursor > 0, !chars[cursor - 1].isWhitespace { cursor -= 1 }
            // Emporte aussi l'espace de raccordement, sauf après une ponctuation.
            if cursor > 1, chars[cursor - 1] == " ", !".!?…".contains(chars[cursor - 2]) {
                cursor -= 1
            }
        }
        guard removedAny else { return nil }
        return Edit(deleteCount: chars.count - cursor, insert: "",
                    removed: String(chars[cursor...]))
    }

    /// Minuscules, accents repliés, ponctuation finale retirée, espaces réduits.
    static func normalize(_ text: String) -> String {
        let folded = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
        let cleaned = folded.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?…,;:"))
        return cleaned.split(separator: " ").joined(separator: " ")
    }
}
