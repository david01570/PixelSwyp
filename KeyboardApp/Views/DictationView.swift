import SwiftUI
import UIKit
import SharedKit

/// Écran de dictée vocale Rambler (lancé depuis le bouton Micro du clavier ou depuis l'app).
/// Explique clairement la limite iOS (1 activation pour le micro continu, puis dictée directe
/// dans le clavier sans jamais quitter Messages / WhatsApp / Mail).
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
                VStack(spacing: 16) {
                    // Alerte claire si SideStore/AltStore/Sideloadly n'a pas activé l'App Group.
                    if !AppGroup.isContainerAvailable {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Partage App Group non détecté sur ce profil. Active les App Groups lors de la signature (SideStore / AltStore) pour l’insertion automatique dans le clavier.")
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    // Carte d'état très claire sur le mode direct.
                    HStack(alignment: .top, spacing: 10) {
                        Circle()
                            .fill(service.isSessionActive ? Color.green : Color.orange)
                            .frame(width: 9, height: 9)
                            .padding(.top, 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.isSessionActive
                                 ? tr("Micro direct actif (point vert sur le clavier)")
                                 : tr("Micro direct en veille"))
                                .font(.subheadline.weight(.semibold))
                            Text(service.isSessionActive
                                 ? tr("Reviens dans ta conversation : le point vert sur le micro du clavier veut dire dictée directe, le texte s’insère dans la conversation sans quitter l’app. Le micro continu reste actif jusqu’à ce que tu le coupes toi-même.")
                                 : tr("iOS interdit le micro directement dans un clavier tiers. Active une fois le micro ici : ensuite tu dicteras directement dans ta conversation, sans revenir dans cette app."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(
                        (service.isSessionActive ? Color.green : Color.orange).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )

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

                    if activeMode == .rambler {
                        Toggle(isOn: $settings.aiRamblerPolish) {
                            Label("Affinage IA auto en fin de phrase (\(settings.aiProvider.displayName))", systemImage: "sparkles")
                                .font(.footnote.weight(.medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // Bouton micro central façon Pixel 11 Material 3 Expressive.
                    Button {
                        localError = nil
                        localStatus = nil
                        if isListening {
                            service.stopUtterance()
                            localStatus = tr("Texte sauvegardé. Reviens dans ta conversation : il s’insère tout seul, et les prochaines dictées seront directes (point vert sur le micro).")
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
                                .frame(width: 128, height: 128)
                                .scaleEffect(isListening ? 1.12 : 1.0)
                                .animation(isListening ? .easeInOut(duration: 0.75).repeatForever(autoreverses: true) : .default,
                                           value: isListening)
                            Circle()
                                .fill(isListening ? Color.red : settings.palette.color)
                                .frame(width: 86, height: 86)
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
                        VStack(alignment: .leading, spacing: 8) {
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
                                localStatus = tr("Copié et prêt ! Retourne dans ton app (iOS ne permet pas d’y revenir seul).")
                            }
                        } label: {
                            Label("Copier pour le clavier", systemImage: "doc.on.doc.fill")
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
                        if isListening { service.stopUtterance() }
                        dismiss()
                    }
                }
            }
            .task {
                if autoStart {
                    autoStart = false
                    try? await Task.sleep(for: .milliseconds(250))
                    // Arrivée depuis le micro du clavier (session éteinte) : on démarre
                    // la session ET l'écoute pour cette fois ; ensuite, retour unique
                    // dans la conversation et dictées directes au point vert.
                    let started = await service.startSession(mode: activeMode, startListeningImmediately: true)
                    if started {
                        localStatus = tr("Dicte ici pour cette fois, puis reviens dans ta conversation : les prochaines dictées seront directes.")
                    }
                }
            }
        }
    }

    private var statusText: String? {
        if let localStatus { return localStatus }
        switch service.state {
        case .listening: return tr("Écoute en direct…")
        case .processing: return tr("Finalisation…")
        case .standby: return displayedText.isEmpty ? tr("Micro continu actif · prêt à écouter.") : tr("Texte sauvegardé et copié.")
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
                localStatus = tr("Texte sublimé, copié et prêt !")
            }
        } catch {
            localError = error.localizedDescription
        }
    }
}
