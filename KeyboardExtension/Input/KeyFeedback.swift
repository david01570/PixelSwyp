import UIKit
import AudioToolbox
import CoreHaptics
import SharedKit

/// Retour haptique et sonore.
/// iOS n'autorise l'haptique et les sons des claviers tiers qu'avec l'Accès complet :
/// sans lui, ces appels ne font rien, donc on ne les tente pas.
@MainActor
final class KeyFeedback {
    private unowned let state: KeyboardState
    // Remplacés par des générateurs rattachés à la vue du clavier dans `attach(to:)`.
    private var impact = UIImpactFeedbackGenerator(style: .light)
    private var selection = UISelectionFeedbackGenerator()
    private var trackpadFallback = UIImpactFeedbackGenerator(style: .rigid)
    private var trackpadEngine: CHHapticEngine?

    init(state: KeyboardState) {
        self.state = state
    }

    /// Depuis iOS 17.5, un générateur doit être rattaché à une vue affichée
    /// (`init(style:view:)`) : l'ancienne forme sans vue est en voie de retrait et peut
    /// ne rien déclencher dans une extension clavier (aucune vibration sous le doigt).
    func attach(to view: UIView) {
        if #available(iOS 17.5, *) {
            impact = UIImpactFeedbackGenerator(style: .light, view: view)
            selection = UISelectionFeedbackGenerator(view: view)
            trackpadFallback = UIImpactFeedbackGenerator(style: .rigid, view: view)
        }
    }

    private var canUseHaptics: Bool { state.hasFullAccess && state.settings.hapticsEnabled }
    private var canUseSound: Bool { state.hasFullAccess && state.settings.soundEnabled }
    /// La vibration du trackpad signale un changement de mode, pas une frappe : comme sur le
    /// clavier Apple, elle ne dépend pas du réglage de vibration des touches (seulement de
    /// l'Accès complet, sans lequel iOS bloque toute vibration des claviers tiers).
    private var canSignalTrackpad: Bool { state.hasFullAccess }

    func prepare() {
        guard canUseHaptics else { return }
        impact.prepare()
    }

    func keyDown(_ kind: KeyKind) {
        if canUseHaptics {
            impact.impactOccurred()
            impact.prepare()
        }
        if canUseSound {
            AudioServicesPlaySystemSound(soundID(for: kind))
        }
    }

    /// Démarrage asynchrone pendant le maintien, sans attendre le moteur pour traiter une frappe.
    func prepareTrackpad() {
        guard canSignalTrackpad else { return }
        trackpadFallback.prepare()
        if trackpadEngine == nil {
            guard CHHapticEngine.capabilitiesForHardware().supportsHaptics,
                  let engine = try? CHHapticEngine() else { return }
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            trackpadEngine = engine
        }
        trackpadEngine?.start(completionHandler: nil)
    }

    /// Une seule impulsion à l'entrée en mode trackpad, y compris quand les touches sont silencieuses.
    func trackpadStarted() {
        guard canSignalTrackpad else { return }
        if let engine = trackpadEngine {
            do {
                let tick = CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.9),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65)
                ], relativeTime: 0)
                let pattern = try CHHapticPattern(events: [tick], parameters: [])
                let player = try engine.makePlayer(with: pattern)
                try player.start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                // Moteur interrompu ou glissement avant la fin du démarrage.
                stopTrackpadEngine()
            }
        }
        trackpadFallback.impactOccurred()
    }

    func stopTrackpadEngine() {
        trackpadEngine?.stop(completionHandler: nil)
        trackpadEngine = nil
    }

    /// Démarrage de la dictée directe : impulsion nette et son de début
    /// d'enregistrement, pour savoir sans regarder que le micro écoute.
    /// Respecte les réglages haptique/son du clavier (son coupé = aucun son).
    func dictationStarted() {
        if canUseHaptics {
            impact.impactOccurred(intensity: 0.8)
            impact.prepare()
        }
        if canUseSound {
            AudioServicesPlaySystemSound(1113)   // début d'enregistrement
        }
    }

    /// Arrêt (ou annulation) de la dictée directe : impulsion plus douce et son
    /// de fin d'enregistrement, distincts de ceux du démarrage.
    func dictationStopped() {
        if canUseHaptics {
            impact.impactOccurred(intensity: 0.45)
            impact.prepare()
        }
        if canUseSound {
            AudioServicesPlaySystemSound(1114)   // fin d'enregistrement
        }
    }

    /// Changement d'accent sélectionné dans la popup.
    func selectionChanged() {
        guard canUseHaptics else { return }
        selection.selectionChanged()
    }

    /// Sons système du clavier iOS (respectent le mode silencieux).
    private func soundID(for kind: KeyKind) -> SystemSoundID {
        switch kind {
        case .character: 1104
        case .delete: 1155
        default: 1156
        }
    }
}
