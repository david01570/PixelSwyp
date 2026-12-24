import SwiftUI
import SharedKit

/// Barre de dictée vocale **en direct dans le clavier** (sans quitter l'app active).
/// Affichée dans `TopBarView` dès qu'une dictée inline démarre via `BackgroundDictationService`.
struct InlineDictationBar: View {
    let dictation: LiveDictationController
    let feedback: KeyFeedback
    let theme: KeyboardTheme

    var body: some View {
        HStack(spacing: 6) {
            Button {
                feedback.selectionChanged()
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

            Button {
                feedback.keyDown(.space)
                dictation.finishAndInsert()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(theme.primaryKey)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Arrêter et insérer dans le champ")
        }
        .padding(.horizontal, 6)
    }

    private var liveLabel: String {
        let preview = dictation.snapshot.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preview.isEmpty { return preview }
        return dictation.snapshot.state == .processing ? tr("Finalisation…") : tr("Écoute en direct…")
    }
}
