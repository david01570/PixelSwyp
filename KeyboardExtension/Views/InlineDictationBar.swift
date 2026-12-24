import SwiftUI
import SharedKit

/// Barre de dictée vocale **en direct dans le clavier** (sans quitter l'app active).
/// Affichée dans `TopBarView` dès qu'une dictée inline démarre via `BackgroundDictationService`.
struct InlineDictationBar: View {
    let dictation: LiveDictationController
    let theme: KeyboardTheme

    var body: some View {
        HStack(spacing: 6) {
            Button {
                // Retour haptique/sonore géré par le contrôleur (arrêt de dictée).
                dictation.cancelInline()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Annuler la dictée")

            HStack(spacing: 6) {
                Circle()
                    .fill(dictation.snapshot.state == .processing ? theme.primaryKey : Color.red)
                    .frame(width: 8, height: 8)
                Text(liveLabel)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(Capsule().fill(theme.key))

            // Bascule Rambler ⇄ Verbatim sans quitter le clavier (façon
            // PixelBoard) ; pendant une dictée, vaut pour la phrase suivante.
            Button {
                dictation.toggleDictationMode()
            } label: {
                Text(dictation.displayedMode.shortTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.primaryKey)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(Capsule().fill(theme.key))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mode de dictée : \(dictation.displayedMode.title). Toucher pour basculer")

            Button {
                dictation.finishAndInsert()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(theme.primaryKey)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Arrêter la dictée")
        }
        .padding(.horizontal, 6)
    }

    private var liveLabel: String {
        let preview = dictation.snapshot.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preview.isEmpty { return preview }
        return dictation.snapshot.state == .processing ? tr("Finalisation…") : tr("Écoute en direct…")
    }
}
