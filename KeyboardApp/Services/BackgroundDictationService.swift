import Foundation
import AVFoundation
import Speech
import os
import SharedKit

/// Pont audio & Speech strictement `nonisolated` pour la dictée continue en arrière-plan.
/// Un seul tap `AVAudioEngine` reste installé pendant la session ; il ne transmet les buffers
/// à `SFSpeechAudioBufferRecognitionRequest` que lorsqu'une dictée est réellement en cours.
private enum LiveSpeechBridge {
    private static let activeRequest = OSAllocatedUnfairLock<SFSpeechAudioBufferRecognitionRequest?>(uncheckedState: nil)

    static func setRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        activeRequest.withLockUnchecked { $0 = request }
    }

    static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func hasValidInputFormat(on engine: AVAudioEngine) -> Bool {
        let inputNode = engine.inputNode
        let outFmt = inputNode.outputFormat(forBus: 0)
        let inFmt = inputNode.inputFormat(forBus: 0)
        return (outFmt.sampleRate > 0 && outFmt.channelCount > 0)
            || (inFmt.sampleRate > 0 && inFmt.channelCount > 0)
    }

    static func installPersistentTap(on engine: AVAudioEngine) -> Bool {
        let inputNode = engine.inputNode
        let outFmt = inputNode.outputFormat(forBus: 0)
        let inFmt = inputNode.inputFormat(forBus: 0)
        let format: AVAudioFormat
        if outFmt.sampleRate > 0 && outFmt.channelCount > 0 {
            format = outFmt
        } else if inFmt.sampleRate > 0 && inFmt.channelCount > 0 {
            format = inFmt
        } else {
            return false
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            let current = activeRequest.withLockUnchecked { $0 }
            current?.append(buffer)
        }
        return true
    }

    static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onEvent: @escaping @Sendable (_ transcript: String?, _ isFinal: Bool, _ errorCode: Int?, _ errorDescription: String?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let transcript = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let nsError = error as NSError?
            onEvent(transcript, isFinal, nsError?.code, error?.localizedDescription)
        }
    }
}

/// Service singleton de dictée vocale continue (façon Wispr Flow / Spokenly / Hush).
/// Une fois activé explicitement par l'utilisateur dans l'app, il maintient la session
/// audio en arrière-plan SANS expiration automatique : seul le bouton « Couper le micro
/// continu » (app ou appui long sur le micro du clavier) l'arrête. L'indicateur micro
/// du système reste visible tant que la session vit. Cela permet au clavier de dicter
/// en direct, texte inséré dans la conversation, SANS quitter Messages / WhatsApp / Mail.
@MainActor
@Observable
final class BackgroundDictationService {
    static let shared = BackgroundDictationService()

    private(set) var state: DictationBridgeState = .idle
    private(set) var mode: DictationMode = .rambler
    private(set) var rawText = ""
    private(set) var cleanedText = ""
    private(set) var errorMessage: String?

    var isSessionActive: Bool { state != .idle }

    @ObservationIgnored private let store = DictationBridgeStore()
    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var utteranceID: UUID?
    @ObservationIgnored private var lastCommandID: UUID?
    @ObservationIgnored private var isObservingDarwin = false

    private init() {
        registerDarwinObserver()
        registerInterruptionObserver()
    }

    /// Relance la session en standby si l'utilisateur avait activé le micro continu
    /// (préférence persistée) et que les autorisations sont toujours accordées.
    /// Ne demande jamais d'autorisation et ne démarre jamais sans activation
    /// préalable explicite : appelée au retour de l'app au premier plan, elle couvre
    /// le cas où iOS a tué l'app en arrière-plan.
    func resumeContinuousSessionIfNeeded() async {
        guard store.continuousMicEnabled, audioEngine?.isRunning != true else { return }
        let settings = SettingsStore().load()
        guard settings.liveInlineDictation else { return }
        guard AVAudioApplication.shared.recordPermission == .granted,
              SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        _ = await startSession(mode: settings.dictationMode, startListeningImmediately: false)
    }

    // MARK: Session continue

    func startSession(mode: DictationMode, startListeningImmediately: Bool = false) async -> Bool {
        self.mode = mode
        errorMessage = nil

        if audioEngine?.isRunning == true {
            store.continuousMicEnabled = true
            if startListeningImmediately {
                startUtterance(mode: mode)
            } else {
                state = .standby
                publishSnapshot()
            }
            return true
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            errorMessage = tr("Autorisation micro refusée. Active-la dans Réglages › PixelSwyp.")
            state = .error
            publishSnapshot()
            return false
        }

        let speechStatus = await LiveSpeechBridge.requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            errorMessage = tr("Autorisation de reconnaissance vocale refusée. Active-la dans Réglages › PixelSwyp.")
            state = .error
            publishSnapshot()
            return false
        }

        let speechRecognizer = recognizer ?? SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
        recognizer = speechRecognizer
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            errorMessage = tr("La dictée vocale française est momentanément indisponible.")
            state = .error
            publishSnapshot()
            return false
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            audioEngine = engine
            if !LiveSpeechBridge.hasValidInputFormat(on: engine) {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard LiveSpeechBridge.installPersistentTap(on: engine) else {
                errorMessage = tr("Entrée audio indisponible.")
                state = .error
                publishSnapshot()
                stopSession(clearContinuousPreference: false)
                return false
            }

            engine.prepare()
            try engine.start()

            state = .standby
            // Activation explicite réussie : mémorisée pour les relances automatiques.
            store.continuousMicEnabled = true
            startHeartbeat()
            publishSnapshot()

            if startListeningImmediately {
                startUtterance(mode: mode)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            state = .error
            publishSnapshot()
            stopSession(clearContinuousPreference: false)
            return false
        }
    }

    /// Arrête la session. Par défaut (bouton « Couper le micro continu », appui long
    /// sur le micro du clavier), le choix de l'utilisateur est aussi oublié : aucune
    /// relance automatique ensuite. Les échecs internes passent `false` pour ne pas
    /// effacer un choix toujours valable.
    func stopSession(clearContinuousPreference: Bool = true) {
        if clearContinuousPreference {
            store.continuousMicEnabled = false
        }
        cancelUtterance()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        LiveSpeechBridge.setRequest(nil)
        if let engine = audioEngine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .idle
        publishSnapshot()
    }

    // MARK: Dictée d'une phrase

    func startUtterance(mode: DictationMode, allowOnDevice: Bool = true) {
        guard audioEngine?.isRunning == true, let speechRecognizer = recognizer, speechRecognizer.isAvailable else {
            errorMessage = tr("Session micro inactive. Rouvre PixelSwyp.")
            state = .idle
            publishSnapshot()
            return
        }
        cancelUtterance()

        self.mode = mode
        rawText = ""
        cleanedText = ""
        errorMessage = nil

        let id = UUID()
        utteranceID = id

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        let useOnDevice = speechRecognizer.supportsOnDeviceRecognition && allowOnDevice
        if useOnDevice {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request
        LiveSpeechBridge.setRequest(request)
        state = .listening
        publishSnapshot()

        recognitionTask = LiveSpeechBridge.startRecognitionTask(
            recognizer: speechRecognizer,
            request: request
        ) { [weak self] transcript, isFinal, errorCode, errorDescription in
            Task { @MainActor [weak self] in
                guard let self, self.utteranceID == id else { return }
                if let transcript {
                    self.rawText = transcript
                    self.cleanedText = RamblerCleaner.clean(transcript, mode: self.mode)
                    self.publishSnapshot()
                    if isFinal {
                        self.finishUtterance()
                        return
                    }
                }
                if let errorDescription, self.state == .listening || self.state == .processing {
                    if useOnDevice && self.rawText.isEmpty && errorCode != 216 {
                        self.startUtterance(mode: mode, allowOnDevice: false)
                        return
                    }
                    if errorCode != 216 && errorCode != 1110 {
                        self.errorMessage = errorDescription
                    }
                    self.finishUtterance()
                }
            }
        }
    }

    func stopUtterance() {
        guard state == .listening else { return }
        state = .processing
        LiveSpeechBridge.setRequest(nil)
        recognitionRequest?.endAudio()
        publishSnapshot()
        let expected = utteranceID
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, self.utteranceID == expected, self.state == .processing else { return }
            self.finishUtterance()
        }
    }

    func cancelUtterance() {
        utteranceID = nil
        LiveSpeechBridge.setRequest(nil)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        if state == .listening || state == .processing {
            state = audioEngine?.isRunning == true ? .standby : .idle
            publishSnapshot()
        }
    }

    private func finishUtterance() {
        // Même identifiant partout (session, résultat, PendingDictation) : le clavier
        // reconnaît un texte déjà inséré en direct et ne le réinsère pas au retour.
        let finishedID = utteranceID
        utteranceID = nil
        LiveSpeechBridge.setRequest(nil)
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        cleanedText = RamblerCleaner.clean(rawText, mode: mode)
        let finalText = (mode == .verbatim ? rawText : cleanedText).trimmingCharacters(in: .whitespacesAndNewlines)
        if !finalText.isEmpty {
            PendingDictationStore().save(PendingDictation(
                id: finishedID ?? UUID(), text: finalText, rawText: rawText, mode: mode))
        }
        state = audioEngine?.isRunning == true ? .standby : .idle
        publishSnapshot(resultID: finalText.isEmpty ? nil : finishedID)

        if mode == .rambler, !finalText.isEmpty, SettingsStore().load().aiRamblerPolish {
            let capturedRaw = rawText
            let capturedID = finishedID ?? UUID()
            Task { @MainActor [weak self] in
                await self?.polishFinishedUtterance(finalText, raw: capturedRaw, resultID: capturedID)
            }
        }
    }

    private func polishFinishedUtterance(_ text: String, raw: String, resultID: UUID) async {
        // Ne pas écraser une nouvelle dictée déjà démarrée.
        guard utteranceID == nil, state == .standby || state == .idle else { return }
        let settings = SettingsStore().loadForUse()
        let provider = settings.aiProvider
        let model = settings.aiModel(for: provider)
        let key = provider.requiresKey ? APIKeyStore(provider: provider).read() ?? "" : ""
        guard !provider.requiresKey || !key.isEmpty else { return }
        do {
            let polished = try await AIClient.stream(
                provider: provider,
                model: model,
                action: .improve,
                text: text,
                apiKey: key,
                preferences: "Transforme cette dictée vocale française en texte naturel, clair et ponctué. Garde exactement le sens."
            ) { _ in }
            let trimmed = polished.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, utteranceID == nil, state == .standby || state == .idle else { return }
            cleanedText = trimmed
            PendingDictationStore().save(PendingDictation(id: resultID, text: trimmed, rawText: raw, mode: .rambler))
            publishSnapshot(resultID: resultID)
        } catch {
            // Repli silencieux sur le nettoyage local RamblerCleaner déjà publié.
        }
    }

    // MARK: App Group + Darwin

    private func publishSnapshot(resultID: UUID? = nil) {
        store.saveSnapshot(DictationBridgeSnapshot(
            state: state,
            mode: mode,
            rawText: rawText,
            cleanedText: cleanedText,
            errorMessage: errorMessage,
            heartbeat: Date(),
            resultID: resultID,
            sessionID: utteranceID ?? resultID
        ))
    }

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard let self, self.state != .idle else { return }
                self.publishSnapshot()
            }
        }
    }

    /// Appel, Siri, alarme… : iOS interrompt la session audio. À la fin de
    /// l'interruption, si le micro continu est toujours le choix de l'utilisateur,
    /// la session repart en standby pour que la dictée directe reste disponible.
    private func registerInterruptionObserver() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { notification in
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            guard rawType == AVAudioSession.InterruptionType.ended.rawValue,
                  AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
            else { return }
            Task { @MainActor in
                await BackgroundDictationService.shared.resumeContinuousSessionIfNeeded()
            }
        }
    }

    private func registerDarwinObserver() {
        guard !isObservingDarwin else { return }
        isObservingDarwin = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let callback: CFNotificationCallback = { _, _, _, _, _ in
            Task { @MainActor in
                BackgroundDictationService.shared.handleCommandNotification()
            }
        }
        CFNotificationCenterAddObserver(
            center,
            nil,
            callback,
            DictationDarwin.commandName as CFString,
            nil,
            .deliverImmediately
        )
    }

    fileprivate func handleCommandNotification() {
        guard let packet = store.loadCommand(), packet.id != lastCommandID else { return }
        lastCommandID = packet.id
        store.clearCommand()
        switch packet.command {
        case .start:
            startUtterance(mode: packet.mode)
        case .stop:
            stopUtterance()
        case .cancel:
            cancelUtterance()
        case .shutdown:
            stopSession()
        }
    }
}
