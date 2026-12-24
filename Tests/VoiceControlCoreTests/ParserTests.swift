import Testing
@testable import VoiceControlCore

struct ParserTests {
    let parser = CommandParser(installedApps: ["TextEdit", "Calculator", "Google Chrome", "Notes", "System Settings"])

    static let simple: [(String, [Action])] = [
        ("open TextEdit", [Action.openApp("TextEdit")]),
        ("Please open text edit.", [Action.openApp("TextEdit")]),
        ("switch to chrome", [Action.openApp("Google Chrome")]),
        ("open the calculator app", [Action.openApp("Calculator")]),
        ("scroll down", [Action.scroll(.down, pages: 1)]),
        ("scroll up three pages", [Action.scroll(.up, pages: 3)]),
        ("press command shift z", [Action.press(KeyCombo("z", [.command, .shift]))]),
        ("press enter", [Action.press(KeyCombo("return"))]),
        ("press the escape key", [Action.press(KeyCombo("escape"))]),
        ("click 12", [Action.click(12)]),
        ("click number four", [Action.click(4)]),
        ("Click the Save button", [Action.clickLabel("Save")]),
        ("click Save and Close", [.clickLabel("Save and Close")]),
        ("click Save, scroll down", [.clickLabel("Save"), .scroll(.down, pages: 1)]),
        ("click item forty two", [.click(42)]),
        ("Click twelve", [.click(12)]),
        ("Open TextEdit. Scroll down", [.openApp("TextEdit"), .scroll(.down, pages: 1)]),
        ("switch window", [Action.nextWindow]),
        ("show numbers", [Action.showNumbers]),
        ("type Hello, World and more", [Action.type("Hello, World and more")]),
        ("open TextEdit and type hello there", [Action.openApp("TextEdit"), .type("hello there")]),
        ("open TextEdit, press command n, then type hi", [Action.openApp("TextEdit"), .press(KeyCombo("n", [.command])), .type("hi")]),
        ("type hello then press return", [Action.type("hello"), .press(KeyCombo("return"))]),
        ("type \"a then press return\"", [Action.type("a then press return")]),
        ("type \"one\" and press tab", [Action.type("one"), .press(KeyCombo("tab"))]),
        ("dictate first then press return", [Action.type("first then press return")]),
    ]

    @Test(arguments: simple)
    func simpleCommands(text: String, expected: [Action]) {
        #expect(parser.parse(text) == expected)
    }

    @Test(arguments: [
        "", "open the second email", "write an email to Sam about lunch", "find cheap flights to Rome",
        "open TextEdit and make it pretty", "scroll down 500 pages", "click the second message from my sister about dinner",
    ])
    func unsureGoesToModel(text: String) {
        #expect(parser.parse(text) == nil)
    }
}
