import SwiftUI
import Speech
import AVFoundation
import UIKit
import SharedKit

/// Pont Objective-C strictement `nonisolated` pour Speech & AVAudioEngine.
/// Indispensable en Swift 6 : toute closure créée dans une classe `@MainActor`
/// hérite de l'isolation MainActor et déclenche `dispatch_assert_queue_fail`
/// (crash instantané SIGTRAP) dès qu'iOS l'appelle sur une file audio ou TCC.
private enum SpeechBridge {
    static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func hasValidInputFormat(on engine: AVAudioEngine) -> Bool {
        let inputNode = engine.inputNode
        let outputFormat = inputNode.outputFormat(forBus: 0)
        let inputFormat = inputNode.inputFormat(forBus: 0)
        return (outputFormat.sampleRate > 0 && outputFormat.channelCount > 0)
            || (inputFormat.sampleRate > 0 && inputFormat.channelCount > 0)
    }

    static func installAudioTap(
        on engine: AVAudioEngine,
        request: SFSpeechAudioBufferRecognitionRequest
    ) -> Bool {
        let inputNode = engine.inputNode
        let outputFormat = inputNode.outputFormat(forBus: 0)
        let inputFormat = inputNode.inputFormat(forBus: 0)
        let format: AVAudioFormat
        if outputFormat.sampleRate > 0 && outputFormat.channelCount > 0 {
            format = outputFormat
        } else if inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 {
            format = inputFormat
        } else {
            return false
        }
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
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

/// Contrôleur de dictée vocale intelligente « Rambler » (façon Pixel 11 / PixelBoard, en français).
/// Utilise SFSpeechRecognizer (on-device si disponible, avec bascule auto en ligne) puis `RamblerCleaner`
/// et optionnellement une passe d'amélioration IA (Apple Intelligence / Claude / OpenAI / DeepSeek).
@MainActor
@Observable
final class RamblerDictationController {
    var mode: DictationMode
    var useAI: Bool
    var rawTranscript = ""
    var cleanedTranscript = ""
    var isRecording = false
    var isPolishing = false
    var statusMessage: String?
    var errorMessage: String?
    var savedForKeyboard = false

    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var currentSessionID: UUID?

    init(settings: KeyboardSettings) {
        self.mode = settings.dictationMode
        self.useAI = settings.aiRamblerPolish
    }

    func recomputeCleaned() {
        cleanedTranscript = RamblerCleaner.clean(rawTranscript, mode: mode)
    }

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            Task { await startRecording() }
        }
    }

    func startRecording(allowOnDevice: Bool = true) async {
        errorMessage = nil
        statusMessage = tr("Préparation du micro…")
        savedForKeyboard = false

        // 1. Permission micro (API async native iOS 17+, hors MainActor trap).
        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            errorMessage = tr("Autorisation micro refusée. Active-la dans Réglages › PixelSwyp.")
            statusMessage = nil
            return
        }

        // 2. Permission reconnaissance vocale (via pont `nonisolated`).
        let speechStatus = await SpeechBridge.requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            errorMessage = tr("Autorisation de reconnaissance vocale refusée. Active-la dans Réglages › PixelSwyp.")
            statusMessage = nil
            return
        }

        // 3. Initialisation paresseuse (évite tout crash avant permissions).
        let speechRecognizer = recognizer ?? SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
        recognizer = speechRecognizer
        guard let speechRecognizer, speechRecognizer.isAvailable else {
            errorMessage = tr("La dictée vocale française est momentanément indisponible.")
            statusMessage = nil
            return
        }

        stopRecording(resetTranscript: false)
        rawTranscript = ""
        cleanedTranscript = ""

        let sessionID = UUID()
        currentSessionID = sessionID

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            // Laisse un court délai au matériel audio après activation à froid.
            let engine = AVAudioEngine()
            audioEngine = engine
            if !SpeechBridge.hasValidInputFormat(on: engine) {
                try? await Task.sleep(for: .milliseconds(150))
                guard currentSessionID == sessionID else { return }
            }

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            let useOnDevice = speechRecognizer.supportsOnDeviceRecognition && allowOnDevice
            if useOnDevice {
                request.requiresOnDeviceRecognition = true
                statusMessage = tr("Écoute sur l’iPhone (hors ligne)…")
            } else {
                statusMessage = tr("Écoute en cours…")
            }
            recognitionRequest = request

            // Installe réellement le tap sur la requête active.
            guard SpeechBridge.installAudioTap(on: engine, request: request) else {
                errorMessage = tr("Entrée audio indisponible. Vérifie qu’aucune autre app n’utilise le micro.")
                statusMessage = nil
                stopRecording(resetTranscript: false)
                return
            }

            engine.prepare()
            try engine.start()
            isRecording = true

            recognitionTask = SpeechBridge.startRecognitionTask(
                recognizer: speechRecognizer,
                request: request
            ) { [weak self] transcript, isFinal, errorCode, errorDescription in
                Task { @MainActor [weak self] in
                    guard let self, self.currentSessionID == sessionID else { return }
                    if let transcript {
                        self.rawTranscript = transcript
                        self.recomputeCleaned()
                        if isFinal {
                            self.stopRecording(resetTranscript: false)
                        }
                    }
                    if let errorDescription, self.isRecording {
                        // Si le modèle hors ligne français n'est pas encore téléchargé, bascule auto en ligne.
                        if useOnDevice && self.rawTranscript.isEmpty && errorCode != 216 {
                            self.stopRecording(resetTranscript: false)
                            await self.startRecording(allowOnDevice: false)
                            return
                        }
                        // Code 216/1110 = annulation normale ou silence court.
                        if errorCode != 216 && errorCode != 1110 {
                            self.errorMessage = errorDescription
                        }
                        self.stopRecording(resetTranscript: false)
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
            stopRecording(resetTranscript: false)
        }
    }

    func stopRecording(resetTranscript: Bool = false) {
        currentSessionID = nil
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecording = false
        if statusMessage != nil && !savedForKeyboard {
            statusMessage = nil
        }
        if resetTranscript {
            rawTranscript = ""
            cleanedTranscript = ""
        } else {
            recomputeCleaned()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func polishWithAI(settings: KeyboardSettings) async {
        let source = cleanedTranscript.isEmpty ? rawTranscript : cleanedTranscript
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let provider = settings.aiProvider
        let model = settings.aiModel(for: provider)
        let key = provider.requiresKey ? APIKeyStore(provider: provider).read() ?? "" : ""
        guard !provider.requiresKey || !key.isEmpty else {
            errorMessage = tr("Ajoute une clé \(provider.displayName) dans Actions IA pour le mode Rambler IA.")
            return
        }
        isPolishing = true
        errorMessage = nil
        defer { isPolishing = false }
        do {
            let result = try await AIClient.stream(
                provider: provider,
                model: model,
                action: .improve,
                text: trimmed,
                apiKey: key,
                preferences: "Transforme cette dictée vocale française en texte naturel, clair et ponctué. Supprime toute hésitation."
            ) { [weak self] partial in
                self?.cleanedTranscript = partial
            }
            if !result.isEmpty {
                cleanedTranscript = result
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveForKeyboard() {
        let finalText = (mode == .verbatim ? rawTranscript : cleanedTranscript).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else { return }
        PendingDictationStore().save(PendingDictation(text: finalText, rawText: rawTranscript, mode: mode))
        UIPasteboard.general.string = finalText
        savedForKeyboard = true
        statusMessage = tr("Prêt ! Reviens dans ton app puis touche la pastille en haut du clavier.")
    }
}

/// Écran de dictée vocale Rambler (lancé depuis le bouton Micro du clavier ou depuis l'app).
struct DictationView: View {
    @Binding var settings: KeyboardSettings
    @State private var dictation: RamblerDictationController
    @State private var autoStart: Bool
    @Environment(\.dismiss) private var dismiss

    init(settings: Binding<KeyboardSettings>, autoStart: Bool = false) {
        self._settings = settings
        self._dictation = State(initialValue: RamblerDictationController(settings: settings.wrappedValue))
        self._autoStart = State(initialValue: autoStart)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Picker("Mode", selection: $dictation.mode) {
                        ForEach(DictationMode.allCases) { mode in
                            Text(mode.shortTitle).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: dictation.mode) {
                        settings.dictationMode = dictation.mode
                        dictation.recomputeCleaned()
                    }

                    Text(dictation.mode.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    // Bouton micro central façon Pixel 11 Material 3 Expressive.
                    Button {
                        dictation.toggleRecording()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(dictation.isRecording ? Color.red.opacity(0.18) : settings.palette.color.opacity(0.16))
                                .frame(width: 132, height: 132)
                                .scaleEffect(dictation.isRecording ? 1.12 : 1.0)
                                .animation(dictation.isRecording ? .easeInOut(duration: 0.75).repeatForever(autoreverses: true) : .default,
                                           value: dictation.isRecording)
                            Circle()
                                .fill(dictation.isRecording ? Color.red : settings.palette.color)
                                .frame(width: 88, height: 88)
                            Image(systemName: dictation.isRecording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dictation.isRecording ? tr("Arrêter la dictée") : tr("Démarrer la dictée"))

                    if let status = dictation.statusMessage {
                        Label(status, systemImage: dictation.savedForKeyboard ? "checkmark.circle.fill" : "waveform")
                            .font(.subheadline)
                            .foregroundStyle(dictation.savedForKeyboard ? .green : .secondary)
                            .multilineTextAlignment(.center)
                    }

                    if let error = dictation.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    // Aperçu résultat nettoyé.
                    if !dictation.cleanedTranscript.isEmpty || !dictation.rawTranscript.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(dictation.mode == .rambler ? tr("Texte Rambler prêt") : tr("Transcription brute"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(dictation.mode == .verbatim ? dictation.rawTranscript : dictation.cleanedTranscript)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color(uiColor: .secondarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                            if dictation.mode == .rambler && dictation.rawTranscript != dictation.cleanedTranscript {
                                Text("Brut : \(dictation.rawTranscript)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Actions.
                    VStack(spacing: 10) {
                        Button {
                            dictation.stopRecording()
                            dictation.saveForKeyboard()
                        } label: {
                            Label("Prêt à insérer dans le clavier", systemImage: "arrow.uturn.left.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(settings.palette.color)
                        .disabled(dictation.rawTranscript.isEmpty && dictation.cleanedTranscript.isEmpty)

                        if dictation.mode == .rambler && !(dictation.cleanedTranscript.isEmpty && dictation.rawTranscript.isEmpty) {
                            Button {
                                Task { await dictation.polishWithAI(settings: settings) }
                            } label: {
                                if dictation.isPolishing {
                                    ProgressView()
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                } else {
                                    Label("Sublimer avec l’IA (\(settings.aiProvider.displayName))", systemImage: "sparkles")
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(dictation.isPolishing || dictation.isRecording)
                        }
                    }
                }
                .padding(20)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Dictée Rambler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") {
                        dictation.stopRecording()
                        dismiss()
                    }
                }
            }
            .task {
                if autoStart {
                    autoStart = false
                    // Laisse la feuille modale finir sa transition avant les alertes de permissions.
                    try? await Task.sleep(for: .milliseconds(250))
                    await dictation.startRecording()
                }
            }
            .onDisappear {
                dictation.stopRecording()
            }
        }
    }
}
