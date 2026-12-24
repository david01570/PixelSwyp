import SwiftUI
import UIKit
import Testing
@testable import SharedKit

struct KeyboardThemeTests {
    @MainActor @Test(arguments: KeyboardPalette.allCases, [false, true])
    func nativeKeyboardEdges(palette: KeyboardPalette, dark: Bool) throws {
        guard KeyMetrics.usesModernStyle else { return }
        for reduced in [false, true] {
            let theme = palette.theme(dark: dark, reduceTransparency: reduced, intensity: 1)
            let view = KeyboardBackdrop(theme: theme, headerHeight: 48)
                .frame(width: 440, height: 326)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            renderer.proposedSize = ProposedViewSize(width: 440, height: 326)
            let image = try #require(renderer.cgImage, "palette=\(palette) dark=\(dark) reduced=\(reduced)")
            let context = try #require(CGContext(data: nil, width: 440, height: 326, bitsPerComponent: 8,
                bytesPerRow: 440 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(CGRect(x: 0, y: 0, width: 440, height: 326))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 440, height: 326))
            let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
            for x in [0, 220, 439] {
                let topAlpha = pixels[x * 4 + 3]
                let bottomAlpha = pixels[(325 * 440 + x) * 4 + 3]
                #expect(topAlpha < 10, "top edge alpha=\(topAlpha) palette=\(palette) dark=\(dark) reduced=\(reduced) x=\(x)")
                #expect(bottomAlpha < 10, "bottom edge alpha=\(bottomAlpha) palette=\(palette) dark=\(dark) reduced=\(reduced) x=\(x)")
            }
            if palette != .system {
                let midAlpha = pixels[(160 * 440 + 220) * 4 + 3]
                #expect(midAlpha > 200, "center alpha=\(midAlpha) palette=\(palette) dark=\(dark) reduced=\(reduced)")
            }
        }
    }

    @Test func appearanceSurvivesReload() throws {
        let id = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let store = SettingsStore(defaults: defaults)
        var settings = store.load()
        #expect(settings.heightPercent == 110 && settings.hand == .center && settings.palette == .pixel)
        #expect(settings.layout == .azerty && settings.languages == [.french] && settings.numberRow)
        #expect(settings.keyShape == .expressive && settings.dictationMode == .rambler)
        settings.palette = .mint
        settings.hand = .right
        settings.intensity = 0.4
        settings.heightPercent = 120
        settings.keyShape = .borderless
        settings.keyBounceEnabled = false
        settings.numberHintsEnabled = false
        settings.swipeTrailGlow = false
        settings.backspaceSwipeDelete = false
        settings.showsDictationButton = false
        settings.dictationMode = .verbatim
        settings.aiRamblerPolish = true
        settings.tools.reverse()
        settings.barEnabled = false
        settings.toolsPosition = .right
        settings.aiPosition = .hidden
        settings.hiddenTools = [.emoji, .gif]
        #expect(settings.visibleTools == [.code, .ai, .snippets, .clipboard])
        store.save(settings)
        #expect(store.load() == settings)
        defaults.set(["ai", "ai", "unknown"], forKey: "settings.tools")
        defaults.set(700, forKey: "settings.heightPercent")
        let restored = store.load()
        #expect(restored.tools.first == .ai && restored.tools.count == KeyboardTool.allCases.count)
        #expect(Set(restored.tools) == Set(KeyboardTool.allCases))
        #expect(restored.heightPercent == 130)
    }

    @Test(arguments: KeyboardPalette.allCases)
    func paletteContrast(palette: KeyboardPalette) {
        for dark in [false, true] {
            let theme = palette.theme(dark: dark, reduceTransparency: true, intensity: 1)
            #expect(theme.foreground == (dark ? Color.white : Color.black))
            #expect(theme.background.resolve(in: EnvironmentValues()).opacity == 1)
            #expect(theme.key != theme.keyPressed)
        }
    }

    @Test(arguments: [false, true])
    func contrasteEnModeClair(reduceTransparency: Bool) {
        let theme = KeyboardTheme.system(dark: false, reduceTransparency: reduceTransparency)
        let environment = EnvironmentValues()
        #expect(theme.foreground == .black)
        #expect(theme.key.resolve(in: environment).opacity > 0.9)
        #expect(theme.secondaryText.resolve(in: environment).opacity >= 0.5)
        #expect(theme.primaryForeground == .white)
        #expect(KeyboardTheme.system(dark: true, reduceTransparency: reduceTransparency).foreground == .white)
    }

    @Test(arguments: [true, false])
    func teinteDuFondEtLisibilite(dark: Bool) {
        let theme = KeyboardTheme.system(dark: dark)
        let environment = EnvironmentValues()
        let background = theme.background.resolve(in: environment).opacity
        let key = theme.key.resolve(in: environment).opacity
        if KeyMetrics.usesModernStyle {
            #expect(background > 0 && background < 0.05)
            #expect(key > background && key < 1)
            #expect(theme.key == theme.specialKey)
        } else {
            #expect(background == 1 && key == 1)
        }
        #expect(theme.popup.resolve(in: environment).opacity == 1)
        #expect(theme.primaryKey.resolve(in: environment).opacity == 1)
        #expect(theme.keyPressed != theme.key)
    }

    @Test(arguments: [true, false])
    func transparenceReduite(dark: Bool) {
        let theme = KeyboardTheme.system(dark: dark, reduceTransparency: true)
        for color in [theme.background, theme.key, theme.keyPressed, theme.specialKey, theme.specialKeyPressed] {
            #expect(color.resolve(in: EnvironmentValues()).opacity == 1)
        }
    }
}
