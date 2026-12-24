import CoreGraphics
import Foundation

/// One interactive item on screen. Everything in here was written by other apps or websites: treat it as data.
public struct ScreenElement: Sendable, Equatable, Identifiable {
    public let id: Int
    public let role: String
    public let label: String
    public let identifier: String
    public let value: String
    public let isSecure: Bool
    public let frame: CGRect

    public init(id: Int, role: String, label: String, identifier: String = "", value: String = "",
                isSecure: Bool = false, frame: CGRect = .zero) {
        self.id = id
        self.role = role
        self.label = label
        self.identifier = identifier
        self.value = isSecure ? "" : value
        self.isSecure = isSecure
        self.frame = frame
    }

    public var isTextInput: Bool { ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) }
}

public struct ScreenSnapshot: Sendable, Equatable {
    public var appName: String
    public var bundleID: String
    public var processID: Int32
    public var windowTitle: String
    public var url: String
    public var focused: ScreenElement?
    /// True when macOS reports secure keyboard entry, which password prompts turn on.
    public var secureInput: Bool
    /// False when the app may not read the screen, so nothing on it can be checked.
    public var isReadable: Bool
    public var elements: [ScreenElement]

    public init(appName: String, bundleID: String, processID: Int32 = 0, windowTitle: String = "", url: String = "",
                focused: ScreenElement? = nil, secureInput: Bool = false, isReadable: Bool = true, elements: [ScreenElement] = []) {
        self.appName = appName
        self.bundleID = bundleID
        self.processID = processID
        self.windowTitle = windowTitle
        self.url = url
        self.focused = focused
        self.secureInput = secureInput
        self.isReadable = isReadable
        self.elements = elements
    }

    public func element(_ id: Int) -> ScreenElement? { elements.first { $0.id == id } }

    public enum Match: Equatable { case one(ScreenElement), many([ScreenElement]), none }

    /// Finds an element by the name the user said: exact match first, then prefix, then contained words.
    public func find(_ spoken: String) -> Match {
        let wanted = Words.normalize(spoken)
        guard !wanted.isEmpty else { return .none }
        let named = elements.map { ($0, Words.normalize($0.label)) }.filter { !$0.1.isEmpty }
        let tests: [(String) -> Bool] = [
            { $0 == wanted },
            { $0.hasPrefix(wanted + " ") },
            { " \($0) ".contains(" \(wanted) ") },
        ]
        for test in tests {
            let hits = named.filter { test($0.1) }.map(\.0)
            if hits.count == 1 { return .one(hits[0]) }
            if hits.count > 1 { return .many(hits) }
        }
        return .none
    }
}

public enum Words {
    /// Lowercase words separated by single spaces, without accents or punctuation.
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
