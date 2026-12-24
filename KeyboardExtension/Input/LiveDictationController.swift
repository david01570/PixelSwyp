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
@MainActor
@Observable
final class LiveDictationController {
    private let state: KeyboardState
    private let store = DictationBridgeStore()

    private(set) var snapshot = DictationBridgeSnapshot()
    private(set) var isInlineActive = false
    @ObservationIgnored var onInsert: ((String) -> Void)?
    /// Appelé si le micro est touché alors que la session vient de mourir entre
    /// l'affichage du point vert et le toucher : rouvrir l'app plutôt que ne rien faire.
    @ObservationIgnored var onHostUnavailable: (() -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var pendingInsertAfterStop = false
    @ObservationIgnored private var lastHandledResultID: UUID?

    init(state: KeyboardState) {
        self.state = state
    }

    /// True lorsque l'app compagnon maintient une session audio prête en arrière-plan.
    var isHostReady: Bool {
        guard state.hasFullAccess, state.settings.liveInlineDictation else { return false }
        return snapshot.isHostAlive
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
            let text = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, latest.resultID != lastHandledResultID, !store.isHandled(latest.resultID) {
                insertOnce(text, resultID: latest.resultID)
            }
            stopPolling()
            isInlineActive = false
        } else if latest.state == .listening || latest.state == .processing {
            isInlineActive = true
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
        isInlineActive = true
        store.sendCommand(.start, mode: state.settings.dictationMode)
        startPolling()
    }

    func finishAndInsert() {
        guard isInlineActive, !pendingInsertAfterStop else { return }
        let immediateText = snapshot.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionID = snapshot.sessionID
        pendingInsertAfterStop = true
        store.sendCommand(.stop, mode: state.settings.dictationMode)
        startPolling()

        // Filet de sécurité : si la finalisation tarde, insère le texte déjà transcrit.
        // L'identifiant de session est marqué comme traité (persisté) : même si l'app
        // finalise ensuite et réécrit la PendingDictation, rien ne sera réinséré.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, self.pendingInsertAfterStop else { return }
            self.pendingInsertAfterStop = false
            let latest = self.store.loadSnapshot()
            let fallback = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            let toInsert = fallback.isEmpty ? immediateText : fallback
            if !toInsert.isEmpty, !self.store.isHandled(sessionID) {
                self.insertOnce(toInsert, resultID: sessionID ?? latest.resultID)
            }
            self.stopPolling()
            self.isInlineActive = false
        }
    }

    func cancelInline() {
        pendingInsertAfterStop = false
        store.sendCommand(.cancel, mode: state.settings.dictationMode)
        stopPolling()
        isInlineActive = false
    }

    func shutdownBackgroundMic() {
        pendingInsertAfterStop = false
        store.sendCommand(.shutdown, mode: state.settings.dictationMode)
        stopPolling()
        isInlineActive = false
        snapshot = DictationBridgeSnapshot()
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Insertion unique : marque le résultat comme traité avant d'insérer et
    /// retire la PendingDictation correspondante.
    private func insertOnce(_ text: String, resultID: UUID?) {
        lastHandledResultID = resultID
        store.markHandled(resultID)
        PendingDictationStore().clear()
        state.pendingDictation = nil
        onInsert?(text)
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
