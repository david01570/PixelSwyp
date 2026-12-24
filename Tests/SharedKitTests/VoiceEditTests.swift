import Foundation
import Testing
@testable import SharedKit

/// Commandes d'édition vocale du brouillon (« efface ça », « remplace X par Y »…).
struct VoiceEditTests {
    @Test func parsesWholeUtteranceCommands() {
        #expect(VoiceEditCommand.parse("Efface ça.") == .deleteLastSentence)
        #expect(VoiceEditCommand.parse("efface la dernière phrase") == .deleteLastSentence)
        #expect(VoiceEditCommand.parse("Supprime le dernier mot !") == .deleteLastWord)
        #expect(VoiceEditCommand.parse("efface tout") == .deleteAll)
        #expect(VoiceEditCommand.parse("À la ligne") == .newLine)
        #expect(VoiceEditCommand.parse("nouveau paragraphe.") == .newParagraph)
        #expect(VoiceEditCommand.parse("remplace mardi par mercredi")
                == .replace(from: "mardi", to: "mercredi"))
        #expect(VoiceEditCommand.parse("Remplace le chat noir par le chien blanc.")
                == .replace(from: "le chat noir", to: "le chien blanc"))
    }

    @Test func normalSentencesAreNotCommands() {
        #expect(VoiceEditCommand.parse("Efface ça de la liste demain") == nil)
        #expect(VoiceEditCommand.parse("Je veux effacer tout ça") == nil)
        #expect(VoiceEditCommand.parse("On se voit mardi") == nil)
        #expect(VoiceEditCommand.parse("") == nil)
    }

    @Test func partialsThatCouldBecomeCommandsAreHeldBack() {
        #expect(VoiceEditCommand.couldBeCommand("Efface"))
        #expect(VoiceEditCommand.couldBeCommand("efface la der"))
        #expect(VoiceEditCommand.couldBeCommand("remplace mardi"))
        #expect(!VoiceEditCommand.couldBeCommand("efface ça de la liste"))
        #expect(!VoiceEditCommand.couldBeCommand("bonjour tout le monde"))
    }

    @Test func deleteLastSentenceKeepsPreviousText() {
        let edit = VoiceEditCommand.deleteLastSentence.edit(before: "Bonjour. Je viens demain.")
        #expect(edit?.deleteCount == " Je viens demain.".count)
        #expect(edit?.removed == " Je viens demain.")
        let only = VoiceEditCommand.deleteLastSentence.edit(before: "Une seule phrase")
        #expect(only?.deleteCount == "Une seule phrase".count)
        #expect(VoiceEditCommand.deleteLastSentence.edit(before: "") == nil)
    }

    @Test func deleteLastWordAndAll() {
        let edit = VoiceEditCommand.deleteLastWord.edit(before: "Bonjour le monde")
        #expect(edit?.removed == " monde")
        let afterPeriod = VoiceEditCommand.deleteLastWord.edit(before: "Bonjour. Monde")
        #expect(afterPeriod?.removed == "Monde")
        #expect(VoiceEditCommand.deleteAll.edit(before: "abc")?.deleteCount == 3)
        #expect(VoiceEditCommand.deleteAll.edit(before: "") == nil)
    }

    @Test func newLineAndParagraphTrimTrailingSpaces() {
        let line = VoiceEditCommand.newLine.edit(before: "Bonjour  ")
        #expect(line?.deleteCount == 2)
        #expect(line?.insert == "\n")
        let paragraph = VoiceEditCommand.newParagraph.edit(before: "Bonjour")
        #expect(paragraph?.deleteCount == 0)
        #expect(paragraph?.insert == "\n\n")
    }

    @Test func replaceLastOccurrenceOnly() {
        let edit = VoiceEditCommand.replace(from: "mardi", to: "mercredi")
            .edit(before: "On se voit mardi, pas mardi prochain")
        #expect(edit?.insert == "mercredi prochain")
        #expect(edit?.removed == "mardi prochain")
        // Casse de l'original conservée en début de phrase.
        let capitalized = VoiceEditCommand.replace(from: "mardi", to: "mercredi")
            .edit(before: "Mardi on se voit")
        #expect(capitalized?.insert == "Mercredi on se voit")
        // Introuvable : on ne touche pas au champ.
        #expect(VoiceEditCommand.replace(from: "jeudi", to: "vendredi")
            .edit(before: "On se voit mardi") == nil)
    }
}
