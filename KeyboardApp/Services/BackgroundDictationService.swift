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
/// Une fois activé, il maintient la session audio en arrière-plan (avec expiration auto 30 min)
/// pour permettre au clavier de dicter en direct SANS quitter Messages / WhatsApp / Mail.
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
    @ObservationIgnored private var idleTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var utteranceID: UUID?
    @ObservationIgnored private var lastCommandID: UUID?
    @ObservationIgnored private var isObservingDarwin = false

    private static let idleTimeout: Duration = .seconds(30 * 60)

    private init() {
        registerDarwinObserver()
    }

    // MARK: Session continue

    func startSession(mode: DictationMode, startListeningImmediately: Bool = false) async -> Bool {
        self.mode = mode
        errorMessage = nil

        if audioEngine?.isRunning == true {
            resetIdleTimer()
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
                stopSession()
                return false
            }

            engine.prepare()
            try engine.start()

            state = .standby
            startHeartbeat()
            resetIdleTimer()
            publishSnapshot()

            if startListeningImmediately {
                startUtterance(mode: mode)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            state = .error
            publishSnapshot()
            stopSession()
            return false
        }
    }

    func stopSession() {
        cancelUtterance()
        heartbeatTask?.cancel()
        heartbeatTask = nil
        idleTimeoutTask?.cancel()
        idleTimeoutTask = nil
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
        resetIdleTimer()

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
        utteranceID = nil
        LiveSpeechBridge.setRequest(nil)
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        cleanedText = RamblerCleaner.clean(rawText, mode: mode)
        let finalText = (mode == .verbatim ? rawText : cleanedText).trimmingCharacters(in: .whitespacesAndNewlines)
        let resultID = finalText.isEmpty ? nil : UUID()
        if !finalText.isEmpty {
            PendingDictationStore().save(PendingDictation(text: finalText, rawText: rawText, mode: mode))
        }
        state = audioEngine?.isRunning == true ? .standby : .idle
        publishSnapshot(resultID: resultID)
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
            resultID: resultID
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

    private func resetIdleTimer() {
        idleTimeoutTask?.cancel()
        idleTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.idleTimeout)
            guard !Task.isCancelled, let self else { return }
            if self.state == .standby {
                self.stopSession()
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
