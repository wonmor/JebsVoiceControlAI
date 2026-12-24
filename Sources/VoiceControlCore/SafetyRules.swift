import Foundation

public enum Verdict: Sendable, Equatable {
    case allow
    case confirm(String)
    case block(String)
}

/// Decides whether an action may run. This is ordinary code that never consults a model,
/// so text on screen or a confused model cannot switch it off.
public struct SafetyRules: Sendable {
    public static let maxTextLength = 2_000
    let ownBundleID: String

    public init(ownBundleID: String) { self.ownBundleID = ownBundleID }

    // MARK: Lists

    static let passwordManagers: Set<String> = [
        "com.apple.passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx", "com.bitwarden.desktop", "com.lastpass.lastpassmacdesktop", "com.lastpass.lastpass",
        "com.dashlane.dashlanephonefinal", "com.dashlane.dashlane", "org.keepassxc.keepassxc", "com.hicknhacksoftware.macpass",
        "in.sinew.enpass-desktop", "in.sinew.enpass", "com.nordpass.macos.nordpass", "com.nordsec.nordpass", "me.proton.pass.electron",
        "me.proton.pass.catalyst", "com.callpod.keepermac.lite", "com.keepersecurity.passwordmanager", "com.markmcguill.strongbox.mac",
        "com.siber.roboform", "com.outercorner.secrets", "app.keyguard",
    ]
    static let passwordManagerNames = [
        "1password", "bitwarden", "lastpass", "dashlane", "keepass", "keepassxc", "macpass", "enpass", "nordpass", "proton pass",
        "keeper password manager", "strongbox", "roboform", "keychain access", "passwords",
    ]
    static let passwordSites = [
        "1password.com", "1password.eu", "1password.ca", "bitwarden.com", "bitwarden.eu", "lastpass.com", "dashlane.com",
        "passwords.google.com", "nordpass.com", "pass.proton.me", "keepersecurity.com", "keepersecurity.eu", "enpass.io", "roboform.com",
    ]
    /// macOS permission prompts, login prompts and settings.
    static let systemSecurity: Set<String> = [
        "com.apple.systempreferences", "com.apple.systemsettings", "com.apple.securityagent", "com.apple.usernotificationcenter",
        "com.apple.accessibility.universalaccessauthwarn", "com.apple.coreservices.uiagent", "com.apple.localauthentication.uiagent",
        "com.apple.loginwindow", "com.apple.tccd",
    ]
    static let shells: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "dev.warp.warp-preview", "net.kovidgoyal.kitty",
        "org.alacritty", "io.alacritty", "com.mitchellh.ghostty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
        "com.apple.scripteditor2", "com.apple.shortcuts", "com.apple.automator", "com.termius-dmg.mac", "com.raphaelamorim.rio",
    ]
    /// Apps where Return in a text area only makes a new line.
    static let plainEditors: Set<String> = ["com.apple.textedit", "com.apple.notes", "com.apple.iwork.pages", "com.microsoft.word"]
    static let calculators: Set<String> = ["com.apple.calculator"]

    /// Button words that need a yes first. English plus the most common words in several other languages.
    static let riskyWords: Set<String> = Set("""
        send submit post publish share reply forward tweet invite call delete remove erase trash discard clear empty reset format wipe \
        uninstall unsubscribe revoke deactivate terminate buy purchase pay payment order checkout subscribe donate book reserve bid \
        transfer withdraw deposit trade sell confirm approve authorize authorise allow grant accept agree sign install run execute \
        overwrite replace restore merge deploy push release archive block report leave quit restart shutdown logout ok yes continue proceed \
        envoyer supprimer effacer acheter payer commander confirmer accepter publier soumettre oui continuer \
        enviar eliminar borrar comprar pagar confirmar aceptar publicar si continuar excluir apagar \
        senden loschen kaufen bezahlen bestellen bestatigen akzeptieren absenden ja weiter \
        invia elimina cancella acquista paga conferma accetta pubblica \
        verzenden verwijderen kopen betalen bevestigen
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    static let riskyFragments = [
        "dont save", "place order", "check out", "sign out", "log out", "shut down", "one click", "save changes",
        "보내기", "전송", "삭제", "구매", "결제", "확인", "제출", "送信", "削除", "購入", "支払", "確認", "发送", "發送", "删除", "刪除", "购买", "購買", "支付", "提交", "确认",
    ]

    /// Key presses that cannot send, delete or submit anything in ordinary apps. All others are confirmed.
    static let harmlessKeys: Set<KeyCombo> = {
        var keys: Set<KeyCombo> = [
            KeyCombo("escape"), KeyCombo("tab"), KeyCombo("tab", [.shift]), KeyCombo("home"), KeyCombo("end"), KeyCombo("pageup"), KeyCombo("pagedown"),
            KeyCombo("z", [.command, .shift]), KeyCombo("tab", [.command]), KeyCombo("tab", [.control]), KeyCombo("tab", [.control, .shift]),
        ]
        for key in ["c", "a", "z", "v", "n", "t", "f", "g", "l", "s", "`", "=", "+", "-", "0", "[", "]"] { keys.insert(KeyCombo(key, [.command])) }
        for key in ["up", "down", "left", "right"] {
            for modifiers: Set<Modifier> in [[], [.shift], [.option], [.option, .shift]] { keys.insert(KeyCombo(key, modifiers)) }
        }
        return keys
    }()

    // MARK: Decision

    public func check(_ action: Action, on screen: ScreenSnapshot, origin: Origin) -> Verdict {
        switch action {
        case .finish, .hideNumbers:
            return .allow
        case .openApp(let name):
            return checkOpen(name, origin: origin)
        default:
            break
        }

        if let reason = blockedPlace(screen) { return .block(reason) }
        if !screen.isReadable { return .block("Clicking and typing need the Accessibility permission. Choose Settings from the menu bar icon.") }

        switch action {
        case .finish, .hideNumbers, .openApp, .showNumbers, .nextWindow, .scroll:
            return .allow
        case .clickLabel(let label):
            return .block("Could not find \"\(label)\" on screen.")
        case .clickPoint:
            return .confirm("Click a spot that has no readable name in \(screen.appName)?")
        case .click(let id):
            guard let element = screen.element(id) else { return .block("There is no item \(id) on screen.") }
            return checkClick(element, in: screen)
        case .type(let text):
            return checkType(text, on: screen, origin: origin)
        case .press(let combo):
            return checkKey(combo, on: screen)
        }
    }

    /// Places where the app never clicks, types, scrolls or presses keys.
    func blockedPlace(_ screen: ScreenSnapshot) -> String? {
        let bundle = screen.bundleID.lowercased()
        if bundle.isEmpty { return "Could not tell which app is in front." }
        if bundle == ownBundleID.lowercased() { return "This app never operates its own windows." }
        if Self.passwordManagers.contains(bundle) || bundle.hasPrefix("com.1password.") || bundle.hasPrefix("com.agilebits.")
            || Self.passwordManagerNames.contains(Words.normalize(screen.appName)) {
            return "This app never acts in password managers."
        }
        if Self.systemSecurity.contains(bundle) { return "This app never acts in System Settings or macOS security prompts." }
        let url = screen.url.lowercased()
        if url.hasPrefix("chrome://password-manager") || url.contains("://settings/passwords") || url.hasPrefix("about:logins") {
            return "This app never acts in password managers."
        }
        if let host = URLComponents(string: url)?.host,
           Self.passwordSites.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return "This app never acts in password managers."
        }
        return nil
    }

    func checkOpen(_ name: String, origin: Origin) -> Verdict {
        let plain = Words.normalize(name)
        if plain.isEmpty { return .block("No app name was given.") }
        if Self.passwordManagerNames.contains(where: { plain == $0 || plain.hasPrefix($0 + " ") }) {
            return .block("This app never opens password managers.")
        }
        if case .model(let instruction) = origin, !Self.mentions(instruction, name) {
            return .confirm("Open \(name)? You did not mention this app.")
        }
        return .allow
    }

    func checkClick(_ element: ScreenElement, in screen: ScreenSnapshot) -> Verdict {
        if element.isSecure { return .block("This app never touches password fields.") }
        if element.isTextInput { return .allow }
        let label = Words.normalize(element.label)
        if label.isEmpty { return .confirm("Click an item that has no name in \(screen.appName)?") }
        if Self.isRisky(element.label) || Self.isRisky(Self.splitCamelCase(element.identifier)) {
            return .confirm("Click \"\(element.label)\" in \(screen.appName)?")
        }
        if Self.isShell(screen) { return .confirm("Click \"\(element.label)\" in \(screen.appName)?") }
        return .allow
    }

    func checkType(_ text: String, on screen: ScreenSnapshot, origin: Origin) -> Verdict {
        if screen.secureInput || screen.focused?.isSecure == true { return .block("This app never types into password fields.") }
        if text.isEmpty { return .block("There is nothing to type.") }
        if text.count > Self.maxTextLength { return .block("That text is too long to type in one step.") }
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t" }) {
            return .block("The text contains control characters.")
        }
        if Self.isShell(screen) { return .confirm("Type into \(screen.appName), which can run commands?\n\(text)") }
        if Self.calculators.contains(screen.bundleID.lowercased()) { return .allow }
        guard screen.focused?.isTextInput == true else {
            return .confirm("No text field is selected in \(screen.appName), so letters may act as shortcuts. Type anyway?\n\(text)")
        }
        if text.contains(where: { $0.isNewline || $0 == "\t" }), !Self.isPlainEditor(screen) {
            return .confirm("The text has a line break, which may send or submit it in \(screen.appName). Type it?\n\(text)")
        }
        if case .model(let instruction) = origin, !Self.mentions(instruction, text) {
            return .confirm("Type this text, written by the model, into \(screen.appName)?\n\(text)")
        }
        return .allow
    }

    func checkKey(_ combo: KeyCombo, on screen: ScreenSnapshot) -> Verdict {
        guard combo.isValid else { return .block("Unknown key \"\(combo.key)\".") }
        let ask = Verdict.confirm("Press \(combo.description) in \(screen.appName)?")
        let inPasswordField = screen.secureInput || screen.focused?.isSecure == true
        if inPasswordField {
            return combo == KeyCombo("escape") ? .allow : .block("This app never types into password fields.")
        }
        let bundle = screen.bundleID.lowercased()
        let inText = screen.focused?.isTextInput == true
        let plain = combo.modifiers.isEmpty || combo.modifiers == [.shift]

        if Self.isShell(screen) { return combo == KeyCombo("escape") ? .allow : ask }
        if Self.calculators.contains(bundle), plain { return .allow }
        if combo.key == "return" { return plain && Self.isPlainEditor(screen) ? .allow : ask }
        if ["delete", "forwarddelete", "space"].contains(combo.key) { return plain && inText ? .allow : ask }
        if combo.key.count == 1, plain { return inText ? .allow : ask }
        if combo == KeyCombo("x", [.command]) { return inText ? .allow : ask }
        return Self.harmlessKeys.contains(combo) ? .allow : ask
    }

    // MARK: Helpers

    static func isShell(_ screen: ScreenSnapshot) -> Bool {
        if shells.contains(screen.bundleID.lowercased()) { return true }
        // Terminal panels inside code editors.
        let words = Set(Words.normalize(screen.focused?.label ?? "").split(separator: " ").map(String.init))
        return !words.isDisjoint(with: ["terminal", "shell", "console", "zsh", "bash"])
    }

    static func isPlainEditor(_ screen: ScreenSnapshot) -> Bool {
        plainEditors.contains(screen.bundleID.lowercased()) && screen.focused?.role == "AXTextArea"
    }

    static func isRisky(_ label: String) -> Bool {
        let plain = Words.normalize(label)
        return plain.split(separator: " ").contains { riskyWords.contains(String($0)) } || riskyFragments.contains { plain.contains($0) }
    }

    static func splitCamelCase(_ text: String) -> String {
        text.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
    }

    /// True when the user's own words contain this text, ignoring case, spacing and punctuation.
    static func mentions(_ instruction: String, _ text: String) -> Bool {
        let wanted = Words.normalize(text), said = Words.normalize(instruction)
        guard !wanted.isEmpty else { return false }
        if " \(said) ".contains(" \(wanted) ") { return true }
        let joined = wanted.replacingOccurrences(of: " ", with: "")
        return joined.count >= 5 && said.replacingOccurrences(of: " ", with: "").contains(joined)
    }
}
