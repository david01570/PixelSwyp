import SwiftUI
import SharedKit

@MainActor
@Observable
final class DictationRoute {
    static let shared = DictationRoute()
    var presented = false
    var autoStart = false

    func open(autoStart: Bool = true) {
        self.autoStart = autoStart
        presented = true
    }
}

@main
struct SwypApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "pixelswyp", url.host?.lowercased() == "dictate" {
                        DictationRoute.shared.open(autoStart: true)
                    }
                }
        }
    }
}
