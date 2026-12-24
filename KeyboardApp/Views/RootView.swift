import SwiftUI
import UIKit
import SharedKit

/// Accueil : état du clavier, puis les réglages regroupés comme dans l'app Réglages
/// (une ligne par thème avec sa valeur actuelle), et une zone d'essai.
struct RootView: View {
    @State private var model = SettingsViewModel()
    @State private var testText = ""
    @State private var lastSeen = AppGroup.keyboardLastSeen
    @State private var hasGIFKey = false
    @Bindable private var studio = ImageStudioRoute.shared
    @Bindable private var dictationRoute = DictationRoute.shared
    private var cloud = CloudSyncCenter.shared
    @State private var showsSetup = false
    @FocusState private var testing: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    /// Le clavier s'est déjà affiché avec l'Accès complet.
    private var isKeyboardActive: Bool { lastSeen != nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                list
                    .safeAreaPadding(.bottom, testing ? 12 : 0)
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                        guard testing else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            scroll.scrollTo("essai", anchor: .bottom)
                        }
                    }
            }
            // Titre porté par l'en-tête (« PixelSwyp » une seule fois) ; reste le titre de retour.
            .navigationTitle("PixelSwyp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsSetup = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("Activer le clavier")
                }
            }
            .sheet(isPresented: $studio.presented) {
                DirectImageStudio(studio: PictureStudio(provider: model.settings.imageProvider))
            }
            .sheet(isPresented: $dictationRoute.presented) {
                DictationView(settings: $model.settings, autoStart: dictationRoute.autoStart)
            }
            .sheet(isPresented: $showsSetup) { setupSheet }
            .onChange(of: model.settings) {
                model.save()
            }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    refresh()
                    cloud.sync()
                    // Micro continu activé par l'utilisateur puis app tuée par iOS :
                    // la session repart en standby dès le retour au premier plan,
                    // pour que la dictée reste directe dans les conversations.
                    Task { await BackgroundDictationService.shared.resumeContinuousSessionIfNeeded() }
                } else if scenePhase == .background {
                    cloud.send()
                }
            }
            // Réglages arrivés d'iCloud : relus pour ne pas les écraser avec ceux gardés en mémoire.
            .onChange(of: cloud.revision) { model.reload() }
            .onAppear {
                refresh()
                Task { await BackgroundDictationService.shared.resumeContinuousSessionIfNeeded() }
            }
        }
        // Faire défiler ferme le clavier, sur tous les écrans (accueil, clés API, snippets, données).
        .scrollDismissesKeyboard(.immediately)
        .environment(\.locale, AppLanguage.locale(for: model.settings.menuLanguage))
    }

    private func refresh() {
        model.refreshCounts()
        lastSeen = AppGroup.keyboardLastSeen
        hasGIFKey = GIFClient.keyStore.hasKey
    }

    private var list: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            if !isKeyboardActive {
                setupSection
            }

            Section("Clavier") {
                NavigationLink {
                    AppearanceSettings(settings: $model.settings)
                } label: {
                    SettingsRow(title: tr("Apparence"), symbol: "paintpalette.fill", color: .indigo,
                                value: model.settings.palette.title)
                }
                NavigationLink {
                    LayoutSettingsView(settings: $model.settings)
                } label: {
                    SettingsRow(title: tr("Disposition"), symbol: "keyboard", color: .blue,
                                value: model.settings.layout.displayName)
                }
                NavigationLink {
                    TypingSettingsView(settings: $model.settings)
                } label: {
                    SettingsRow(title: tr("Frappe"), symbol: "hand.tap.fill", color: .orange,
                                value: model.settings.swipeEnabled ? tr("Swipe activé") : nil)
                }
                NavigationLink {
                    SuggestionSettingsView(settings: $model.settings)
                } label: {
                    SettingsRow(title: tr("Suggestions"), symbol: "text.badge.checkmark", color: .green,
                                value: model.settings.predictionsEnabled ? tr("Activées") : tr("Désactivées"))
                }
            }

            Section {
                Button { dictationRoute.open(autoStart: false) } label: {
                    SettingsRow(title: tr("Dictée Rambler"), symbol: "waveform.and.mic", color: .blue,
                                value: model.settings.dictationMode.shortTitle)
                }
                .foregroundStyle(.primary)
                NavigationLink {
                    ClipboardSettingsView(settings: $model.settings)
                } label: {
                    SettingsRow(title: tr("Presse-papiers"), symbol: "doc.on.clipboard.fill", color: .teal,
                                value: clipboardSummary)
                }
                NavigationLink {
                    SnippetsView(expansion: $model.settings.snippetExpansionEnabled)
                        .onDisappear { model.refreshCounts() }
                } label: {
                    SettingsRow(title: tr("Snippets"), symbol: "text.quote", color: .purple,
                                value: "\(model.snippetCount)")
                }
                NavigationLink {
                    AIKeyView(settings: $model.settings)
                } label: {
                    SettingsRow(title: tr("Actions IA"), symbol: "sparkles", color: .indigo,
                                value: model.settings.aiProvider.displayName)
                }
                Button { studio.presented = true } label: {
                    SettingsRow(title: tr("Créer une image"), symbol: "photo.badge.plus", color: .purple,
                                value: model.settings.imageProvider.rawValue)
                }
                .foregroundStyle(.primary)
                NavigationLink {
                    GIFKeyView()
                        .onDisappear { hasGIFKey = GIFClient.keyStore.hasKey }
                } label: {
                    SettingsRow(title: "GIF", symbol: "photo.on.rectangle.angled", color: .pink,
                                value: hasGIFKey ? "KLIPY" : tr("Pas de clé"))
                }
            } header: {
                Text("Outils")
            } footer: {
                Text("Personnalise les boutons du clavier dans Apparence › Barre et outils.")
            }

            Section {
                NavigationLink {
                    DataView { model.reload() }
                        .onDisappear { model.refreshCounts() }
                } label: {
                    SettingsRow(title: tr("Données"), symbol: "externaldrive.fill", color: .gray)
                }
            } footer: {
                Text("Mots appris, historique, sauvegarde et remise à zéro.")
            }

            Section("Essai") {
                TextField("Tape ici pour essayer PixelSwyp", text: $testText, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($testing)
                    .id("essai")
            }
        }
        .listStyle(.insetGrouped)
    }

    private var clipboardSummary: String {
        guard model.settings.clipboardHistoryEnabled else { return tr("Désactivé") }
        let days = model.settings.clipboardRetentionDays
        return days == 0 ? tr("Activé") : tr("\(days) j")
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 14) {
            Image("SwypMark").resizable()
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text("PixelSwyp")
                    .font(.largeTitle.weight(.bold))
                statusChip
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private var statusChip: some View {
        HStack(spacing: 6) {
            Circle().fill(lastSeen == nil ? .orange : .green).frame(width: 8, height: 8)
            if let lastSeen {
                Text("Actif · Accès complet · \(lastSeen, format: .relative(presentation: .named))")
            } else {
                Text("Pas encore détecté")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    // MARK: Activation

    private var setupSection: some View {
        Section {
            setupSteps
            Button {
                openSettings()
            } label: {
                Label("Ouvrir les Réglages", systemImage: "gear")
            }
        } header: {
            Text("Activer le clavier")
        } footer: {
            Text("Cette section disparaît dès que PixelSwyp a servi avec l'Accès complet. Elle reste accessible avec ? en haut à droite.")
        }
    }

    private var setupSteps: some View {
        VStack(alignment: .leading, spacing: 12) {
            step(1, tr("Ouvre Réglages › PixelSwyp › Claviers."))
            step(2, tr("Active « PixelSwyp », puis « Autoriser l'accès complet »."))
            step(3, tr("Dans un champ de texte, maintiens 🌐 et choisis PixelSwyp."))
        }
        .padding(.vertical, 6)
    }

    private var setupSheet: some View {
        NavigationStack {
            List {
                Section {
                    setupSteps
                } footer: {
                    Text("L'accès complet sert à partager les réglages avec le clavier, à l'haptique, au presse-papiers, aux snippets, à l'IA, à la dictée Rambler et aux GIF. Sans lui, PixelSwyp fonctionne en mode simple.")
                }
                Section {
                    Button {
                        openSettings()
                    } label: {
                        Label("Ouvrir les Réglages", systemImage: "gear")
                    }
                }
            }
            .navigationTitle("Activer le clavier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { showsSetup = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.footnote.bold())
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
            Text(text)
        }
    }
}

#Preview {
    RootView()
}
