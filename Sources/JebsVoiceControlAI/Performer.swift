import AppKit
import ApplicationServices
import VoiceControlCore

enum PerformFailure: Error, LocalizedError {
    case needsAccessibility, appNotFound(String), appDidNotOpen(String), changed, passwordField

    var errorDescription: String? {
        switch self {
        case .needsAccessibility: "Clicking and typing need the Accessibility permission. Open Settings from the menu bar icon."
        case .appNotFound(let name): "No app called \(name) was found."
        case .appDidNotOpen(let name): "\(name) did not come to the front in time."
        case .changed: "Stopped because the screen changed before the step could run."
        case .passwordField: "This app never types into password fields."
        }
    }
}

/// Carries out approved actions. It can only be handed an `ApprovedAction`, which only the safety gate creates.
@MainActor final class Performer: ActionPerforming {
    /// Marks our own events, so the app can tell them from the user's mouse and keyboard.
    static let eventTag: Int64 = 0x4A56_4331

    let reader: ScreenReader
    let apps: InstalledApps
    var onNumbers: (ScreenSnapshot?) -> Void = { _ in }
    var aroundEscape: (() -> Void) -> Void = { $0() }

    init(reader: ScreenReader, apps: InstalledApps) {
        self.reader = reader
        self.apps = apps
    }

    func perform(_ approved: ApprovedAction) async throws {
        try Task.checkCancellation()
        let screen = approved.screen
        switch approved.action {
        case .openApp(let name):
            try await open(name)
            return
        case .finish, .clickLabel:
            return
        case .hideNumbers:
            onNumbers(nil)
            return
        default:
            break
        }

        guard ScreenReader.isTrusted else { throw PerformFailure.needsAccessibility }
        try checkFront(screen)

        switch approved.action {
        case .click(let id):
            guard let handle = reader.handles[id], let expected = screen.element(id) else { throw PerformFailure.changed }
            let now = reader.current(handle)
            guard now.role == expected.role, now.label == expected.label, !now.isSecure else { throw PerformFailure.changed }
            try click(handle, now)
        case .clickPoint(let x, let y):
            guard let frame = ScreenReader.frontWindowFrame(processID: screen.processID) else { throw PerformFailure.changed }
            mouseClick(at: CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y))
        case .type(let text):
            try await type(text, on: screen)
        case .press(let combo):
            if reader.focusIsSecure(processID: screen.processID), combo != KeyCombo("escape") { throw PerformFailure.passwordField }
            if combo.key == "escape" { aroundEscape { press(combo) } } else { press(combo) }
        case .scroll(let direction, let pages):
            try await scroll(direction, pages: pages, on: screen)
        case .nextWindow:
            press(KeyCombo("`", [.command]))
        case .showNumbers:
            onNumbers(screen)
        case .openApp, .finish, .clickLabel, .hideNumbers:
            break
        }
    }

    private func checkFront(_ screen: ScreenSnapshot) throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == screen.processID else { throw PerformFailure.changed }
    }

    private func open(_ name: String) async throws {
        guard let url = apps.url(for: name) else { throw PerformFailure.appNotFound(name) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        for _ in 0..<100 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw PerformFailure.appDidNotOpen(name)
    }

    private func click(_ handle: AXUIElement, _ element: ScreenElement) throws {
        if element.isTextInput {
            if AXUIElementSetAttributeValue(handle, "AXFocused" as CFString, kCFBooleanTrue) == .success { return }
        } else if AXUIElementPerformAction(handle, "AXPress" as CFString) == .success {
            return
        }
        guard !element.frame.isEmpty else { throw PerformFailure.changed }
        let point = CGPoint(x: element.frame.midX, y: element.frame.midY)
        // Something else may lie on top of it. Only click if this app owns that spot.
        var owner: pid_t = 0, hitOwner: pid_t = 0
        var hit: AXUIElement?
        AXUIElementGetPid(handle, &owner)
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        if let hit { AXUIElementGetPid(hit, &hitOwner) }
        guard owner == hitOwner else { throw PerformFailure.changed }
        mouseClick(at: point)
    }

    private func type(_ text: String, on screen: ScreenSnapshot) async throws {
        // Small pieces, with every check repeated before each one.
        var piece = ""
        func flush() throws {
            guard !piece.isEmpty else { return }
            try check()
            let units = Array(piece.utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(event)
            }
            piece = ""
        }
        func check() throws {
            try Task.checkCancellation()
            try checkFront(screen)
            if reader.focusIsSecure(processID: screen.processID) { throw PerformFailure.passwordField }
        }
        // Calculator reads key presses one at a time.
        let size = screen.bundleID.lowercased() == "com.apple.calculator" ? 1 : 12
        for character in text {
            if character.isNewline || character == "\t" {
                try flush()
                try check()
                press(KeyCombo(character == "\t" ? "tab" : "return"))
            } else {
                piece.append(character)
                if piece.count >= size { try flush() }
            }
            if piece.isEmpty { try await Task.sleep(for: .milliseconds(6)) }
        }
        try flush()
    }

    private func scroll(_ direction: ScrollDirection, pages: Int, on screen: ScreenSnapshot) async throws {
        guard let frame = ScreenReader.frontWindowFrame(processID: screen.processID) else { throw PerformFailure.changed }
        let step: Int32 = 60
        let vertical = direction == .up ? step : direction == .down ? -step : 0
        let horizontal = direction == .left ? step : direction == .right ? -step : 0
        let length = direction == .up || direction == .down ? frame.height : frame.width
        for _ in 0..<max(1, Int(length * 0.8 / CGFloat(step)) * pages) {
            try Task.checkCancellation()
            try checkFront(screen)
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0) else { return }
            event.location = CGPoint(x: frame.midX, y: frame.midY)
            post(event)
            try await Task.sleep(for: .milliseconds(4))
        }
    }

    private func mouseClick(at point: CGPoint) {
        for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: .left) else { continue }
            event.flags = []
            post(event)
        }
    }

    private func press(_ combo: KeyCombo) {
        guard let (code, shifted) = KeyCodes.code(for: combo.key) else { return }
        var flags: CGEventFlags = []
        if combo.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if combo.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if combo.modifiers.contains(.control) { flags.insert(.maskControl) }
        if combo.modifiers.contains(.shift) || shifted { flags.insert(.maskShift) }
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
            event.flags = flags
            post(event)
        }
    }

    private func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
        event.post(tap: .cghidEventTap)
    }
}
