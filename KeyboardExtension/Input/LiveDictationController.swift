import Foundation
import SharedKit

/// Contrôleur côté extension clavier pour la dictée vocale **en direct sans quitter l'app**
/// (façon Wispr Flow / Spokenly / Hush). Communique avec `BackgroundDictationService`
/// via `App Group` + notifications Darwin (+ léger polling de sécurité).
///
/// Point clé : tant que le clavier est visible, le snapshot est rafraîchi en continu
/// (surveillance légère). Sans cela, le heartbeat capturé à l'apparition expire au bout
/// de 4,5 s, le point vert disparaît et le bouton micro retombe sur l'ouverture de
/// l'app compagnon — exactement le « retour en arrière » à éviter.
///
/// Dictée progressive : pendant l'écoute, chaque transcription partielle est écrite
/// dans le champ (segment remplacé proprement, voir `AIController`), comme le clavier
/// Apple. À l'arrêt, le segment est validé avec le texte final ; à l'annulation, il
/// est retiré du champ. Le marqueur anti-doublon existant reste la protection contre
/// une réinsertion par l'insertion automatique au retour.
@MainActor
@Observable
final class LiveDictationController {
    private let state: KeyboardState
    private let store = DictationBridgeStore()

    private(set) var snapshot = DictationBridgeSnapshot()
    private(set) var isInlineActive = false
    /// Démarrage effectif : retour haptique/sonore + ouverture du segment dans le champ.
    @ObservationIgnored var onStarted: (() -> Void)?
    /// Transcription partielle à écrire dans le champ (texte dicté jusqu'ici).
    @ObservationIgnored var onPartial: ((String) -> Void)?
    /// Texte final : valide le segment progressif (ou insertion finale en repli).
    @ObservationIgnored var onFinal: ((String) -> Void)?
    /// Annulation : retire le segment partiel du champ.
    @ObservationIgnored var onCancelled: (() -> Void)?
    /// Commande d'édition vocale du brouillon (« efface ça », « remplace X par Y »…) :
    /// le segment partiel est retiré, puis la commande corrige le texte existant.
    @ObservationIgnored var onVoiceEdit: ((VoiceEditCommand) -> Void)?
    /// Arrêt demandé ou dictée terminée d'elle-même : retour haptique/sonore.
    @ObservationIgnored var onStopped: (() -> Void)?
    /// Appelé si le micro est touché alors que la session vient de mourir entre
    /// l'affichage du point vert et le toucher : rouvrir l'app plutôt que ne rien faire.
    @ObservationIgnored var onHostUnavailable: (() -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var pendingInsertAfterStop = false
    @ObservationIgnored private var lastHandledResultID: UUID?
    /// L'écoute a réellement commencé (distingue le standby initial d'une fin de phrase).
    @ObservationIgnored private var sawListening = false
    /// Dernier texte partiel envoyé dans le champ (évite les écritures redondantes ;
    /// le polling à 180 ms borne de toute façon la fréquence d'écriture).
    @ObservationIgnored private var lastPartialText = ""

    init(state: KeyboardState) {
        self.state = state
    }

    /// True lorsque l'app compagnon maintient une session audio prête en arrière-plan.
    var isHostReady: Bool {
        guard state.hasFullAccess, state.settings.liveInlineDictation else { return false }
        return snapshot.isHostAlive
    }

    /// Mode affiché dans la barre de dictée (bascule Rambler/Verbatim façon
    /// PixelBoard, sans passer par les réglages de l'app).
    private(set) var displayedMode: DictationMode = .rambler

    /// Bascule Rambler ⇄ Verbatim et persiste le choix. Pendant une dictée en
    /// cours, le nouveau mode s'applique à la phrase suivante : la phrase en
    /// cours garde le nettoyage avec lequel elle a commencé.
    func toggleDictationMode() {
        let next: DictationMode = state.settings.dictationMode == .rambler ? .verbatim : .rambler
        state.settings.dictationMode = next
        displayedMode = next
        SettingsStore().save(state.settings)
    }

    // MARK: Surveillance pendant que le clavier est visible

    /// À appeler à l'apparition du clavier : garde `snapshot` (donc le point vert)
    /// à jour en permanence, et nettoie un résultat finalisé tardivement par l'app
    /// s'il a déjà été inséré en direct.
    func startMonitoring() {
        refreshSnapshot()
        monitorTask?.cancel()
        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                guard let self else { return }
                self.refreshSnapshot()
            }
        }
    }

    /// À appeler à la disparition du clavier.
    func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        stopPolling()
    }

    func refreshSnapshot() {
        guard state.hasFullAccess else {
            snapshot = DictationBridgeSnapshot()
            isInlineActive = false
            return
        }
        let latest = store.loadSnapshot()
        snapshot = latest

        // Finalisation tardive d'un texte déjà inséré en direct : l'app a pu
        // réécrire la PendingDictation après notre insertion de secours. On la
        // retire pour que l'insertion automatique au retour ne double pas le texte.
        if store.isHandled(latest.resultID) {
            if let pending = PendingDictationStore().load(), store.isHandled(pending.id) {
                PendingDictationStore().clear()
                state.pendingDictation = nil
            }
        }

        if pendingInsertAfterStop, latest.state == .standby || latest.state == .idle {
            pendingInsertAfterStop = false
            let final = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            // Si l'app a perdu le texte final, le dernier partiel déjà dans le champ fait foi.
            commitFinal(final.isEmpty ? lastPartialText : final, resultID: latest.resultID)
            stopPolling()
            endInlineSession()
        } else if latest.state == .listening || latest.state == .processing {
            if isInlineActive {
                if latest.state == .listening { sawListening = true }
                emitPartial(latest)
            } else {
                isInlineActive = true
            }
        } else if isInlineActive, sawListening, latest.state == .standby || latest.state == .idle || latest.state == .error {
            // La phrase s'est terminée d'elle-même (reconnaissance finale ou erreur) :
            // on valide le segment déjà écrit dans le champ, sans attendre un toucher.
            let final = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            commitFinal(final.isEmpty ? lastPartialText : final,
                        resultID: latest.resultID ?? latest.sessionID)
            onStopped?()
            stopPolling()
            endInlineSession()
        }
    }

    func startInline() {
        guard !isInlineActive else { return }
        refreshSnapshot()
        guard isHostReady else {
            // Session morte entre l'affichage et le toucher : rouvrir l'app
            // (une seule fois) plutôt que laisser le bouton sans effet.
            onHostUnavailable?()
            return
        }
        pendingInsertAfterStop = false
        sawListening = false
        lastPartialText = ""
        displayedMode = state.settings.dictationMode
        isInlineActive = true
        onStarted?()
        store.sendCommand(.start, mode: state.settings.dictationMode)
        startPolling()
    }

    func finishAndInsert() {
        guard isInlineActive, !pendingInsertAfterStop else { return }
        let immediateText = snapshot.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionID = snapshot.sessionID
        pendingInsertAfterStop = true
        onStopped?()
        store.sendCommand(.stop, mode: state.settings.dictationMode)
        startPolling()

        // Filet de sécurité : si la finalisation tarde, valide le segment avec le
        // texte déjà transcrit. L'identifiant de session est marqué comme traité
        // (persisté) : même si l'app finalise ensuite et réécrit la
        // PendingDictation, rien ne sera réinséré.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, self.pendingInsertAfterStop else { return }
            self.pendingInsertAfterStop = false
            let latest = self.store.loadSnapshot()
            let fallback = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            let toCommit = fallback.isEmpty ? (immediateText.isEmpty ? self.lastPartialText : immediateText) : fallback
            if !self.store.isHandled(sessionID) {
                self.commitFinal(toCommit, resultID: sessionID ?? latest.resultID)
            }
            self.stopPolling()
            self.endInlineSession()
        }
    }

    func cancelInline() {
        guard isInlineActive else { return }
        pendingInsertAfterStop = false
        onCancelled?()
        onStopped?()
        store.sendCommand(.cancel, mode: state.settings.dictationMode)
        stopPolling()
        endInlineSession()
    }

    func shutdownBackgroundMic() {
        if isInlineActive {
            pendingInsertAfterStop = false
            onCancelled?()
        }
        store.sendCommand(.shutdown, mode: state.settings.dictationMode)
        stopPolling()
        endInlineSession()
        snapshot = DictationBridgeSnapshot()
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: Détails

    private func endInlineSession() {
        isInlineActive = false
        sawListening = false
        lastPartialText = ""
    }

    /// Écrit la transcription partielle dans le champ si elle a changé.
    /// Une partielle qui peut encore devenir une commande d'édition vocale
    /// (« efface… », « remplace… ») est retenue hors du champ : si la phrase
    /// continue autrement, le texte complet est inséré d'un coup ensuite.
    private func emitPartial(_ latest: DictationBridgeSnapshot) {
        var partial = DictationInsertion.partialText(display: latest.displayText,
                                                     raw: latest.rawText, mode: latest.mode)
        if VoiceEditCommand.couldBeCommand(partial) { partial = "" }
        guard partial != lastPartialText else { return }
        lastPartialText = partial
        onPartial?(partial)
    }

    /// Validation unique du segment : marque le résultat comme traité avant de
    /// valider et retire la PendingDictation correspondante. Si la dictée est
    /// une commande d'édition vocale, le segment est retiré du champ puis la
    /// commande corrige le texte existant, au lieu d'insérer la commande.
    private func commitFinal(_ text: String, resultID: UUID?) {
        if let resultID, resultID == lastHandledResultID || store.isHandled(resultID) { return }
        lastHandledResultID = resultID
        store.markHandled(resultID)
        PendingDictationStore().clear()
        state.pendingDictation = nil
        if let command = VoiceEditCommand.parse(text) {
            onCancelled?()
            onVoiceEdit?(command)
        } else {
            onFinal?(text)
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(180))
                guard let self else { return }
                self.refreshSnapshot()
            }
        }
    }
}
