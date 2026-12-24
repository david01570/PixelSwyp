import UIKit

/// Ouvre l'app compagnon PixelSwyp sur l'écran de dictée vocale Rambler.
/// Apple interdit l'accès micro direct dans les extensions clavier et bloque `UIApplication.shared`
/// en mode `APPLICATION_EXTENSION_API_ONLY`, on passe donc par `extensionContext?.open` avec
/// repli propre sur la chaîne de responders (`openURL:`).
@MainActor
enum DictationLauncher {
    static let url = URL(string: "pixelswyp://dictate")!

    static func open(from controller: UIInputViewController?) {
        guard let controller else { return }
        if let context = controller.extensionContext {
            context.open(url) { [weak controller] opened in
                guard !opened else { return }
                Task { @MainActor in
                    if let controller {
                        openViaResponderChain(from: controller)
                    }
                }
            }
        } else {
            openViaResponderChain(from: controller)
        }
    }

    private static func openViaResponderChain(from start: UIResponder) {
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = start
        while let current = responder {
            if current.responds(to: selector) {
                current.perform(selector, with: url)
                return
            }
            responder = current.next
        }
    }
}
