import Foundation

public enum ScrollDirection: String, Sendable, Equatable, CaseIterable { case up, down, left, right }

public enum Modifier: String, Sendable, Equatable, Hashable, CaseIterable { case command, option, control, shift }

/// A key press. `key` is either a single character or a named key from `KeyCombo.namedKeys`.
public struct KeyCombo: Sendable, Equatable, Hashable {
    public static let namedKeys: Set<String> = [
        "return", "escape", "tab", "space", "delete", "forwarddelete",
        "up", "down", "left", "right", "home", "end", "pageup", "pagedown",
    ]

    public let key: String
    public let modifiers: Set<Modifier>

    public init(_ key: String, _ modifiers: Set<Modifier> = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    public var isValid: Bool { key.count == 1 || Self.namedKeys.contains(key) }

    public var description: String {
        let order: [Modifier] = [.control, .option, .shift, .command]
        return (order.filter(modifiers.contains).map { $0.rawValue.capitalized } + [key.capitalized]).joined(separator: "+")
    }
}

/// Everything the app can do to the Mac. There is deliberately no "run shell command" action.
public enum Action: Sendable, Equatable {
    case openApp(String)
    case click(Int)
    /// Click by visible name. The engine turns this into `click` before the safety check.
    case clickLabel(String)
    /// A position in the front window from 0 to 1, only produced by the optional screenshot fallback.
    case clickPoint(x: Double, y: Double)
    case type(String)
    case press(KeyCombo)
    case scroll(ScrollDirection, pages: Int)
    case nextWindow
    case showNumbers
    case hideNumbers
    case finish(String)

    public var summary: String {
        switch self {
        case .openApp(let name): "Open \(name)"
        case .click(let id): "Click item \(id)"
        case .clickLabel(let label): "Click \"\(label)\""
        case .clickPoint: "Click a point in the window"
        case .type(let text): "Type \"\(text.count > 60 ? text.prefix(60) + "..." : text[...])\""
        case .press(let combo): "Press \(combo.description)"
        case .scroll(let direction, _): "Scroll \(direction.rawValue)"
        case .nextWindow: "Switch window"
        case .showNumbers: "Show numbers"
        case .hideNumbers: "Hide numbers"
        case .finish(let message): message.isEmpty ? "Done" : message
        }
    }
}

/// Where an action came from. The model reads the screen, so its actions get stricter checks.
public enum Origin: Sendable, Equatable {
    /// Parsed directly from the user's own words.
    case user
    /// Proposed by a language model working on this instruction.
    case model(instruction: String)
}
