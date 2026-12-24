import AppKit
import Carbon

/// System-wide shortcuts through the Carbon hot key service, which needs no permission.
@MainActor final class HotKeys {
    enum Kind: UInt32 { case talk = 1, command, escape }

    var onPress: (Kind) -> Void = { _ in }
    var onRelease: (Kind) -> Void = { _ in }
    private var references: [Kind: EventHotKeyRef] = [:]
    private static let signature: OSType = 0x4A56_4341

    init() {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let raw = id.id
            MainActor.assumeIsolated {
                let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
                guard let kind = Kind(rawValue: raw) else { return }
                if pressed { keys.onPress(kind) } else { keys.onRelease(kind) }
            }
            return noErr
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    @discardableResult func register(_ kind: Kind, key: Int, modifiers: Int) -> Bool {
        unregister(kind)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: Self.signature, id: kind.rawValue),
                                         GetApplicationEventTarget(), 0, &reference)
        references[kind] = reference
        return status == noErr
    }

    func unregister(_ kind: Kind) {
        if let reference = references.removeValue(forKey: kind) { UnregisterEventHotKey(reference) }
    }
}

/// Notices when the user takes over with the mouse or keyboard.
@MainActor final class TakeoverWatcher {
    private var monitors: [Any] = []
    private var travelled: CGFloat = 0
    var isPaused = false { didSet { travelled = 0 } }

    func start(_ onTakeover: @escaping @MainActor (String) -> Void) {
        stop()
        travelled = 0
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        // Events sent to other apps. macOS only reports keys here when Accessibility is granted, and so is acting.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event, onTakeover) }
        }) { monitors.append(monitor) }
    }

    private func handle(_ event: NSEvent, _ onTakeover: (String) -> Void) {
        guard !isPaused, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Performer.eventTag else { return }
        switch event.type {
        case .mouseMoved, .leftMouseDragged:
            // Ignore a bumped desk.
            travelled += hypot(event.deltaX, event.deltaY)
            if travelled > 12 { onTakeover("You moved the mouse, so it stopped.") }
        case .scrollWheel:
            // Leftover momentum from an earlier swipe is not a takeover.
            if event.momentumPhase.isEmpty { onTakeover("You scrolled, so it stopped.") }
        case .keyDown:
            onTakeover("You used the keyboard, so it stopped.")
        default:
            onTakeover("You clicked, so it stopped.")
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
