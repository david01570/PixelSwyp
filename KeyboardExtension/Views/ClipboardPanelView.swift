import SwiftUI
import SharedKit

/// Historique local avec filtres, dossiers et collage dans l’ordre de sélection.
struct ClipboardPanelView: View {
    let state: KeyboardState
    let clipboard: ClipboardController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme
    var onTranslate: ((String) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            if clipboard.isAvailable && !clipboard.items.isEmpty { filters }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let notice = clipboard.notice {
                Button(notice) { clipboard.notice = nil }
                    .font(.footnote).foregroundStyle(theme.foreground).frame(height: 36)
            } else if clipboard.selecting {
                HStack {
                    Text(clipboard.selection.isEmpty ? tr("Choisis les copies") : tr("\(clipboard.selection.count) en file"))
                    Spacer()
                    Button { clipboard.pasteSelection(using: actions, all: false) } label: {
                        Text("Suivant").padding(.horizontal, 9).frame(height: 32).background(theme.key, in: Capsule())
                    }
                        .disabled(clipboard.selection.isEmpty)
                    Button { clipboard.pasteSelection(using: actions, all: true) } label: {
                        Text("Tout coller").foregroundStyle(.white).padding(.horizontal, 9).frame(height: 32)
                            .background(theme.primaryKey, in: Capsule())
                    }
                        .disabled(!clipboard.canJoin)
                }
                .font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(theme.foreground).padding(.horizontal, 12).frame(height: 40)
            } else {
                PanelBottomBar(caption: clipboard.visible.count == 1 ? tr("1 élément") : tr("\(clipboard.visible.count) éléments"), theme: theme, feedback: feedback, actions: actions)
            }
        }
        .onAppear { clipboard.reload() }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                if let name = clipboard.folder {
                    chip(name + " ×", active: true) { clipboard.folder = nil }
                }
                chip(tr("Tout"), active: clipboard.category == nil && !clipboard.favorites) {
                    clipboard.category = nil
                    clipboard.favorites = false
                }
                chip(tr("★ Favoris"), active: clipboard.favorites) {
                    clipboard.favorites = true
                    clipboard.category = nil
                }
                ForEach(ClipKind.allCases, id: \.self) { kind in
                    chip(kind.title, active: clipboard.category == kind) {
                        clipboard.favorites = false
                        clipboard.category = kind
                    }
                }
            }.padding(.horizontal, 6)
        }.frame(height: 31)
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? .white : theme.foreground)
                .padding(.horizontal, 10).frame(height: 28)
                .background(active ? theme.primaryKey : theme.key, in: Capsule())
        }.buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if !state.hasFullAccess {
            PanelMessage(symbol: "lock.fill", text: tr("L'historique du presse-papiers nécessite l'Accès complet.\nRéglages › Général › Clavier › Claviers › PixelSwyp."), theme: theme)
        } else if !state.settings.clipboardHistoryEnabled {
            PanelMessage(symbol: "clipboard", text: tr("Historique désactivé. Activez-le dans l'app PixelSwyp."), theme: theme)
        } else if clipboard.isBlockedByPastePermission && clipboard.items.isEmpty {
            PanelMessage(symbol: "hand.raised", text: tr("iOS a bloqué la lecture du presse-papiers (autorisation de collage).\nRéglages › PixelSwyp › Coller depuis d'autres apps › Autoriser, puis rouvrez le clavier."), theme: theme)
        } else if clipboard.items.isEmpty {
            PanelMessage(symbol: "doc.on.clipboard", text: state.settings.clipboardExcludesSensitive
                         ? tr("Copie du texte pour le retrouver ici.\nCodes, mots de passe et cartes bancaires sont ignorés.")
                         : tr("Copie du texte pour le retrouver ici."), theme: theme)
        } else if clipboard.visible.isEmpty {
            PanelMessage(symbol: "magnifyingglass", text: clipboard.category == .image && !state.settings.clipboardImages
                ? tr("Active Enregistrer les images dans PixelSwyp › Presse-papiers.") : tr("Aucune copie trouvée."), theme: theme)
        } else {
            GeometryReader { proxy in
                ScrollView {
                    LazyVGrid(columns: panelColumns(for: proxy.size.width), spacing: 6) {
                        ForEach(clipboard.visible) { item in card(item) }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func card(_ item: ClipboardItem) -> some View {
        let number = clipboard.selection.firstIndex(of: item.id)
        return ZStack(alignment: .bottomTrailing) {
            Button {
                feedback.keyDown(.space)
                if clipboard.selecting { clipboard.toggleSelection(item.id) }
                else { clipboard.paste(item, using: actions) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    if item.kind == .image, let thumb = UIImage(data: item.thumbnail) {
                        Image(uiImage: thumb).resizable().scaledToFit().frame(height: 36)
                            .accessibilityLabel("Image")
                    } else {
                        Text(String(item.text.prefix(180)))
                            .font(.system(size: 14, design: item.kind == .code ? .monospaced : .default))
                            .lineLimit(2, reservesSpace: true)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 4) {
                        if let number { Text("\(number + 1)").bold().foregroundStyle(.white).frame(width: 20, height: 20).background(theme.primaryKey, in: Circle()) }
                        if !item.folder.isEmpty {
                            Label(item.folder, systemImage: "folder")
                        } else {
                            Text(item.created, format: .relative(presentation: .named))
                        }
                    }
                    .font(.system(size: 11)).foregroundStyle(theme.secondaryText)
                    .lineLimit(1).frame(height: 26)
                    .padding(.trailing, clipboard.selecting ? 0 : 64)
                }
                .foregroundStyle(theme.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelCardStyle(theme: theme))
            .overlay {
                if number != nil {
                    RoundedRectangle(cornerRadius: 10).stroke(theme.primaryKey, lineWidth: 2).allowsHitTesting(false)
                }
            }
            if !clipboard.selecting {
                HStack(spacing: 0) {
                    PanelIconButton(symbol: item.pinned ? "star.fill" : "star",
                                    title: item.pinned ? tr("Retirer des favoris") : tr("Ajouter aux favoris"),
                                    theme: theme, tint: item.pinned ? theme.primaryKey : nil) {
                        clipboard.togglePin(item)
                    }
                    Menu {
                        if item.kind == .text, let onTranslate {
                            Button {
                                onTranslate(item.pasteText(clean: state.settings.clipboardClean))
                            } label: {
                                Label("Traduire", systemImage: "character.bubble")
                            }
                        }
                        if item.kind == .text {
                            Button {
                                actions.paste(FrenchTypoFixer.fix(item.pasteText(clean: state.settings.clipboardClean)))
                            } label: {
                                Label("Coller (typo FR corrigée)", systemImage: "checkmark.circle")
                            }
                        }
                        Button("Nouveau dossier") { clipboard.startSearch(filing: item) }
                        ForEach(clipboard.folders, id: \.self) { name in
                            Button(name) { clipboard.move(item.id, to: name) }
                        }
                        if !item.folder.isEmpty {
                            Button("Retirer du dossier") { clipboard.move(item.id, to: "") }
                        }
                        if item.kind == .text {
                            Button("Coller le texte original") { actions.paste(item.text) }
                        }
                        Button("Supprimer", role: .destructive) { clipboard.delete(item) }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 32, height: 32)
                            .foregroundStyle(theme.foreground)
                    }.accessibilityLabel("Dossier et options")
                }.padding(.trailing, 4)
            }
        }
    }
}
