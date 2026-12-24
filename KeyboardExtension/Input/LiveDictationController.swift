import Foundation
import SharedKit

/// Contrôleur côté extension clavier pour la dictée vocale **en direct sans quitter l'app**
/// (façon Wispr Flow / Spokenly / Hush). Communique avec `BackgroundDictationService`
/// via `App Group` + notifications Darwin (+ léger polling de sécurité).
@MainActor
@Observable
final class LiveDictationController {
    private let state: KeyboardState
    private let store = DictationBridgeStore()

    private(set) var snapshot = DictationBridgeSnapshot()
    private(set) var isInlineActive = false
    @ObservationIgnored var onInsert: ((String) -> Void)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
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

    func refreshSnapshot() {
        guard state.hasFullAccess else {
            snapshot = DictationBridgeSnapshot()
            isInlineActive = false
            return
        }
        let latest = store.loadSnapshot()
        snapshot = latest

        if pendingInsertAfterStop, latest.state == .standby || latest.state == .idle {
            pendingInsertAfterStop = false
            let text = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, latest.resultID != lastHandledResultID {
                lastHandledResultID = latest.resultID
                PendingDictationStore().clear()
                state.pendingDictation = nil
                onInsert?(text)
            }
            stopPolling()
            isInlineActive = false
        } else if latest.state == .listening || latest.state == .processing {
            isInlineActive = true
        }
    }

    func startInline() {
        refreshSnapshot()
        guard isHostReady else { return }
        pendingInsertAfterStop = false
        isInlineActive = true
        store.sendCommand(.start, mode: state.settings.dictationMode)
        startPolling()
    }

    func finishAndInsert() {
        guard isInlineActive else { return }
        let immediateText = snapshot.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingInsertAfterStop = true
        store.sendCommand(.stop, mode: state.settings.dictationMode)
        startPolling()

        // Filet de sécurité : si la finalisation tarde plus de 700 ms, insère le texte déjà transcrit.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, self.pendingInsertAfterStop else { return }
            self.pendingInsertAfterStop = false
            let latest = self.store.loadSnapshot()
            let fallback = latest.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            let toInsert = fallback.isEmpty ? immediateText : fallback
            if !toInsert.isEmpty {
                PendingDictationStore().clear()
                self.state.pendingDictation = nil
                self.onInsert?(toInsert)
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
