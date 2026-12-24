import Foundation

/// État partagé de la session de dictée vocale entre l'app compagnon et l'extension clavier.
public enum DictationBridgeState: String, Codable, Equatable, Sendable {
    /// Aucune session micro en arrière-plan active.
    case idle
    /// Session audio prête en arrière-plan : dictée directe depuis le clavier sans changer d'app.
    case standby
    /// Écoute en cours.
    case listening
    /// Finalisation de la transcription en cours.
    case processing
    /// Erreur (message dans `errorMessage`).
    case error
}

/// Commande envoyée par le clavier vers l'app compagnon en arrière-plan.
public enum DictationBridgeCommand: String, Codable, Equatable, Sendable {
    case start
    case stop
    case cancel
    case shutdown
}

public struct DictationBridgeSnapshot: Codable, Equatable, Sendable {
    public var state: DictationBridgeState
    public var mode: DictationMode
    public var rawText: String
    public var cleanedText: String
    public var errorMessage: String?
    public var heartbeat: Date
    public var resultID: UUID?

    public init(
        state: DictationBridgeState = .idle,
        mode: DictationMode = .rambler,
        rawText: String = "",
        cleanedText: String = "",
        errorMessage: String? = nil,
        heartbeat: Date = .distantPast,
        resultID: UUID? = nil
    ) {
        self.state = state
        self.mode = mode
        self.rawText = rawText
        self.cleanedText = cleanedText
        self.errorMessage = errorMessage
        self.heartbeat = heartbeat
        self.resultID = resultID
    }

    public var isHostAlive: Bool {
        state != .idle && Date().timeIntervalSince(heartbeat) < 4.5
    }

    public var displayText: String {
        let preferred = mode == .verbatim ? rawText : cleanedText
        return preferred.isEmpty ? rawText : preferred
    }
}

public struct DictationBridgeCommandPacket: Codable, Equatable, Sendable {
    public let id: UUID
    public let command: DictationBridgeCommand
    public let mode: DictationMode
    public let createdAt: Date

    public init(id: UUID = UUID(), command: DictationBridgeCommand, mode: DictationMode, createdAt: Date = Date()) {
        self.id = id
        self.command = command
        self.mode = mode
        self.createdAt = createdAt
    }

    public var isFresh: Bool {
        Date().timeIntervalSince(createdAt) < 15
    }
}

/// Canal temps réel App Group + Darwin Notifications entre `PixelSwyp` et `KeyboardExtension`.
public enum DictationDarwin {
    public static let commandName = "com.pixelswyp.dictation.command"
    public static let stateName = "com.pixelswyp.dictation.state"

    public static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }
}

public struct DictationBridgeStore {
    private static let snapshotKey = "dictation.bridge.snapshot"
    private static let commandKey = "dictation.bridge.command"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = AppGroup.userDefaults) {
        self.defaults = defaults
    }

    public func saveSnapshot(_ snapshot: DictationBridgeSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Self.snapshotKey)
        DictationDarwin.post(DictationDarwin.stateName)
    }

    public func loadSnapshot() -> DictationBridgeSnapshot {
        guard let data = defaults.data(forKey: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(DictationBridgeSnapshot.self, from: data) else {
            return DictationBridgeSnapshot()
        }
        return snapshot
    }

    public func sendCommand(_ command: DictationBridgeCommand, mode: DictationMode) {
        let packet = DictationBridgeCommandPacket(command: command, mode: mode)
        guard let data = try? JSONEncoder().encode(packet) else { return }
        defaults.set(data, forKey: Self.commandKey)
        DictationDarwin.post(DictationDarwin.commandName)
    }

    public func loadCommand() -> DictationBridgeCommandPacket? {
        guard let data = defaults.data(forKey: Self.commandKey),
              let packet = try? JSONDecoder().decode(DictationBridgeCommandPacket.self, from: data),
              packet.isFresh else {
            return nil
        }
        return packet
    }

    public func clearCommand() {
        defaults.removeObject(forKey: Self.commandKey)
    }
}
