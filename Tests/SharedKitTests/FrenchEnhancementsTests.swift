import Foundation
import SwiftUI
import Testing
@testable import SharedKit

struct FrenchEnhancementsTests {
    @Test func flickMapReturnsFrenchAccentsPunctuationAndDigits() {
        #expect(FrenchFlickMap.value(for: "e", uppercase: false, row: 1, column: 2, numberRowVisible: true, language: .french) == "é")
        #expect(FrenchFlickMap.value(for: "e", uppercase: true, row: 1, column: 2, numberRowVisible: true, language: .french) == "É")
        #expect(FrenchFlickMap.value(for: "c", uppercase: false, row: 3, column: 2, numberRowVisible: true, language: .french) == "ç")
        #expect(FrenchFlickMap.value(for: "a", uppercase: false, row: 0, column: 0, numberRowVisible: false, language: .french) == "1")
        #expect(FrenchFlickMap.value(for: "a", uppercase: false, row: 1, column: 0, numberRowVisible: true, language: .french) == "!")
        #expect(FrenchFlickMap.value(for: ".", uppercase: false, row: 4, column: 3, numberRowVisible: true, language: .english) == "?")
        #expect(FrenchFlickMap.hint(for: "e", row: 1, column: 2, numberRowVisible: true, showNumberHints: true, showPunctuationHints: true, language: .french) == "é")
        #expect(FrenchFlickMap.hint(for: "a", row: 0, column: 0, numberRowVisible: false, showNumberHints: true, showPunctuationHints: false, language: .french) == "1")
    }

    @Test func autoFrenchAccentsFixUnambiguousWordsOnly() {
        #expect(FrenchTypoFixer.autoAccent(word: "tres") == "très")
        #expect(FrenchTypoFixer.autoAccent(word: "Tres") == "Très")
        #expect(FrenchTypoFixer.autoAccent(word: "DEJA") == "DÉJÀ")
        #expect(FrenchTypoFixer.autoAccent(word: "peut-etre") == "peut-être")
        #expect(FrenchTypoFixer.autoAccent(word: "etre") == "être")
        // Mots ambigus volontairement laissés intacts.
        #expect(FrenchTypoFixer.autoAccent(word: "a") == nil)
        #expect(FrenchTypoFixer.autoAccent(word: "ou") == nil)
        #expect(FrenchTypoFixer.autoAccent(word: "la") == nil)
        #expect(FrenchTypoFixer.autoAccent(word: "sur") == nil)
    }

    @Test func restoreCommonAccentsSkipsEmailsAndUrls() {
        let input = "je suis tres content deja pour cafe@tres.com et https://example.com/deja"
        let fixed = FrenchTypoFixer.restoreCommonAccents(input)
        #expect(fixed.contains("très content déjà"))
        #expect(fixed.contains("cafe@tres.com"))
        #expect(fixed.contains("https://example.com/deja"))
    }

    @Test func customHexColorAndThemeResolveCleanly() throws {
        let color = try #require(Color(hex: "#1C73E8"))
        #expect(color.toHex() == "#1C73E8")
        #expect(Color(hex: "invalid") == nil)

        for dark in [false, true] {
            let theme = KeyboardPalette.customTheme(
                accentHex: "#FF5722",
                keyHex: nil,
                backgroundHex: nil,
                dark: dark,
                reduceTransparency: true,
                intensity: 1
            )
            #expect(theme.background.resolve(in: EnvironmentValues()).opacity == 1)
            #expect(theme.primaryKey.toHex() == "#FF5722")
        }
    }

    @Test func extendedVoiceEditCommandsWork() {
        #expect(VoiceEditCommand.parse("Annule ça.") == .undo)
        #expect(VoiceEditCommand.parse("reviens en arrière") == .undo)
        #expect(VoiceEditCommand.parse("efface les deux derniers mots") == .deleteLastTwoWords)
        #expect(VoiceEditCommand.parse("mets une majuscule") == .capitalizeLastWord)
        #expect(VoiceEditCommand.parse("mets entre guillemets") == .wrapInQuotes)
        #expect(VoiceEditCommand.parse("point d’interrogation") == .appendPunctuation("\u{202F}?"))
        #expect(VoiceEditCommand.parse("point d'exclamation") == .appendPunctuation("\u{202F}!"))

        let twoWords = VoiceEditCommand.deleteLastTwoWords.edit(before: "Bonjour tout le monde")
        #expect(twoWords?.removed == " le monde")

        let caps = VoiceEditCommand.capitalizeLastWord.edit(before: "salut paris")
        #expect(caps?.insert == "Paris")

        let quoted = VoiceEditCommand.wrapInQuotes.edit(before: "Il dit. bonjour monde")
        #expect(quoted?.insert == "«\u{00A0}bonjour monde\u{00A0}»")

        let punct = VoiceEditCommand.appendPunctuation("\u{202F}?").edit(before: "tu viens ")
        #expect(punct?.deleteCount == 1)
        #expect(punct?.insert == "\u{202F}?")
    }

    @Test func newSettingsPersistRoundTrip() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        var settings = store.load()
        settings.palette = .custom
        settings.customAccentHex = "#00BFA5"
        settings.customKeyHex = "#1A1A2E"
        settings.customBackgroundHex = "#0F0F1A"
        settings.useCustomBackgroundImage = true
        settings.backgroundImageDim = 0.6
        settings.keyGapScale = 1.25
        settings.keyCornerRadiusDelta = 3.0
        settings.keyRippleEnabled = false
        settings.punctuationFlickEnabled = false
        settings.autoFrenchAccents = false
        settings.aiRamblerPolish = true
        store.save(settings)

        let loaded = store.load()
        #expect(loaded == settings)
    }
}
