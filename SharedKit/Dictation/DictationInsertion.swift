import Foundation

/// Raccordement d'un texte dicté au texte déjà présent avant le curseur, et
/// remplacement du segment en cours pendant la dictée progressive.
/// Logique pure (sans UIKit) pour être testée unitairement ; utilisée à la fois
/// par l'insertion progressive (mot à mot) et par l'insertion finale.
public enum DictationInsertion {
    /// Texte à insérer réellement dans le champ pour `dictated`, compte tenu du
    /// texte `before` situé avant le curseur :
    /// - espace de raccordement seulement s'il en faut un (jamais après un espace,
    ///   un saut de ligne, une apostrophe, un guillemet ouvrant ou une parenthèse) ;
    /// - majuscule en début de phrase (champ vide, après `.` `!` `?` `…` ou saut de ligne) ;
    /// - espace insécable française avant `;` `!` `?` et avant `:` (idempotent :
    ///   le texte déjà corrigé par `RamblerCleaner` n'est pas modifié une seconde fois).
    public static func payload(before: String, dictated: String) -> String {
        var text = dictated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        text = frenchPunctuationSpacing(text)
        if startsSentence(before: before) {
            text = capitalizingFirstLetter(text)
        }
        return leadingSeparator(before: before, text: text) + text
    }

    /// Vrai si le texte dicté commence une phrase : champ vide (ou que des espaces),
    /// saut de ligne juste avant le curseur, ou ponctuation finale avant le curseur
    /// (suivie ou non d'espaces et de fermetures comme `»` ou `)`).
    public static func startsSentence(before: String) -> Bool {
        if before.isEmpty { return true }
        if let last = before.last, last.isNewline { return true }
        var trimmed = before[...]
        while let last = trimmed.last, last.isWhitespace || ")]}»”\"'’".contains(last) {
            trimmed = trimmed.dropLast()
        }
        guard let previous = trimmed.last else { return true }   // que des espaces/fermetures
        return ".!?…".contains(previous) || previous.isNewline
    }

    /// Espace à ajouter devant le texte dicté, ou chaîne vide s'il n'en faut pas.
    public static func leadingSeparator(before: String, text: String) -> String {
        guard let last = before.last else { return "" }
        // Déjà un séparateur, ou un caractère qui colle au mot suivant.
        if last.isWhitespace || last == "'" || last == "’" || last == "«" || last == "(" || last == "[" || last == "-" {
            return ""
        }
        // Le texte dicté commence par une ponctuation qui se colle au mot précédent.
        if let first = text.first, ",.;!?…:%)]}»".contains(first) {
            return ""
        }
        return " "
    }

    /// Différence minimale entre le segment déjà inséré dans le champ et le nouveau
    /// segment : nombre de caractères à effacer (depuis la fin) puis texte à insérer.
    /// Le préfixe commun est conservé, donc la réécriture du début de phrase par le
    /// mode Rambler ne fait clignoter que la partie réellement changée.
    public static func replacement(current: String, next: String) -> (deleteCount: Int, insert: String) {
        let currentChars = Array(current)
        let nextChars = Array(next)
        var common = 0
        while common < currentChars.count, common < nextChars.count,
              currentChars[common] == nextChars[common] {
            common += 1
        }
        return (currentChars.count - common, String(nextChars[common...]))
    }

    /// Texte partiel à afficher/insérer pendant l'écoute : en mode Rambler, le point
    /// final ajouté automatiquement à chaque transcription partielle est retiré tant
    /// que la transcription brute ne se termine pas elle-même par un point, pour que
    /// la phrase en cours ne semble pas terminée à chaque mot.
    public static func partialText(display: String, raw: String, mode: DictationMode) -> String {
        var text = display.trimmingCharacters(in: .whitespacesAndNewlines)
        if mode == .rambler, text.hasSuffix("."),
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(".") {
            text.removeLast()
        }
        return text
    }

    // MARK: Détails

    private static func capitalizingFirstLetter(_ text: String) -> String {
        var chars = Array(text)
        for index in chars.indices {
            let ch = chars[index]
            if ch == "«" || ch == "(" || ch == "[" || ch == "\"" || ch == "“" || ch.isWhitespace {
                continue
            }
            if ch.isLetter {
                let upper = String(ch).uppercased()
                if upper.count == 1, let first = upper.first {
                    chars[index] = first
                }
            }
            break
        }
        return String(chars)
    }

    /// Espace fine insécable avant `;` `!` `?`, insécable avant `:` quand il suit un
    /// mot (pas dans `12:30` ni une URL). Idempotent sur un texte déjà corrigé.
    private static func frenchPunctuationSpacing(_ text: String) -> String {
        var result = replace(text, pattern: #"(?<=[\p{L}\p{N}»\)\]])[ \t\u00A0\u202F]*([;!?])"#, with: "\u{202F}$1")
        result = replace(result, pattern: #"(?<=\p{L})[ \t\u00A0\u202F]*:(?=\s|$)"#, with: "\u{00A0}:")
        return result
    }

    private static func replace(_ input: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: replacement)
    }
}
