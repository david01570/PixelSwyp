import UIKit
import QuartzCore
import SharedKit

/// Interprète les touchers (multi-touch) : appui, glissement, appui long, swipe, relâchement.
/// Les lettres sont validées au relâchement, comme sur le clavier iOS ; si un
/// second doigt touche une lettre avant, la première est validée tout de suite
/// (« rollover »), ce qui évite de perdre des lettres en frappe rapide.
/// Un doigt seul qui part d'une lettre et s'éloigne de plus de 0,8 touche devient un swipe.
/// Un appui long (ou un glissement horizontal) sur espace active le trackpad.
@MainActor
final class KeyTouchCoordinator {
    private struct ActiveTouch {
        var originKey: PlacedKey
        var key: PlacedKey
        var startPoint: CGPoint
        var longPressTask: Task<Void, Never>?
        var showsAccents = false
        /// Non nil pendant un swipe : points du tracé.
        var swipePath: [CGPoint]?
        /// Position juste avant l'activation du trackpad, pour ignorer la dérive pendant l'appui.
        var spacePoint: CGPoint?
        /// Position horizontale du dernier effacement de mot par glissement gauche sur ⌫ (style Gboard).
        var deleteSwipeX: CGFloat?
        /// Le toucher UIKit lui-même : sa phase dit si le doigt est encore posé,
        /// même si un évènement de fin n'est jamais arrivé.
        weak var uiTouch: UITouch?
    }

    private let state: KeyboardState
    private let actions: KeyboardActionHandler
    private let feedback: KeyFeedback
    private let deleteRepeater = DeleteRepeater()
    private var touches: [ObjectIdentifier: ActiveTouch] = [:]
    /// En mode trackpad, seul le doigt qui l'a activé reste dans `touches`.
    private var trackpad: TrackpadMotion?
    private var cursorLink: CADisplayLink?
    private var geometry = KeyboardGeometry.empty

    private static let longPressDelay: Duration = .milliseconds(380)
    /// Distance (en touches) au-delà de laquelle un appui devient un swipe.
    private static let swipeThreshold: CGFloat = 0.8
    /// Écart minimal entre deux points enregistrés du tracé.
    private static let swipeSampling: CGFloat = 3
    /// Trackpad : appui long sur espace, ou glissement horizontal de plus d'une demi-touche.
    private static let trackpadDelay: Duration = .milliseconds(200)
    private static let trackpadDragThreshold: CGFloat = 0.5

    init(state: KeyboardState, actions: KeyboardActionHandler, feedback: KeyFeedback) {
        self.state = state
        self.actions = actions
        self.feedback = feedback
    }

    // MARK: Évènements

    func touchBegan(_ uiTouch: UITouch, key: PlacedKey, point: CGPoint, geometry: KeyboardGeometry,
                    view: UIView, event: UIEvent?) {
        let id = ObjectIdentifier(uiTouch)
        // Pendant un swipe ou le trackpad, les autres doigts sont ignorés.
        guard trackpad == nil, !touches.values.contains(where: { $0.swipePath != nil }) else { return }
        self.geometry = geometry
        // Espace : aucun son à l'appui. Le clic vient au relâchement, seulement si une espace
        // est tapée ; un maintien (trackpad) ne donne qu'une vibration, comme sur le clavier Apple.
        if case .space = key.kind {
            feedback.prepareTrackpad()
        } else {
            feedback.keyDown(key.kind)
        }
        // Deux doigts peuvent se relâcher dans l’ordre inverse des appuis.
        switch key.kind {
        case .character, .space, .delete, .returnKey, .shift, .modeSwitch: commitPendingTyping()
        default: break
        }

        var touch = ActiveTouch(originKey: key, key: key, startPoint: point)
        touch.uiTouch = uiTouch
        press(key)

        switch key.kind {
        case .character:
            touch.longPressTask = makeLongPressTask(for: id, key: key)
        case .delete:
            actions.deleteBackward()
            deleteRepeater.start(
                isHeld: { [weak self] in self?.isDeleteHeld ?? false },
                deleteCharacter: { [weak self] in self?.actions.deleteBackward() },
                deleteWord: { [weak self] in self?.actions.deleteWordBackward() }
            )
        case .shift:
            actions.toggleShift()
        case .globe:
            if let event { actions.handleInputModeList(from: view, event: event) }
        case .space:
            touch.longPressTask = Task { [weak self] in
                do { try await Task.sleep(for: Self.trackpadDelay) } catch { return }
                self?.startTrackpad(for: id)
            }
        case .returnKey, .modeSwitch, .emoji, .dismiss:
            break
        }
        touches[id] = touch
    }

    func touchMoved(_ id: ObjectIdentifier, point: CGPoint, key: PlacedKey?, view: UIView, event: UIEvent?) {
        guard var touch = touches[id] else { return }

        if case .globe = touch.key.kind {
            if let event { actions.handleInputModeList(from: view, event: event) }
            return
        }

        // Geste Gboard : glisser vers la gauche sur ⌫ efface mot par mot.
        if case .delete = touch.key.kind, state.settings.backspaceSwipeDelete {
            let step = max(24, geometry.keyPitch * 0.58)
            if let lastX = touch.deleteSwipeX {
                if lastX - point.x >= step {
                    actions.deleteWordBackward()
                    feedback.selectionChanged()
                    touch.deleteSwipeX = point.x
                    touches[id] = touch
                }
            } else if touch.startPoint.x - point.x >= step {
                deleteRepeater.stop()
                actions.deleteWordBackward()
                feedback.selectionChanged()
                touch.deleteSwipeX = point.x
                touches[id] = touch
            }
            return
        }

        if trackpad != nil {
            trackpad?.move(to: point, time: event?.timestamp ?? CACurrentMediaTime())
            return
        }

        // Glissement horizontal sur espace : trackpad immédiat.
        if case .space = touch.key.kind {
            touch.spacePoint = point
            touches[id] = touch
            if abs(point.x - touch.startPoint.x) > geometry.keyPitch * Self.trackpadDragThreshold {
                startTrackpad(for: id)
            }
            return
        }

        if touch.showsAccents {
            let previous = state.accentPopup?.selectedIndex
            state.accentPopup?.select(atX: point.x)
            if state.accentPopup?.selectedIndex != previous { feedback.selectionChanged() }
            return
        }

        // Swipe en cours : on prolonge le tracé.
        if var path = touch.swipePath {
            guard let last = path.last, hypot(point.x - last.x, point.y - last.y) >= Self.swipeSampling else { return }
            path.append(point)
            touch.swipePath = path
            touches[id] = touch
            state.swipeTrail = path
            return
        }

        // Début d'un swipe : un seul doigt, parti d'une lettre, assez loin du point de départ.
        let travel = hypot(point.x - touch.startPoint.x, point.y - touch.startPoint.y)
        if travel > geometry.keyPitch * Self.swipeThreshold, touches.count == 1, state.mode == .letters,
           case .character(let base) = touch.key.kind, base.first?.isLetter == true, actions.canSwipe {
            touch.longPressTask?.cancel()
            touch.longPressTask = nil
            release(touch.key)
            touch.swipePath = [touch.startPoint, point]
            touches[id] = touch
            state.swipeTrail = [touch.startPoint, point]
            return
        }

        // Glisser d'une lettre à une autre change la lettre visée (validée au relâchement).
        guard touch.key.kind.isCharacter, let key, key.kind.isCharacter, key.id != touch.key.id,
              !touch.key.touchFrame.insetBy(dx: -geometry.keyPitch * 0.12, dy: -geometry.keyPitch * 0.12).contains(point)
        else { return }
        touch.longPressTask?.cancel()
        release(touch.key)
        press(key)
        touch.key = key
        touch.longPressTask = makeLongPressTask(for: id, key: key)
        touches[id] = touch
    }

    func touchEnded(_ id: ObjectIdentifier, point: CGPoint, view: UIView, event: UIEvent?) {
        guard let touch = touches.removeValue(forKey: id) else { return }
        touch.longPressTask?.cancel()
        release(touch.key)

        if trackpad != nil {
            trackpad?.move(to: point, time: event?.timestamp ?? CACurrentMediaTime())
            tickCursor()
            stopTrackpad()
            return
        }

        if var path = touch.swipePath {
            if path.last != point { path.append(point) }
            state.swipeTrail = []
            if let flick = resolveFlick(for: touch.originKey, start: touch.startPoint, end: point, maxTravel: Self.pathSpread(path)) {
                actions.insertText(flick)
                feedback.selectionChanged()
                return
            }
            if actions.insertSwipe(path: path, geometry: geometry) { feedback.keyDown(.space) }
            return
        }

        if touch.showsAccents {
            if let accent = state.accentPopup?.selected { actions.insertText(accent) }
            state.accentPopup = nil
            return
        }

        if let flick = resolveFlick(for: touch.originKey, start: touch.startPoint, end: point, maxTravel: hypot(point.x - touch.startPoint.x, point.y - touch.startPoint.y)) {
            actions.insertText(flick)
            feedback.selectionChanged()
            return
        }

        switch touch.key.kind {
        case .character(let base): actions.insertCharacter(base)
        case .space:
            feedback.keyDown(.space)
            actions.insertSpace()
        case .returnKey: if actions.canSubmit { actions.insertNewline() }
        case .modeSwitch(let mode): actions.switchMode(mode)
        case .emoji: actions.showPanel(.emoji)
        case .dismiss: actions.dismissKeyboard()
        case .delete: deleteRepeater.stop()
        case .globe: if let event { actions.handleInputModeList(from: view, event: event) }
        case .shift: break
        }
    }

    func touchCancelled(_ id: ObjectIdentifier) {
        guard let touch = touches.removeValue(forKey: id) else { return }
        touch.longPressTask?.cancel()
        release(touch.key)
        if touch.showsAccents { state.accentPopup = nil }
        if touch.swipePath != nil { state.swipeTrail = [] }
        if trackpad != nil { stopTrackpad() }
        if case .delete = touch.key.kind { deleteRepeater.stop() }
    }

    /// ⌫ réellement maintenu : suivi par le coordinateur ET doigt encore posé selon UIKit.
    /// Vérifié avant chaque suppression répétée : aucun chemin oublié ne peut laisser ⌫ « coincé ».
    private var isDeleteHeld: Bool {
        touches.values.contains { touch in
            guard case .delete = touch.key.kind, let uiTouch = touch.uiTouch else { return false }
            return uiTouch.phase != .ended && uiTouch.phase != .cancelled
        }
    }

    /// Remise à zéro quand le clavier disparaît.
    func reset() {
        touches.values.forEach { $0.longPressTask?.cancel() }
        touches.removeAll()
        deleteRepeater.stop()
        state.pressedKeyIDs.removeAll()
        state.previewKey = nil
        state.accentPopup = nil
        state.swipeTrail = []
        state.assign(\.isTrackpadActive, false)
        stopCursorLink()
        trackpad = nil
    }

    // MARK: Trackpad

    private func startTrackpad(for id: ObjectIdentifier) {
        guard var touch = touches[id], trackpad == nil else { return }
        touch.longPressTask?.cancel()
        touch.longPressTask = nil
        let origin = touch.spacePoint ?? touch.startPoint
        trackpad = TrackpadMotion(origin: origin, time: CACurrentMediaTime())
        touches[id] = touch
        // Les autres doigts encore posés sont abandonnés (⌫ maintenu compris : sa répétition s'arrête,
        // sinon plus rien ne l'arrêterait puisque son relâchement serait ignoré).
        for (otherID, other) in touches where otherID != id {
            other.longPressTask?.cancel()
            if case .delete = other.key.kind { deleteRepeater.stop() }
            release(other.key)
            touches[otherID] = nil
        }
        release(touch.key)
        state.assign(\.isTrackpadActive, true)
        feedback.trackpadStarted()
        startCursorLink()
        actions.beginTrackpad()
    }

    /// Une seule mise à jour par image, au dernier point connu du doigt.
    private func tickCursor() {
        guard let steps = trackpad?.takeSteps(),
              steps.characters != 0 || steps.words != 0 || steps.lines != 0 else { return }
        actions.moveCursor(characters: steps.characters, words: steps.words, lines: steps.lines)
    }

    private func startCursorLink() {
        guard cursorLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkTarget { [weak self] in self?.tickCursor() },
                                 selector: #selector(DisplayLinkTarget.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        cursorLink = link
    }

    private func stopCursorLink() {
        cursorLink?.invalidate()
        cursorLink = nil
    }

    private func stopTrackpad() {
        trackpad = nil
        stopCursorLink()
        state.assign(\.isTrackpadActive, false)
        actions.cursorMoved()
    }

    // MARK: Interne

    /// Un appui encore en cours est validé avant la touche suivante.
    private func commitPendingTyping() {
        for (id, touch) in touches where !touch.showsAccents && touch.swipePath == nil {
            guard touch.key.kind.isCharacter || touch.key.kind == .space else { continue }
            touch.longPressTask?.cancel()
            release(touch.key)
            touches[id] = nil
            if case .character(let base) = touch.key.kind {
                actions.insertCharacter(base)
            } else {
                feedback.keyDown(.space)
                actions.insertSpace()
            }
        }
    }

    private func press(_ key: PlacedKey) {
        state.pressedKeyIDs.insert(key.id)
        if key.kind.isCharacter, state.device == .phone, state.settings.keyPreviewEnabled {
            state.previewKey = key
        }
    }

    private func release(_ key: PlacedKey) {
        state.pressedKeyIDs.remove(key.id)
        if state.previewKey?.id == key.id { state.previewKey = nil }
    }

    private func makeLongPressTask(for id: ObjectIdentifier, key: PlacedKey) -> Task<Void, Never>? {
        guard case .character(let base) = key.kind else { return nil }
        let variants = AccentMap.variants(for: base, uppercase: state.isUppercase, language: state.language)
        guard !variants.isEmpty else { return nil }
        return Task { [weak self] in
            do { try await Task.sleep(for: Self.longPressDelay) } catch { return }
            self?.showAccents(for: id, key: key, variants: variants)
        }
    }

    private func showAccents(for id: ObjectIdentifier, key: PlacedKey, variants: [String]) {
        guard var touch = touches[id], touch.key.id == key.id else { return }
        touch.showsAccents = true
        touches[id] = touch
        state.previewKey = nil
        state.accentPopup = AccentPopup(key: key, variants: variants, containerWidth: geometry.size.width)
        feedback.selectionChanged()
    }

    /// Détecte un glissement rapide vertical vers le haut sur une touche (accents / chiffres / ponctuation).
    private func resolveFlick(for key: PlacedKey, start: CGPoint, end: CGPoint, maxTravel: CGFloat) -> String? {
        guard state.mode == .letters, case .character(let base) = key.kind else { return nil }
        let allowDigits = state.settings.numberHintsEnabled && !state.settings.numberRow && key.row == 0
        guard state.settings.punctuationFlickEnabled || allowDigits else { return nil }
        let pitch = max(24, geometry.keyPitch)
        let dx = end.x - start.x
        let dy = end.y - start.y
        // Doit partir nettement vers le haut, sans grand détour horizontal (ne gêne pas le swipe).
        guard dy <= -pitch * 0.48,
              abs(dy) >= abs(dx) * 1.6,
              maxTravel <= pitch * 2.0 else { return nil }
        let parts = key.id.split(separator: "-")
        let col = parts.count == 2 ? Int(parts[1]) : nil
        return FrenchFlickMap.value(
            for: base,
            uppercase: state.isUppercase,
            row: key.row,
            column: col,
            numberRowVisible: state.settings.numberRow,
            language: state.language
        )
    }

    private static func pathSpread(_ path: [CGPoint]) -> CGFloat {
        guard let first = path.first else { return 0 }
        return path.reduce(0) { max($0, hypot($1.x - first.x, $1.y - first.y)) }
    }
}

/// Cible Objective-C de CADisplayLink (qui retient fortement sa cible : on passe par une closure faible).
@MainActor
private final class DisplayLinkTarget: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func tick() { action() }
}
