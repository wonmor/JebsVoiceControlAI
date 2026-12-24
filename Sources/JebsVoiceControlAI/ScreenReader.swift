import AppKit
import ApplicationServices
import Carbon
import VoiceControlCore

/// Reads the front window through the Accessibility tree. This is much quicker than looking at pixels.
@MainActor final class ScreenReader: ScreenReading {
    /// The Accessibility objects behind the numbers in the last snapshot.
    private(set) var handles: [Int: AXUIElement] = [:]
    private(set) var last: ScreenSnapshot?

    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXTab", "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXCell", "AXRow", "AXSwitch",
    ]
    private static let attributes = [
        "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXIdentifier", "AXValue", "AXPosition", "AXSize", "AXChildren", "AXHelp", "AXURL", "AXPlaceholderValue",
    ] as CFArray

    private struct Node {
        var role = "", subrole = "", title = "", details = "", identifier = "", value = "", help = "", url = "", placeholder = ""
        var frame = CGRect.zero
        var children: [AXUIElement] = []
        var isSecure: Bool { subrole == "AXSecureTextField" }
        var label: String { [title, details, placeholder, help].first { !$0.isEmpty } ?? "" }
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    func snapshot() async throws -> ScreenSnapshot {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return ScreenSnapshot(appName: "", bundleID: "")
        }
        var result = ScreenSnapshot(appName: app.localizedName ?? "", bundleID: app.bundleIdentifier ?? "", processID: app.processIdentifier,
                                    secureInput: IsSecureEventInputEnabled(), isReadable: Self.isTrusted)
        handles = [:]
        guard Self.isTrusted else { return result }

        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        // Apps built on Electron only build their tree when asked.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        if let focused = Self.element(root, "AXFocusedUIElement") {
            let node = Self.read(focused)
            result.focused = Self.make(node, id: 0, label: node.label)
        }

        var queue: [(AXUIElement, Int)] = []
        if let window = Self.element(root, "AXFocusedWindow") ?? Self.element(root, "AXMainWindow") {
            result.windowTitle = Self.string(window, "AXTitle")
            result.url = Self.string(window, "AXDocument")
            queue.append((window, 0))
        }
        if let menu = Self.element(root, "AXMenuBar") { queue.append((menu, 0)) }

        // Breadth first with firm limits, so a huge page cannot stall the app.
        let deadline = ContinuousClock.now + .milliseconds(900)
        var index = 0, next = 1
        while index < queue.count, index < 1_500, next <= 200, ContinuousClock.now < deadline {
            let (handle, depth) = queue[index]
            index += 1
            if index % 50 == 0 { await Task.yield(); try Task.checkCancellation() }
            let node = Self.read(handle)
            if node.role == "AXWebArea", !node.url.isEmpty { result.url = node.url }
            if Self.interactiveRoles.contains(node.role), node.role == "AXMenuBarItem" || (node.frame.width > 1 && node.frame.height > 1) {
                var label = node.label
                if label.isEmpty { label = Self.innerText(node.children) }
                handles[next] = handle
                result.elements.append(Self.make(node, id: next, label: label))
                next += 1
            }
            // Closed menus are not on screen. An open one appears as a child of its selected title.
            if node.role == "AXMenuBarItem", !Self.isSelected(handle) { continue }
            if depth < 40 { queue += node.children.prefix(300).map { ($0, depth + 1) } }
        }
        last = result
        return result
    }

    /// Reads one element again right before it is used.
    func current(_ handle: AXUIElement) -> ScreenElement {
        let node = Self.read(handle)
        return Self.make(node, id: 0, label: node.label.isEmpty ? Self.innerText(node.children) : node.label)
    }

    func focusIsSecure(processID: pid_t) -> Bool {
        if IsSecureEventInputEnabled() { return true }
        guard let focused = Self.element(AXUIElementCreateApplication(processID), "AXFocusedUIElement") else { return false }
        return Self.string(focused, "AXSubrole") == "AXSecureTextField"
    }

    static func frontWindowFrame(processID: pid_t) -> CGRect? {
        guard let window = element(AXUIElementCreateApplication(processID), "AXFocusedWindow") else { return nil }
        let frame = read(window).frame
        return frame.isEmpty ? nil : frame
    }

    // MARK: Accessibility helpers

    private static func make(_ node: Node, id: Int, label: String) -> ScreenElement {
        ScreenElement(id: id, role: node.role, label: String(label.prefix(200)), identifier: node.identifier,
                      value: node.isSecure ? "" : String(node.value.prefix(200)), isSecure: node.isSecure, frame: node.frame)
    }

    private static func innerText(_ children: [AXUIElement]) -> String {
        var parts: [String] = []
        for child in children.prefix(4) {
            let node = read(child)
            if node.isSecure { continue }
            let own = node.role == "AXStaticText" && !node.value.isEmpty ? node.value : node.label
            if !own.isEmpty { parts.append(own) } else if let first = node.children.first {
                let inner = read(first)
                if inner.role == "AXStaticText" { parts.append(inner.value) }
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func isSelected(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, "AXSelected" as CFString, &value)
        return (value as? Bool) ?? false
    }

    static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, name as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func string(_ element: AXUIElement, _ name: String) -> String {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return text(value)
    }

    private static func text(_ value: Any?) -> String {
        if let string = value as? String { return string }
        if let url = value as? URL { return url.absoluteString }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private static func read(_ element: AXUIElement) -> Node {
        var raw: CFArray?
        var node = Node()
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &raw) == .success, let values = raw as? [Any], values.count == 12
        else { return node }
        node.role = text(values[0])
        node.subrole = text(values[1])
        node.title = text(values[2])
        node.details = text(values[3])
        node.identifier = text(values[4])
        if !node.isSecure { node.value = text(values[5]) }
        var origin = CGPoint.zero, size = CGSize.zero
        let position = values[6] as CFTypeRef, extent = values[7] as CFTypeRef
        if CFGetTypeID(position) == AXValueGetTypeID() { AXValueGetValue(position as! AXValue, .cgPoint, &origin) }
        if CFGetTypeID(extent) == AXValueGetTypeID() { AXValueGetValue(extent as! AXValue, .cgSize, &size) }
        node.frame = CGRect(origin: origin, size: size)
        node.children = (values[8] as? [AXUIElement]) ?? []
        node.help = text(values[9])
        node.url = text(values[10])
        node.placeholder = text(values[11])
        return node
    }
}
