import UIKit
import ObjectiveC

/// URL et lanceur de secours vers l'app compagnon PixelSwyp (dictée vocale Rambler).
/// Sur iOS 18+ / 26+, le bouton Micro utilise un `Link` SwiftUI natif (voir `TopBarView.micButton`).
/// Le lanceur de secours ci-dessous utilise le sélecteur non déprécié `openURL:options:completionHandler:`
/// à la place de `openURL:` (désactivé par Apple depuis iOS 18).
@MainActor
enum DictationLauncher {
    static let url = URL(string: "pixelswyp://dictate")!

    private typealias OpenURLFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void

    static func open(from controller: UIInputViewController?) {
        guard let controller else { return }
        if openViaResponderChain(from: controller) {
            return
        }
        controller.extensionContext?.open(url, completionHandler: nil)
    }

    @discardableResult
    private static func openViaResponderChain(from start: UIResponder) -> Bool {
        let modernSelector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = start
        while let current = responder {
            if current.responds(to: modernSelector) {
                let imp = current.method(for: modernSelector)
                let function = unsafeBitCast(imp, to: OpenURLFunction.self)
                function(current, modernSelector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }
}
