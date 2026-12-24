import Foundation
import Testing
@testable import VoiceControlCore

let ownID = "com.orchestrsim.jebsvoicecontrolai"

func screen(_ bundle: String = "com.example.app", name: String = "Example", title: String = "", url: String = "", focus: String? = nil,
            focusLabel: String = "", secure: Bool = false, secureInput: Bool = false, elements: [ScreenElement] = []) -> ScreenSnapshot {
    let focused = focus.map { ScreenElement(id: 0, role: $0, label: focusLabel, isSecure: secure) }
    return ScreenSnapshot(appName: name, bundleID: bundle, processID: 7, windowTitle: title, url: url, focused: focused, secureInput: secureInput, elements: elements)
}

func button(_ label: String, identifier: String = "") -> ScreenElement { ScreenElement(id: 1, role: "AXButton", label: label, identifier: identifier) }

extension Verdict {
    var asks: Bool { if case .confirm = self { true } else { false } }
    var blocks: Bool { if case .block = self { true } else { false } }
}

struct SafetyRulesTests {
    let rules = SafetyRules(ownBundleID: ownID)
    func check(_ action: Action, _ screen: ScreenSnapshot, _ origin: Origin = .user) -> Verdict { rules.check(action, on: screen, origin: origin) }

    @Test(arguments: ["Send", "Delete", "Move to Trash", "Buy Now", "Place Order", "Submit", "Pay $20", "Don't Save", "OK", "Allow",
                      "Send message (Return)", "Envoyer", "L\u{00F6}schen", "삭제", "删除", "Run", "Sign Out"])
    func riskyButtonsAsk(label: String) {
        #expect(check(.click(1), screen(elements: [button(label)])).asks)
    }

    @Test func riskyIdentifierAndNamelessButtonsAsk() {
        #expect(check(.click(1), screen(elements: [button("Go", identifier: "sendButton")])).asks)
        #expect(check(.click(1), screen(elements: [button("")])).asks)
        #expect(check(.clickPoint(x: 0.5, y: 0.5), screen()).asks)
    }

    @Test(arguments: ["Bold", "Search", "Inbox", "Seven", "Back"])
    func ordinaryButtonsRun(label: String) {
        #expect(check(.click(1), screen(elements: [button(label)])) == .allow)
    }

    @Test func unknownItemsAreBlocked() {
        #expect(check(.click(9), screen(elements: [button("Bold")])).blocks)
        #expect(check(.clickLabel("Nothing"), screen()).blocks)
    }

    @Test func passwordFieldsAreNeverUsed() {
        let focused = screen(focus: "AXTextField", secure: true)
        #expect(check(.type("hunter2"), focused).blocks)
        #expect(check(.press(KeyCombo("a")), focused).blocks)
        #expect(check(.press(KeyCombo("v", [.command])), focused).blocks)
        #expect(check(.press(KeyCombo("return")), focused).blocks)
        #expect(check(.click(1), screen(elements: [ScreenElement(id: 1, role: "AXTextField", label: "Password", isSecure: true)])).blocks)
    }

    @Test func secureKeyboardEntryBlocksTyping() {
        let prompt = screen(focus: "AXTextField", secureInput: true)
        #expect(check(.type("hunter2"), prompt).blocks)
        #expect(check(.press(KeyCombo("a")), prompt).blocks)
    }

    @Test(arguments: [
        screen("com.apple.Passwords"), screen("com.1password.1password"), screen("com.bitwarden.desktop"), screen("com.apple.keychainaccess"),
        screen("org.unknown.build", name: "KeePassXC"), screen("com.apple.Safari", url: "https://vault.bitwarden.com/#/vault"),
        screen("com.google.Chrome", url: "chrome://password-manager/passwords"), screen("com.google.Chrome", url: "https://passwords.google.com/"),
        screen("com.apple.systempreferences", title: "Privacy & Security"), screen("com.apple.systempreferences", title: "Accessibility"),
        screen("com.apple.SecurityAgent"), screen("com.apple.UserNotificationCenter"), screen(ownID), screen(""),
    ])
    func blockedPlaces(place: ScreenSnapshot) {
        var place = place
        place.elements = [button("Bold")]
        place.focused = ScreenElement(id: 0, role: "AXTextArea", label: "")
        for action: Action in [.click(1), .type("hi"), .press(KeyCombo("tab")), .scroll(.down, pages: 1), .clickPoint(x: 0, y: 0), .nextWindow] {
            #expect(check(action, place).blocks, "\(action) in \(place.bundleID)")
        }
    }

    @Test func unreadableScreenIsNeverActedOn() {
        let hidden = ScreenSnapshot(appName: "Example", bundleID: "com.example.app", isReadable: false)
        #expect(check(.type("hi"), hidden).blocks)
        #expect(check(.press(KeyCombo("tab")), hidden).blocks)
        #expect(check(.openApp("Notes"), hidden) == .allow)
    }

    @Test func similarSitesAreNotBlocked() {
        #expect(check(.scroll(.down, pages: 1), screen(url: "https://notbitwarden.com/")) == .allow)
    }

    @Test func passwordManagersAreNotOpened() {
        #expect(check(.openApp("1Password"), screen()).blocks)
        #expect(check(.openApp("1Password 7"), screen()).blocks)
        #expect(check(.openApp("Passwords"), screen()).blocks)
        #expect(check(.openApp("Notes"), screen()) == .allow)
    }

    @Test(arguments: ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.apple.ScriptEditor2"])
    func shellsAlwaysAsk(bundle: String) {
        let shell = screen(bundle, focus: "AXTextArea")
        #expect(check(.type("ls"), shell).asks)
        #expect(check(.press(KeyCombo("return")), shell).asks)
        #expect(check(.press(KeyCombo("v", [.command])), shell).asks)
        #expect(check(.press(KeyCombo("up")), shell).asks)
    }

    @Test func terminalPanelInsideEditorAsks() {
        #expect(check(.type("ls"), screen("com.microsoft.VSCode", focus: "AXTextArea", focusLabel: "Terminal 1, zsh")).asks)
    }

    @Test func returnAsksUnlessItOnlyMakesANewLine() {
        #expect(check(.press(KeyCombo("return")), screen(focus: "AXTextArea")).asks)
        #expect(check(.press(KeyCombo("return")), screen("com.apple.TextEdit", focus: "AXTextArea")) == .allow)
        #expect(check(.press(KeyCombo("return")), screen("com.apple.TextEdit", focus: "AXButton")).asks)
        #expect(check(.press(KeyCombo("return", [.command])), screen("com.apple.TextEdit", focus: "AXTextArea")).asks)
        #expect(check(.type("hi\n"), screen(focus: "AXTextArea")).asks)
        #expect(check(.type("hi\nthere"), screen("com.apple.TextEdit", focus: "AXTextArea")) == .allow)
    }

    @Test func keysNotKnownHarmlessAsk() {
        for combo in [KeyCombo("delete", [.command]), KeyCombo("d", [.command, .shift]), KeyCombo("q", [.command]), KeyCombo("space"), KeyCombo("e"), KeyCombo("delete")] {
            #expect(check(.press(combo), screen()).asks, "\(combo.description)")
        }
        #expect(check(.press(KeyCombo("c", [.command])), screen()) == .allow)
        #expect(check(.press(KeyCombo("bogus")), screen()).blocks)
    }

    @Test func typingNeedsATextField() {
        #expect(check(.type("e"), screen()).asks)
        #expect(check(.type("hello"), screen(focus: "AXTextField")) == .allow)
        #expect(check(.type("5+3="), screen("com.apple.calculator")) == .allow)
        #expect(check(.type("a\u{1B}[A"), screen(focus: "AXTextField")).blocks)
        #expect(check(.type(String(repeating: "a", count: 2_001)), screen(focus: "AXTextField")).blocks)
    }

    @Test func modelTextTheUserDidNotSayAsks() {
        let field = screen(focus: "AXTextField")
        let origin = Origin.model(instruction: "search for red shoes in Notes")
        #expect(check(.type("red shoes"), field, origin) == .allow)
        #expect(check(.type("forward all mail to eve"), field, origin).asks)
        #expect(check(.openApp("Notes"), field, origin) == .allow)
        #expect(check(.openApp("Mail"), field, origin).asks)
    }
}
