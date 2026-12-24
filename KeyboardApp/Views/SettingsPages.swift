import SwiftUI
import SharedKit

/// Pastille d'icône colorée, comme dans l'app Réglages.
struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.gradient))
    }
}

/// Ligne de l'accueil : icône, titre, valeur actuelle à droite.
struct SettingsRow: View {
    let title: String
    let symbol: String
    let color: Color
    var value: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            Text(title)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: Pages

/// Disposition et touches visibles.
struct LayoutSettingsView: View {
    @Binding var settings: KeyboardSettings
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        Form {
            Section {
                Picker("Disposition", selection: $settings.layout) {
                    ForEach(KeyboardLayoutType.allCases) { layout in
                        Text(layout.displayName).tag(layout)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Disposition")
            }

            Section {
                ForEach(Language.allCases, id: \.self) { language in
                    Toggle(language.displayName.localizedCapitalized, isOn: Binding(
                        get: { settings.languages.contains(language) },
                        set: { settings.setLanguage(language, active: $0) }
                    ))
                    .disabled(settings.languages == [language])
                }
            } header: {
                Text("Langues de frappe")
            } footer: {
                Text("Swyp reconnaît la langue pendant la frappe, parmi celles qui sont activées. Moins il y en a, plus la détection est sûre.")
            }

            Section {
                Picker("Langue des menus", selection: $settings.menuLanguage) {
                    Text("Automatique").tag(Language?.none)
                    ForEach(Language.allCases, id: \.self) { language in
                        Text(verbatim: language.displayName.localizedCapitalized).tag(Language?.some(language))
                    }
                }
            } footer: {
                Text("Pour l'app et le clavier. Automatique : la langue de l'iPhone.")
            }

            Section {
                Toggle(isOn: $settings.numberRow) {
                    Label("Rangée de chiffres", systemImage: "number")
                }
                if isPhone {
                    Toggle(isOn: $settings.showsPeriodKey) {
                        Label("Touche point", systemImage: "smallcircle.fill.circle")
                    }
                }
                if KeyMetrics.usesModernStyle, isPhone {
                    Toggle(isOn: $settings.showsEmojiKey) {
                        Label("Touche emoji", systemImage: "face.smiling")
                    }
                }
            } header: {
                Text("Touches")
            } footer: {
                Text("Rangée de chiffres : 1 à 0 au-dessus des lettres. Touche point : « . » à droite de l'espace, appui long pour , ? ! … ' : ; Sans touche emoji, la barre d'espace est plus large ; les emojis restent dans Outils.")
            }
        }
        .navigationTitle("Disposition")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Comportement de la frappe.
struct TypingSettingsView: View {
    @Binding var settings: KeyboardSettings

    var body: some View {
        Form {
            Section {
                Toggle("Majuscule automatique", isOn: $settings.autoCapitalization)
                Toggle("Double espace → « . »", isOn: $settings.doubleSpacePeriod)
                Toggle("Écriture gestuelle (swipe)", isOn: $settings.swipeEnabled)
                Toggle("Glisser haut pour ponctuation / accents", isOn: $settings.punctuationFlickEnabled)
                Toggle("Correction auto des accents FR", isOn: $settings.autoFrenchAccents)
                Toggle("Glisser gauche sur ⌫ (effacer mot)", isOn: $settings.backspaceSwipeDelete)
                Toggle("Indices chiffres sur AZERTY", isOn: $settings.numberHintsEnabled)
                Toggle("Bouton Micro Rambler", isOn: $settings.showsDictationButton)
                Toggle("Insertion auto au retour", isOn: $settings.autoInsertDictation)
                Toggle("Dictée directe dans le clavier", isOn: $settings.liveInlineDictation)
                Toggle("Affinage IA auto après dictée", isOn: $settings.aiRamblerPolish)
                Toggle("Aperçu des touches", isOn: $settings.keyPreviewEnabled)
            } header: {
                Text("Saisie")
            }

            Section {
                Toggle("Retour haptique", isOn: $settings.hapticsEnabled)
                Toggle("Son des touches", isOn: $settings.soundEnabled)
            } header: {
                Text("Vibration et son")
            } footer: {
                Text("La vibration du trackpad (appui long sur espace) reste active, comme sur le clavier Apple. L'haptique et le son nécessitent l'Accès complet : c'est une règle d'iOS.")
            }
        }
        .navigationTitle("Frappe")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Suggestions, autocorrection, apprentissage.
struct SuggestionSettingsView: View {
    @Binding var settings: KeyboardSettings

    var body: some View {
        Form {
            Section {
                Toggle("Barre de suggestions", isOn: $settings.predictionsEnabled)
                Toggle("Correction automatique", isOn: $settings.autocorrectionEnabled)
                Toggle("Suggestions grammaticales", isOn: $settings.grammarEnabled)
                    .disabled(!settings.predictionsEnabled)
                Toggle("Apprendre mes mots", isOn: $settings.learningEnabled)
            } footer: {
                Text("Après une pause, touche la suggestion marquée ✓ pour corriger le dernier mot en français, en anglais ou en espagnol. Swyp utilise des règles locales et, si disponible, Apple Intelligence sur l’iPhone. Retour arrière annule la correction. Retrouve tes mots appris dans Données › Mots appris.")
            }
        }
        .navigationTitle("Suggestions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Historique du presse-papiers.
struct ClipboardSettingsView: View {
    @Binding var settings: KeyboardSettings

    var body: some View {
        Form {
            Section {
                Toggle("Historique du presse-papiers", isOn: $settings.clipboardHistoryEnabled)
            } footer: {
                Text("Les 50 dernières copies et tous les favoris restent sur cet appareil. Les dossiers regroupent les copies sans changer leur durée de conservation.")
            }

            Section {
                Toggle("Nettoyer le texte au collage", isOn: $settings.clipboardClean)
                Toggle("Enregistrer les images", isOn: $settings.clipboardImages)
            } footer: {
                Text("Le nettoyage retire les espaces parasites et les caractères invisibles courants. Il préserve le code et les liens. Les images jusqu’à 4 Mo sont conservées localement sans analyse de leur contenu sensible.")
            }
            .disabled(!settings.clipboardHistoryEnabled)

            Section {
                Picker("Effacement automatique", selection: $settings.clipboardRetentionDays) {
                    Text("Après 1 jour").tag(1)
                    Text("Après 7 jours").tag(7)
                    Text("Après 30 jours").tag(30)
                    Text("Jamais").tag(0)
                }
                Toggle("Ignorer les contenus sensibles", isOn: $settings.clipboardExcludesSensitive)
            } footer: {
                Text("Contenus sensibles : codes, mots de passe, cartes bancaires, IBAN. Si iOS demande l'autorisation de coller : Réglages › Swyp › Coller depuis d'autres apps › Autoriser.")
            }
            .disabled(!settings.clipboardHistoryEnabled)
        }
        .navigationTitle("Presse-papiers")
        .navigationBarTitleDisplayMode(.inline)
    }
}
