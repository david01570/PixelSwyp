import SwiftUI
import UIKit
import SharedKit

/// Écran de dictée vocale Rambler (lancé depuis le bouton Micro du clavier ou depuis l'app).
/// Pilote directement `BackgroundDictationService.shared` :
/// - Auto-sauvegarde dès la fin de phrase → insertion automatique au retour dans Messages.
/// - Maintient la session micro prête en arrière-plan (30 min max) → les dictées suivantes
///   se font EN DIRECT depuis le clavier PixelSwyp sans quitter l'app !
struct DictationView: View {
    @Binding var settings: KeyboardSettings
    @Bindable private var service = BackgroundDictationService.shared
    @State private var autoStart: Bool
    @State private var isPolishing = false
    @State private var polishedOverride: String?
    @State private var localError: String?
    @State private var localStatus: String?
    @State private var activeMode: DictationMode
    @Environment(\.dismiss) private var dismiss

    init(settings: Binding<KeyboardSettings>, autoStart: Bool = false) {
        self._settings = settings
        self._autoStart = State(initialValue: autoStart)
        self._activeMode = State(initialValue: settings.wrappedValue.dictationMode)
    }

    private var displayedText: String {
        if let polishedOverride, !polishedOverride.isEmpty { return polishedOverride }
        let preferred = activeMode == .verbatim ? service.rawText : service.cleanedText
        return preferred.isEmpty ? service.rawText : preferred
    }

    private var isListening: Bool {
        service.state == .listening || service.state == .processing
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Badge de statut du mode continu (dictée directe dans le clavier).
                    if service.isSessionActive {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 9, height: 9)
                            Text("Micro direct prêt · Reviens dans ton app pour dicter depuis le clavier")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Picker("Mode", selection: $activeMode) {
                        ForEach(DictationMode.allCases) { mode in
                            Text(mode.shortTitle).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: activeMode) {
                        settings.dictationMode = activeMode
                    }

                    Text(activeMode.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    // Bouton micro central façon Pixel 11 Material 3 Expressive.
                    Button {
                        localError = nil
                        localStatus = nil
                        if isListening {
                            service.stopUtterance()
                            localStatus = tr("Enregistré ! Reviens dans ton app, le texte s’insère tout seul.")
                        } else {
                            polishedOverride = nil
                            Task {
                                _ = await service.startSession(mode: activeMode, startListeningImmediately: true)
                            }
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(isListening ? Color.red.opacity(0.18) : settings.palette.color.opacity(0.16))
                                .frame(width: 132, height: 132)
                                .scaleEffect(isListening ? 1.12 : 1.0)
                                .animation(isListening ? .easeInOut(duration: 0.75).repeatForever(autoreverses: true) : .default,
                                           value: isListening)
                            Circle()
                                .fill(isListening ? Color.red : settings.palette.color)
                                .frame(width: 88, height: 88)
                            Image(systemName: isListening ? "stop.fill" : "mic.fill")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isListening ? tr("Arrêter la dictée") : tr("Démarrer la dictée"))

                    if let status = statusText {
                        Label(status, systemImage: displayedText.isEmpty ? "waveform" : "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(displayedText.isEmpty ? Color.secondary : Color.green)
                            .multilineTextAlignment(.center)
                    }

                    if let error = localError ?? service.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    if !displayedText.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(activeMode == .rambler ? tr("Texte Rambler prêt") : tr("Transcription brute"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(displayedText)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color(uiColor: .secondarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                            if activeMode == .rambler && !service.rawText.isEmpty && service.rawText != service.cleanedText {
                                Text("Brut : \(service.rawText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        Button {
                            if isListening { service.stopUtterance() }
                            let finalText = displayedText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !finalText.isEmpty {
                                PendingDictationStore().save(PendingDictation(text: finalText, rawText: service.rawText, mode: activeMode))
                                UIPasteboard.general.string = finalText
                                localStatus = tr("Sauvegardé ! Touche ◀ en haut à gauche : le texte s’insère tout seul.")
                            }
                        } label: {
                            Label("Valider et revenir à l’app", systemImage: "arrow.uturn.left.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(settings.palette.color)
                        .disabled(displayedText.isEmpty)

                        if activeMode == .rambler && !displayedText.isEmpty {
                            Button {
                                Task { await polishWithAI() }
                            } label: {
                                if isPolishing {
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
                            .disabled(isPolishing || isListening)
                        }

                        if service.isSessionActive {
                            Button(role: .destructive) {
                                service.stopSession()
                                localStatus = tr("Micro continu désactivé.")
                            } label: {
                                Label("Couper le micro continu", systemImage: "mic.slash")
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                            }
                            .buttonStyle(.bordered)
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
                        // Ne coupe PAS la session continue si l'utilisateur ferme simplement la feuille.
                        if isListening { service.stopUtterance() }
                        dismiss()
                    }
                }
            }
            .task {
                if autoStart {
                    autoStart = false
                    try? await Task.sleep(for: .milliseconds(250))
                    _ = await service.startSession(mode: activeMode, startListeningImmediately: true)
                }
            }
        }
    }

    private var statusText: String? {
        if let localStatus { return localStatus }
        switch service.state {
        case .listening: return tr("Écoute en direct…")
        case .processing: return tr("Finalisation…")
        case .standby: return displayedText.isEmpty ? tr("Prêt à écouter.") : tr("Texte sauvegardé ! Reviens dans ton app pour l’insertion auto.")
        case .idle, .error: return nil
        }
    }

    private func polishWithAI() async {
        let trimmed = displayedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let provider = settings.aiProvider
        let model = settings.aiModel(for: provider)
        let key = provider.requiresKey ? APIKeyStore(provider: provider).read() ?? "" : ""
        guard !provider.requiresKey || !key.isEmpty else {
            localError = tr("Ajoute une clé \(provider.displayName) dans Actions IA pour le mode Rambler IA.")
            return
        }
        isPolishing = true
        localError = nil
        defer { isPolishing = false }
        do {
            let result = try await AIClient.stream(
                provider: provider,
                model: model,
                action: .improve,
                text: trimmed,
                apiKey: key,
                preferences: "Transforme cette dictée vocale française en texte naturel, clair et ponctué. Supprime toute hésitation."
            ) { _ in }
            if !result.isEmpty {
                polishedOverride = result
                PendingDictationStore().save(PendingDictation(text: result, rawText: service.rawText, mode: activeMode))
                UIPasteboard.general.string = result
                localStatus = tr("Texte sublimé et prêt à être inséré automatiquement !")
            }
        } catch {
            localError = error.localizedDescription
        }
    }
}
