import Foundation

/// Raccourcis par glissement vertical vers le haut sur une touche (façon Gboard / Fleksy).
/// Permet d'insérer instantanément les accents français courants et la ponctuation
/// sans passer par la page « 123 » ni maintenir la touche enfoncée.
public enum FrenchFlickMap {
    /// Glissement vers le haut sur les lettres AZERTY/QWERTY.
    private static let letterFlicks: [String: String] = [
        // Accents fréquents (rangée supérieure & voyelles)
        "e": "é",
        "r": "è",
        "t": "ê",
        "y": "ë",
        "u": "ù",
        "i": "î",
        "o": "ô",
        "p": "à",
        "c": "ç",
        // Ponctuation et symboles rapides
        "a": "!",
        "z": "?",
        "q": "@",
        "s": ";",
        "d": ":",
        "f": "’",
        "g": "-",
        "h": "(",
        "j": ")",
        "k": "_",
        "l": "/",
        "m": "'",
        "w": "«",
        "x": "»",
        "v": "€",
        "b": "\"",
        "n": ",",
        ".": "?",
        ",": ";",
    ]

    /// Chiffres de la rangée supérieure lorsque la rangée de chiffres dédiée est masquée.
    private static let topRowDigits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    /// Retourne le caractère inséré pour un flick vertical vers le haut sur `base`.
    public static func value(for base: String, uppercase: Bool, row: Int, column: Int?,
                             numberRowVisible: Bool, language: Language) -> String? {
        if !numberRowVisible, row == 0, let column, topRowDigits.indices.contains(column) {
            return topRowDigits[column]
        }
        guard language == .french || base == "." || base == "," else { return nil }
        guard let result = letterFlicks[base.lowercased()] else { return nil }
        if uppercase, result.first?.isLetter == true {
            return result.uppercased()
        }
        return result
    }

    /// Indice discret affiché en haut à droite d'une touche (ne surcharge pas la rangée 0 quand numberRow est masqué).
    public static func hint(for base: String, row: Int, column: Int?,
                            numberRowVisible: Bool, showNumberHints: Bool,
                            showPunctuationHints: Bool, language: Language) -> String? {
        if showNumberHints, !numberRowVisible, row == 0, let column, topRowDigits.indices.contains(column) {
            return topRowDigits[column]
        }
        guard showPunctuationHints, language == .french else { return nil }
        // Montre les indices sur les touches les plus utiles pour garder le clavier aéré façon Pixel.
        let highlighted: Set<String> = ["a", "e", "r", "t", "u", "i", "o", "p", "c", "s", "d", "f", "h", "j", "v", "n", "."]
        let lower = base.lowercased()
        guard highlighted.contains(lower) else { return nil }
        return letterFlicks[lower]
    }
}
