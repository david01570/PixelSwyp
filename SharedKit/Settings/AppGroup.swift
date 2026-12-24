import Foundation

/// Accès au conteneur partagé entre l'app et le clavier.
/// Lit en priorité le vrai `com.apple.security.application-groups` embarqué dans
/// `embedded.mobileprovision` (indispensable quand SideStore / AltStore / Sideloadly
/// réécrit l'identifiant d'App Group à la signature sans modifier `Info.plist`).
/// Sinon, retombe sur la clé `AppGroupIdentifier` de l'Info.plist.
public enum AppGroup {
    public static let identifier: String = resolveIdentifier()

    public static var isContainerAvailable: Bool {
        containerURL != nil
    }

    private static func resolveIdentifier() -> String {
        if let provisioned = provisioningAppGroup() {
            return provisioned
        }
        return Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String
            ?? "group.com.example.swyp"
    }

    private static func provisioningAppGroup() -> String? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .isoLatin1),
              let start = content.range(of: "<plist"),
              let end = content.range(of: "</plist>") else {
            return nil
        }
        let xml = String(content[start.lowerBound..<end.upperBound])
        guard let xmlData = xml.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: xmlData, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return nil
        }
        // Préfère un groupe lié à PixelSwyp / Swyp s'il y en a plusieurs.
        return groups.first(where: { $0.localizedCaseInsensitiveContains("pixelswyp") || $0.localizedCaseInsensitiveContains("swyp") })
            ?? groups.first
    }

    /// Sans « Accès complet », le clavier ne peut pas lire ce conteneur :
    /// il retombe alors sur les valeurs par défaut.
    public static var userDefaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }

    /// Dernière apparition du clavier avec l'Accès complet (secondes depuis 1970), écrite par le
    /// clavier, lue par l'app pour afficher « Clavier actif ». Hors préfixe « settings. » : pas sauvegardé.
    public static let keyboardLastSeenKey = "status.keyboardLastSeen"

    public static var keyboardLastSeen: Date? {
        let value = userDefaults.double(forKey: keyboardLastSeenKey)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    public static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
}
