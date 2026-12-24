import Foundation

/// Turns simple commands into actions with fixed rules and no model.
/// Returns nil when it is not sure, and the instruction then goes to the local model.
public struct CommandParser: Sendable {
    let apps: [String: String]

    static let aliases = [
        "chrome": "Google Chrome", "vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "word": "Microsoft Word",
        "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint", "settings": "System Settings", "system preferences": "System Settings",
    ]

    public init(installedApps: [String]) {
        apps = Dictionary(installedApps.map { (Self.key($0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func key(_ name: String) -> String { Words.normalize(name).replacingOccurrences(of: " ", with: "") }

    public func appName(_ spoken: String) -> String? {
        var name = Words.normalize(spoken)
        for prefix in ["the ", "my "] where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        for suffix in [" app", " application"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        if let hit = apps[Self.key(name)] { return hit }
        if let alias = Self.aliases[name] { return apps[Self.key(alias)] }
        return nil
    }

    public func parse(_ text: String) -> [Action]? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacing(/^(?:(?:hey|ok|okay|please|now|can you|could you)[ ,]+)+/.ignoresCase(), with: "")
        text = text.replacing(/[ ,]+please[.!?]*$/.ignoresCase(), with: "")
        guard !text.isEmpty else { return nil }

        // Dictation takes everything after it, word for word.
        if let match = text.wholeMatch(of: /dictate[ :,]+(.+)/.ignoresCase().dotMatchesNewlines()) { return [.type(String(match.1))] }

        // Several commands: "open Notes and press command n", "open TextEdit, type hello, then press return".
        for match in text.matches(of: /(?:\s*,)?\s+(?:and then|then|and)\s+|\s*[,.]\s+/.ignoresCase()) {
            let head = String(text[..<match.range.lowerBound]), tail = String(text[match.range.upperBound...])
            guard let first = single(head) else { continue }
            // Typed text may contain "and" or commas, so only "then" ends it.
            if isTyping(first), !isQuoted(head), !match.output.lowercased().contains("then") { continue }
            if let rest = parse(tail) { return [first] + rest }
        }
        return single(text).map { [$0] }
    }

    private func isTyping(_ action: Action) -> Bool { if case .type = action { true } else { false } }

    private func isQuoted(_ command: String) -> Bool { command.wholeMatch(of: /\w+\s+["“].*["”]/) != nil }

    func single(_ raw: String) -> Action? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = text.wholeMatch(of: /(?:type|write)[ :,]+(.+)/.ignoresCase().dotMatchesNewlines()) {
            var body = String(match.1)
            if let quoted = body.wholeMatch(of: /["“](.*)["”][.]?/.dotMatchesNewlines()) { return .type(String(quoted.1)) }
            // "write an email about..." asks for new text, so it belongs to the model.
            if text.lowercased().hasPrefix("write"), body.wholeMatch(of: /(?:a|an|the|me|to|some|my)\s.*/.ignoresCase()) != nil { return nil }
            // A closing quote with more words after it is several commands.
            if body.hasPrefix("\"") || body.hasPrefix("“") { return nil }
            body = body.trimmingCharacters(in: .whitespaces)
            return .type(body)
        }

        let command = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        switch command {
        case "switch window", "next window", "switch windows": return .nextWindow
        case "show numbers", "show labels": return .showNumbers
        case "hide numbers", "hide labels": return .hideNumbers
        case "go back": return .press(KeyCombo("[", [.command]))
        case "undo", "undo that", "scratch that": return .press(KeyCombo("z", [.command]))
        case "redo", "redo that": return .press(KeyCombo("z", [.command, .shift]))
        case "copy", "copy that": return .press(KeyCombo("c", [.command]))
        case "paste", "paste that": return .press(KeyCombo("v", [.command]))
        case "select all": return .press(KeyCombo("a", [.command]))
        case "new tab": return .press(KeyCombo("t", [.command]))
        case "new line": return .press(KeyCombo("return"))
        default: break
        }
        if let match = command.wholeMatch(of: /(?:open|launch|start|switch to|go to|show me|bring up)\s+(.+)/) {
            return appName(String(match.1)).map(Action.openApp)
        }
        if let match = command.wholeMatch(of: /(?:scroll|page)\s+(up|down|left|right)(?:\s+(?:by\s+)?(a lot|\w+)(?:\s+(?:pages?|times?))?)?/) {
            guard let direction = ScrollDirection(rawValue: String(match.1)) else { return nil }
            guard let amount = match.2 else { return .scroll(direction, pages: 1) }
            guard let pages = amount == "a lot" ? 5 : Self.number(String(amount)), (1...20).contains(pages) else { return nil }
            return .scroll(direction, pages: pages)
        }
        if let match = command.wholeMatch(of: /(?:click|press|tap|choose|select)\s+(?:on\s+)?(?:number|item)\s+(\w+(?:[ -]\w+)?)/) {
            return Self.number(String(match.1)).map(Action.click)
        }
        if let match = command.wholeMatch(of: /(?:press|hit)\s+(?:the\s+)?(.+?)(?:\s+key)?/), let combo = Self.keyCombo(String(match.1)) {
            return .press(combo)
        }
        if let match = text.wholeMatch(of: /(?:click|tap|press)\s+(?:on\s+)?(?:the\s+)?(.+?)(?:\s+(?:button|link|tab|menu|checkbox))?[.!]?/.ignoresCase()) {
            let label = String(match.1)
            if let number = Self.number(label.lowercased()) { return .click(number) }
            // Long descriptions such as "the second email from Anna" need the model.
            return label.split(separator: " ").count <= 5 ? .clickLabel(label) : nil
        }
        return nil
    }

    private static let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
                                "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    /// Reads "12", "twelve" and "forty two".
    public static func number(_ text: String) -> Int? {
        if let value = Int(text) { return value >= 0 ? value : nil }
        if let value = ["once": 1, "twice": 2][text] ?? small.firstIndex(of: text) { return value }
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        guard let ten = parts.first.flatMap({ tens.firstIndex(of: $0) }).map({ ($0 + 2) * 10 }) else { return nil }
        if parts.count == 1 { return ten }
        guard parts.count == 2, let unit = small.firstIndex(of: parts[1]), (1...9).contains(unit) else { return nil }
        return ten + unit
    }

    static let keyNames = [
        "enter": "return", "return": "return", "esc": "escape", "escape": "escape", "tab": "tab", "space": "space", "spacebar": "space",
        "space bar": "space", "delete": "delete", "backspace": "delete", "forward delete": "forwarddelete", "up": "up", "down": "down",
        "left": "left", "right": "right", "up arrow": "up", "down arrow": "down", "left arrow": "left", "right arrow": "right",
        "arrow up": "up", "arrow down": "down", "arrow left": "left", "arrow right": "right", "home": "home", "end": "end",
        "page up": "pageup", "page down": "pagedown", "pageup": "pageup", "pagedown": "pagedown", "plus": "+", "minus": "-", "equals": "=",
        "forwarddelete": "forwarddelete",
    ]
    static let modifierNames: [String: Modifier] = [
        "command": .command, "cmd": .command, "option": .option, "alt": .option, "control": .control, "ctrl": .control, "shift": .shift,
    ]

    /// Understands "command shift z", "cmd+s", "return" and "page down".
    public static func keyCombo(_ spoken: String) -> KeyCombo? {
        var words = spoken.lowercased().split(whereSeparator: { $0 == " " || ($0 == "+" && spoken.count > 1) }).map(String.init)
        var modifiers: Set<Modifier> = []
        while let first = words.first, let modifier = modifierNames[first] {
            modifiers.insert(modifier)
            words.removeFirst()
        }
        let rest = words.joined(separator: " ")
        if let named = keyNames[rest] { return KeyCombo(named, modifiers) }
        return rest.count == 1 ? KeyCombo(rest, modifiers) : nil
    }
}
