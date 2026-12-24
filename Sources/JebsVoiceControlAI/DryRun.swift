import Foundation
import VoiceControlCore

/// `JebsVoiceControlAI --plan "command"` prints what the app would do on a made-up screen, with timing. It never acts.
enum DryRun {
    @MainActor static func start() -> Never {
        let commands = CommandLine.arguments.drop { $0 != "--plan" }.dropFirst().prefix { !$0.hasPrefix("-") }
        Task { @MainActor in
            let screen = ScreenSnapshot(appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "All Notes", elements: [
                ScreenElement(id: 1, role: "AXButton", label: "New Note"), ScreenElement(id: 2, role: "AXSearchField", label: "Search"),
                ScreenElement(id: 3, role: "AXRow", label: "Shopping list, milk and eggs"), ScreenElement(id: 4, role: "AXRow", label: "Flight times"),
                ScreenElement(id: 5, role: "AXButton", label: "Delete"),
            ])
            let rules = SafetyRules(ownBundleID: "com.orchestrsim.jebsvoicecontrolai")
            let parser = CommandParser(installedApps: InstalledApps().names)
            let clock = ContinuousClock()
            for command in commands {
                var actions: [Action]?
                let parseTime = clock.measure { actions = parser.parse(command) }
                if let actions {
                    print("\(command)\n  parser, \(parseTime.formatted(.units(allowed: [.microseconds]))): \(actions)")
                    continue
                }
                do {
                    guard let planner = try AppSettings().makePlanner() else { print("\(command)\n  no model chosen"); continue }
                    let start = clock.now
                    let action = try await planner.nextAction(request: command, history: [], screen: screen)
                    print("\(command)\n  model, \((clock.now - start).formatted(.units(allowed: [.milliseconds]))): \(action)")
                    print("  safety: \(rules.check(action, on: screen, origin: .model(instruction: command)))")
                } catch { print("\(command)\n  model error: \(error.localizedDescription)") }
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }
}
