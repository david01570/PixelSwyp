import SwiftUI
import Speech
import AVFoundation
import UIKit
import SharedKit

/// Contrôleur de dictée vocale intelligente « Rambler » (façon Pixel 11 / PixelBoard, en français).
/// Utilise SFSpeechRecognizer (on-device si disponible) puis le moteur `RamblerCleaner`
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

    @ObservationIgnored private let audioEngine = AVAudioEngine()
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))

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

    func startRecording(allowNetworkFallback: Bool = true) async {
        errorMessage = nil
        statusMessage = tr("Préparation du micro…")
        savedForKeyboard = false

        let speechAuthorized = await requestSpeechPermission()
        guard speechAuthorized else {
            errorMessage = tr("Autorisation de reconnaissance vocale refusée. Active-la dans Réglages › PixelSwyp.")
            statusMessage = nil
            return
        }
        let micAuthorized = await requestMicPermission()
        guard micAuthorized else {
            errorMessage = tr("Autorisation micro refusée. Active-la dans Réglages › PixelSwyp.")
            statusMessage = nil
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = tr("La dictée vocale française est momentanément indisponible.")
            statusMessage = nil
            return
        }

        stopRecording()
        rawTranscript = ""
        cleanedTranscript = ""

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            let useOnDevice = recognizer.supportsOnDeviceRecognition && allowNetworkFallback
            if useOnDevice {
                request.requiresOnDeviceRecognition = true
                statusMessage = tr("Écoute sur l’iPhone (hors ligne)…")
            } else {
                statusMessage = tr("Écoute en cours…")
            }
            recognitionRequest = request

            Self.installAudioTap(on: audioEngine, request: request)

            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let transcript = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let nsError = error as NSError?
                let errorCode = nsError?.code
                let errorDescription = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let transcript {
                        self.rawTranscript = transcript
                        self.recomputeCleaned()
                        if isFinal {
                            self.stopRecording()
                        }
                    }
                    if let errorDescription, self.isRecording {
                        // Si le modèle hors ligne français n'est pas encore téléchargé, bascule automatique en ligne.
                        if useOnDevice && self.rawTranscript.isEmpty && errorCode != 216 {
                            self.stopRecording()
                            await self.startRecording(allowNetworkFallback: false)
                            return
                        }
                        // Code 216/1110 = annulation normale ou silence court.
                        if errorCode != 216 && errorCode != 1110 {
                            self.errorMessage = errorDescription
                        }
                        self.stopRecording()
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
            stopRecording()
        }
    }

    private nonisolated static func installAudioTap(on engine: AVAudioEngine, request: SFSpeechAudioBufferRecognitionRequest) {
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    func stopRecording() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecording = false
        statusMessage = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        recomputeCleaned()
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

    private func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private func requestMicPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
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
            .onAppear {
                if autoStart {
                    autoStart = false
                    Task { await dictation.startRecording() }
                }
            }
            .onDisappear {
                dictation.stopRecording()
            }
        }
    }
}
