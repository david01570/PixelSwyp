import Foundation
import Testing
@testable import SharedKit

struct RamblerTests {
    @Test func verbatimKeepsSpokenText() {
        let input = "euh je je veux aller là virgule demain"
        #expect(RamblerCleaner.clean(input, mode: .verbatim) == input)
    }

    @Test func ramblerRemovesFillersAndRepetitions() {
        let input = "euh je je veux venir hum demain ben oui"
        let result = RamblerCleaner.clean(input, mode: .rambler)
        #expect(!result.lowercased().contains("euh"))
        #expect(!result.lowercased().contains("hum"))
        #expect(!result.lowercased().contains("ben"))
        #expect(!result.lowercased().contains("je je"))
        #expect(result.hasPrefix("Je veux"))
        #expect(result.hasSuffix("."))
    }

    @Test func ramblerAppliesFrenchSpokenPunctuation() {
        let input = "bonjour virgule comment vas tu point d'interrogation"
        let result = RamblerCleaner.clean(input, mode: .rambler)
        #expect(result.contains("Bonjour,"))
        #expect(result.hasSuffix("?"))
    }

    @Test func ramblerSelfCorrectionReplacesPreviousWordOnly() {
        let input = "on se voit mardi non plutôt mercredi point"
        let result = RamblerCleaner.clean(input, mode: .rambler)
        #expect(result == "On se voit mercredi.")
    }

    @Test func frenchTypoFixerNormalizesSpacingAndElisions() {
        let input = "c'est  vraiment top !tu viens ?oui ,merci"
        let result = FrenchTypoFixer.fix(input, ensureFinalPeriod: true)
        #expect(result.contains("C’est"))
        #expect(result.contains("\u{202F}!"))
        #expect(result.contains("\u{202F}?"))
        #expect(result.contains(", merci"))
        #expect(result.hasSuffix("."))
    }

    @Test func pendingDictationStoreRoundTrip() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PendingDictationStore(defaults: defaults)
        let item = PendingDictation(text: "Salut tout le monde.", rawText: "euh salut tout le monde", mode: .rambler)
        store.save(item)
        #expect(store.load() == item)
        store.clear()
        #expect(store.load() == nil)
    }

    @Test func dictationBridgeContinuousMicAndHandledResult() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DictationBridgeStore(defaults: defaults)
        // Pas d'activation sans choix explicite de l'utilisateur.
        #expect(store.continuousMicEnabled == false)
        store.continuousMicEnabled = true
        #expect(store.continuousMicEnabled == true)
        store.continuousMicEnabled = false
        #expect(store.continuousMicEnabled == false)
        // Un résultat inséré en direct est reconnu et ne sera pas réinséré.
        let id = UUID()
        #expect(store.isHandled(id) == false)
        #expect(store.isHandled(nil) == false)
        store.markHandled(id)
        #expect(store.isHandled(id) == true)
        #expect(store.isHandled(UUID()) == false)
    }
}
