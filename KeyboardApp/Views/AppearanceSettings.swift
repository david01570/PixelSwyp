import SwiftUI
import PhotosUI
import SharedKit

struct AppearanceSettings: View {
    @Binding var settings: KeyboardSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var previewDark: Bool?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var bgPreviewImage: UIImage? = BackgroundImageStore.load()
    @State private var accentColor: Color = Color(hex: "#1C73E8") ?? .blue
    @State private var hasCustomKeyColor = false
    @State private var keyColor: Color = Color(white: 0.2)
    @State private var hasCustomBgColor = false
    @State private var bgColor: Color = Color(white: 0.1)

    var body: some View {
        List {
            Section {
                preview
                    .listRowInsets(EdgeInsets())
                HStack {
                    Text(settings.palette.title).font(.headline)
                    Spacer()
                    Button {
                        previewDark = !(previewDark ?? (scheme == .dark))
                    } label: {
                        Label("Aperçu", systemImage: (previewDark ?? (scheme == .dark)) ? "moon.fill" : "sun.max.fill")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Alterner entre les aperçus clair et sombre")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(KeyboardPalette.allCases, id: \.self) { palette in
                            Button {
                                settings.palette = palette
                            } label: {
                                let fillColor = palette == .custom
                                    ? (Color(hex: settings.customAccentHex) ?? palette.color)
                                    : palette.color
                                Circle().fill(fillColor.gradient)
                                    .frame(width: 34, height: 34)
                                    .overlay {
                                        if settings.palette == palette {
                                            Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(.white)
                                        } else if palette == .custom {
                                            Image(systemName: "eyedropper").font(.caption.bold()).foregroundStyle(.white)
                                        }
                                    }
                                    .frame(minWidth: 40, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(palette.title)
                            .accessibilityAddTraits(settings.palette == palette ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 4)
                }
                if settings.palette != .system {
                    HStack {
                        Text("Intensité")
                        Slider(value: $settings.intensity, in: 0...1, step: 0.05)
                            .tint(settings.palette == .custom ? accentColor : settings.palette.color)
                            .accessibilityLabel("Intensité du thème")
                    }
                }
                Picker("Style des touches", selection: $settings.keyShape) {
                    ForEach(KeyShapeStyle.allCases) { style in
                        Text(style.shortTitle).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("Rebond des touches (Pixel)", isOn: $settings.keyBounceEnabled)
                Toggle("Effet ripple (Material 3)", isOn: $settings.keyRippleEnabled)
                Toggle("Traînée lumineuse swipe", isOn: $settings.swipeTrailGlow)
            } footer: {
                Text("Le thème s’adapte au mode clair ou sombre de chaque app. Perso permet des couleurs HEX exactes et une image de fond.")
            }

            if settings.palette == .custom {
                Section("Couleurs HEX personnalisées") {
                    ColorPicker("Accent (Retour / Swipe)", selection: $accentColor, supportsOpacity: false)
                        .onChange(of: accentColor) { _, newColor in
                            settings.customAccentHex = newColor.toHex()
                        }
                    HStack {
                        Text("Code HEX accent")
                        Spacer()
                        TextField("#1C73E8", text: $settings.customAccentHex)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                            .frame(width: 100)
                            .onChange(of: settings.customAccentHex) { _, hex in
                                if let parsed = Color(hex: hex), parsed.toHex() != accentColor.toHex() {
                                    accentColor = parsed
                                }
                            }
                    }
                    Toggle("Couleur des touches perso", isOn: $hasCustomKeyColor)
                        .onChange(of: hasCustomKeyColor) { _, active in
                            settings.customKeyHex = active ? keyColor.toHex() : ""
                        }
                    if hasCustomKeyColor {
                        ColorPicker("Touches", selection: $keyColor, supportsOpacity: false)
                            .onChange(of: keyColor) { _, newColor in
                                settings.customKeyHex = newColor.toHex()
                            }
                    }
                    Toggle("Couleur de fond perso", isOn: $hasCustomBgColor)
                        .onChange(of: hasCustomBgColor) { _, active in
                            settings.customBackgroundHex = active ? bgColor.toHex() : ""
                        }
                    if hasCustomBgColor {
                        ColorPicker("Fond", selection: $bgColor, supportsOpacity: false)
                            .onChange(of: bgColor) { _, newColor in
                                settings.customBackgroundHex = newColor.toHex()
                            }
                    }
                }
            }

            Section {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label(bgPreviewImage == nil ? tr("Choisir une image de fond") : tr("Changer l’image de fond"),
                          systemImage: "photo.on.rectangle.angled")
                }
                .onChange(of: selectedPhoto) { _, item in
                    guard let item else { return }
                    Task {
                        if let data = try? await item.loadTransferable(type: Data.self),
                           let image = UIImage(data: data),
                           BackgroundImageStore.save(image) {
                            let loaded = BackgroundImageStore.load()
                            await MainActor.run {
                                bgPreviewImage = loaded
                                settings.useCustomBackgroundImage = true
                            }
                        }
                    }
                }
                if bgPreviewImage != nil {
                    Toggle("Afficher l’image de fond", isOn: $settings.useCustomBackgroundImage)
                    HStack {
                        Text("Contraste / voile")
                        Slider(value: $settings.backgroundImageDim, in: 0...0.85, step: 0.05)
                    }
                    Button("Supprimer l’image de fond", role: .destructive) {
                        BackgroundImageStore.remove()
                        bgPreviewImage = nil
                        settings.useCustomBackgroundImage = false
                    }
                }
            } header: {
                Text("Image de fond (façon Gboard)")
            } footer: {
                Text("L’image est redimensionnée localement dans le conteneur partagé pour rester fluide et respecter ta vie privée.")
            }

            Section {
                Stepper("Hauteur · \(settings.heightPercent) %", value: $settings.heightPercent, in: 90...130, step: 5)
                HStack {
                    Text("Espacement")
                    Slider(value: $settings.keyGapScale, in: 0.6...1.5, step: 0.05)
                    Text("\(Int((settings.keyGapScale * 100).rounded())) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }
                HStack {
                    Text("Arrondi")
                    Slider(value: $settings.keyCornerRadiusDelta, in: -4...6, step: 1)
                    Text(settings.keyCornerRadiusDelta >= 0 ? "+\(Int(settings.keyCornerRadiusDelta))" : "\(Int(settings.keyCornerRadiusDelta))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                Picker("Une main", selection: $settings.hand) {
                    ForEach(HandPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Taille, espacement et une main")
            } footer: {
                Text("La hauteur s’applique en portrait. Sur iPhone, touche la flèche latérale pour retrouver toute la largeur jusqu’à la fermeture du clavier.")
            }

            Section {
                NavigationLink {
                    BarSettingsView(settings: $settings)
                } label: {
                    Label("Barre et outils", systemImage: "rectangle.topthird.inset.filled")
                }
                Button("Rétablir l’apparence PixelSwyp") {
                    settings.palette = .pixel
                    settings.intensity = KeyboardSettings().intensity
                    settings.customAccentHex = "#1C73E8"
                    settings.customKeyHex = ""
                    settings.customBackgroundHex = ""
                    settings.useCustomBackgroundImage = false
                    settings.backgroundImageDim = 0.45
                    settings.keyGapScale = 0.82
                    settings.keyCornerRadiusDelta = 0.0
                    settings.keyShape = .expressive
                    settings.keyBounceEnabled = true
                    settings.keyRippleEnabled = true
                    settings.swipeTrailGlow = true
                    settings.heightPercent = 110
                    settings.hand = .center
                    settings.tools = KeyboardTool.allCases
                    settings.barEnabled = true
                    settings.aiPosition = .right
                    settings.toolsPosition = .left
                    settings.hiddenTools = []
                    hasCustomKeyColor = false
                    hasCustomBgColor = false
                    previewDark = nil
                }
                .disabled(settings.palette == .pixel && settings.keyShape == .expressive &&
                          settings.keyBounceEnabled && settings.keyRippleEnabled &&
                          settings.swipeTrailGlow && !settings.useCustomBackgroundImage &&
                          settings.keyGapScale == 0.82 && settings.keyCornerRadiusDelta == 0.0 &&
                          settings.heightPercent == 110 && settings.hand == .center &&
                          settings.tools == KeyboardTool.allCases && settings.barEnabled &&
                          settings.aiPosition == .right && settings.toolsPosition == .left &&
                          settings.hiddenTools.isEmpty)
            }
        }
        .onAppear {
            if let accent = Color(hex: settings.customAccentHex) { accentColor = accent }
            hasCustomKeyColor = !settings.customKeyHex.isEmpty
            if let k = Color(hex: settings.customKeyHex) { keyColor = k }
            hasCustomBgColor = !settings.customBackgroundHex.isEmpty
            if let b = Color(hex: settings.customBackgroundHex) { bgColor = b }
            bgPreviewImage = BackgroundImageStore.load()
        }
        .navigationTitle("Apparence")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var previewMetrics: KeyMetrics {
        var metrics = KeyMetrics.standard(device: .phone, landscape: false)
        let scale = CGFloat(min(1.5, max(0.6, settings.keyGapScale)))
        metrics.horizontalGap = 4 * scale
        metrics.verticalGap = 5 * scale
        return metrics
    }

    private var preview: some View {
        let dark = previewDark ?? (scheme == .dark)
        let theme = settings.resolvedTheme(dark: dark, reduceTransparency: reduceTransparency)
        let rows = LayoutProvider.rows(layout: settings.layout, mode: .letters, device: .phone,
                                       showsGlobeKey: false, showsEmojiKey: settings.showsEmojiKey,
                                       numberRow: settings.numberRow, periodKey: settings.showsPeriodKey)
        return VStack(spacing: 3) {
            if settings.showsMainBar {
                BarPreview(settings: settings).frame(height: 30)
            }
            GeometryReader { proxy in
                let inset = settings.hand == .center ? 0 : proxy.size.width * 0.17
                let size = CGSize(width: proxy.size.width - inset, height: proxy.size.height)
                let geometry = KeyboardGeometry(rows: rows, size: size, metrics: previewMetrics,
                    rowWeights: LayoutProvider.rowWeights(rowCount: rows.count, numberRow: settings.numberRow, mode: .letters))
                let radius = max(3, min(18, settings.keyShape.cornerRadius(base: 5, isPhone: true) + CGFloat(settings.keyCornerRadiusDelta) * 0.7))
                ForEach(geometry.keys) { key in
                    let isReturn = key.kind == .returnKey
                    let fill: Color = isReturn ? theme.primaryKey
                        : (settings.keyShape == .borderless ? .clear : (key.kind == .shift || key.kind == .delete || key.kind == .modeSwitch(.numbers) ? theme.specialKey : theme.key))
                    RoundedRectangle(cornerRadius: isReturn && settings.keyShape == .expressive ? 14 : radius, style: .continuous)
                        .fill(fill)
                        .overlay { label(key.kind).font(.system(size: 12)).minimumScaleFactor(0.6) }
                        .frame(width: key.visualFrame.width, height: key.visualFrame.height)
                        .position(x: key.visualFrame.midX + (settings.hand == .right ? inset : 0), y: key.visualFrame.midY)
                }
                if inset > 0 {
                    Image(systemName: settings.hand == .left ? "chevron.right" : "chevron.left")
                        .position(x: settings.hand == .left ? size.width + inset / 2 : inset / 2, y: size.height / 2)
                }
            }
            .frame(height: LayoutProvider.heightInRows(numberRow: settings.numberRow) * 30 * CGFloat(settings.heightPercent) / 100)
        }
        .foregroundStyle(theme.foreground)
        .padding(8)
        .background {
            if settings.useCustomBackgroundImage, let bgPreviewImage {
                GeometryReader { proxy in
                    Image(uiImage: bgPreviewImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay((dark ? Color.black : Color.white).opacity(settings.backgroundImageDim))
                }
            } else {
                KeyboardBackdrop(theme: theme, headerHeight: 30)
            }
        }
        .background(dark ? Color(white: 0.13) : Color(white: 0.89))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func label(_ kind: KeyKind) -> some View {
        switch kind {
        case .character(let text): Text(text.uppercased())
        case .shift: Image(systemName: "shift.fill")
        case .delete: Image(systemName: "delete.left")
        case .returnKey: Image(systemName: "return").foregroundStyle(.white)
        case .modeSwitch: Text("123")
        case .emoji: Image(systemName: "face.smiling")
        default: EmptyView()
        }
    }
}

private struct BarPreview: View {
    let settings: KeyboardSettings

    var body: some View {
        HStack(spacing: 10) {
            if settings.toolsButton == .left { Image(systemName: "ellipsis.circle") }
            if settings.aiPosition == .left { Image(systemName: "sparkles") }
            HStack {
                if settings.predictionsEnabled {
                    ForEach([tr("Salut"), tr("Bonjour"), tr("Merci")], id: \.self) { word in
                        Text(word).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            if settings.aiPosition == .right { Image(systemName: "sparkles") }
            if settings.toolsButton == .right { Image(systemName: "ellipsis.circle") }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 5)
        .accessibilityHidden(true)
    }
}

private struct BarSettingsView: View {
    @Binding var settings: KeyboardSettings

    var body: some View {
        List {
            Section {
                Toggle("Afficher la barre", isOn: $settings.barEnabled)
                if settings.showsMainBar {
                    BarPreview(settings: settings)
                        .frame(height: 42)
                        .listRowBackground(Color(uiColor: .tertiarySystemFill))
                }
            } footer: {
                Text("Masquer la barre libère de la place au-dessus des touches et conserve tes choix.")
            }
            if settings.barEnabled {
                Section {
                    position(tr("Outils"), symbol: "ellipsis.circle", selection: $settings.toolsPosition)
                    position(tr("Actions IA"), symbol: "sparkles", selection: $settings.aiPosition)
                    Toggle("Suggestions", isOn: $settings.predictionsEnabled)
                } header: {
                    Text("Boutons de la barre")
                } footer: {
                    Text("Tu peux masquer l’étoile et garder Actions IA dans le menu Outils. Le réglage Suggestions est partagé avec la page Suggestions.")
                }

                Section {
                    ForEach(settings.tools, id: \.self) { tool in
                        Toggle(isOn: Binding(
                            get: { !settings.hiddenTools.contains(tool) },
                            set: { visible in
                                if visible { settings.hiddenTools.remove(tool) }
                                else { settings.hiddenTools.insert(tool) }
                            }
                        )) {
                            Label(tool.title, systemImage: tool.symbol)
                        }
                    }
                    .onMove { settings.tools.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("Menu Outils")
                } footer: {
                    Text("Fais glisser les poignées pour changer l’ordre. Si tu masques tous les outils, le bouton du menu disparaît aussi.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Barre et outils")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func position(_ title: String, symbol: String, selection: Binding<BarPosition>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
            Picker(title, selection: selection) {
                ForEach(BarPosition.allCases, id: \.self) { side in
                    Text(side.title).tag(side)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
    }
}
