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

    // MARK: Raccordement de la dictée au texte déjà présent

    @Test func dictationPayloadCapitalizesAtSentenceStart() {
        #expect(DictationInsertion.payload(before: "", dictated: "bonjour tout le monde") == "Bonjour tout le monde")
        #expect(DictationInsertion.payload(before: "Salut. ", dictated: "tu viens demain") == "Tu viens demain")
        #expect(DictationInsertion.payload(before: "Salut.", dictated: "tu viens demain") == " Tu viens demain")
        #expect(DictationInsertion.payload(before: "Première ligne\n", dictated: "deuxième") == "Deuxième")
        #expect(DictationInsertion.payload(before: "Tu viens ? ", dictated: "oui demain") == "Oui demain")
    }

    @Test func dictationPayloadJoinsMidSentenceWithoutExtraSpace() {
        #expect(DictationInsertion.payload(before: "je vais", dictated: "demain matin") == " demain matin")
        #expect(DictationInsertion.payload(before: "je vais ", dictated: "demain matin") == "demain matin")
        #expect(DictationInsertion.payload(before: "l'", dictated: "avion décolle") == "avion décolle")
        #expect(DictationInsertion.payload(before: "il a dit «\u{00A0}", dictated: "bonjour") == "bonjour")
        #expect(DictationInsertion.payload(before: "bonjour", dictated: ", ça va") == ", ça va")
        #expect(DictationInsertion.payload(before: "bonjour", dictated: "   ") == "")
    }

    @Test func dictationPayloadFrenchPunctuationSpacingIsIdempotent() {
        let once = DictationInsertion.payload(before: "", dictated: "tu viens ? oui ! note: demain ; merci")
        #expect(once.contains("viens\u{202F}?"))
        #expect(once.contains("oui\u{202F}!"))
        #expect(once.contains("note\u{00A0}:"))
        #expect(once.contains("demain\u{202F};"))
        // Déjà corrigé par RamblerCleaner : aucun second espace ne s'ajoute.
        let cleaned = RamblerCleaner.clean("tu viens point d'interrogation", mode: .rambler)
        #expect(DictationInsertion.payload(before: "", dictated: cleaned) == cleaned)
        // Une heure ne doit pas être déformée.
        #expect(DictationInsertion.payload(before: "rendez-vous à", dictated: "12:30 précises") == " 12:30 précises")
    }

    @Test func dictationSegmentReplacementKeepsCommonPrefix() {
        var diff = DictationInsertion.replacement(current: "Bonjour tout", next: "Bonjour tout le monde")
        #expect(diff.deleteCount == 0)
        #expect(diff.insert == " le monde")
        // Réécriture Rambler du début de phrase : seul le suffixe changé est remplacé.
        diff = DictationInsertion.replacement(current: "On se voit mardi", next: "On se voit mercredi.")
        #expect(diff.deleteCount == 4)   // « ardi » de mardi, le « m » commun est conservé
        #expect(diff.insert == "ercredi.")
        // Annulation : tout le segment est retiré.
        diff = DictationInsertion.replacement(current: " Bonjour", next: "")
        #expect(diff.deleteCount == 8)
        #expect(diff.insert == "")
        diff = DictationInsertion.replacement(current: "", next: "Salut")
        #expect(diff.deleteCount == 0)
        #expect(diff.insert == "Salut")
    }

    @Test func dictationPartialTextDropsArtificialFinalPeriod() {
        #expect(DictationInsertion.partialText(display: "Bonjour tout le monde.", raw: "bonjour tout le monde", mode: .rambler) == "Bonjour tout le monde")
        #expect(DictationInsertion.partialText(display: "Bonjour.", raw: "bonjour point", mode: .rambler) == "Bonjour")
        #expect(DictationInsertion.partialText(display: "etc.", raw: "etc.", mode: .rambler) == "etc.")
        #expect(DictationInsertion.partialText(display: "bonjour.", raw: "bonjour", mode: .verbatim) == "bonjour.")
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
