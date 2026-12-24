import Foundation

/// Proof that an action passed the safety rules and, when needed, the user's yes.
/// Only this module can create one, so the app cannot perform an unchecked action.
public struct ApprovedAction: Sendable, Equatable {
    public let action: Action
    public let screen: ScreenSnapshot
    init(action: Action, screen: ScreenSnapshot) {
        self.action = action
        self.screen = screen
    }
}

@MainActor public protocol ScreenReading { func snapshot() async throws -> ScreenSnapshot }
@MainActor public protocol ActionPerforming { func perform(_ approved: ApprovedAction) async throws }
@MainActor public protocol Planning {
    func nextAction(request: String, history: [String], screen: ScreenSnapshot) async throws -> Action
}
@MainActor public protocol Confirming { func confirm(_ question: String) async -> Bool }

public enum EngineFailure: Error, Equatable, LocalizedError {
    case blocked(String), declined, stepLimit(Int), screenChanged, ambiguous(String, Int), repeating, noNumbers, noModel(String)

    public var errorDescription: String? {
        switch self {
        case .blocked(let reason): reason
        case .declined: "Cancelled. Nothing was done for that step."
        case .stepLimit(let count): "Stopped after \(count) steps, the limit for one command."
        case .screenChanged: "Stopped because the screen changed before the step could run."
        case .ambiguous(let label, let count): "\(count) items are called \"\(label)\". Say \"show numbers\", then \"click\" and the number."
        case .repeating: "Stopped because the model kept repeating the same step."
        case .noNumbers: "Say \"show numbers\" first, then \"click\" and the number."
        case .noModel(let reason): reason
        }
    }
}

/// The confirmation gate. Every action passes through `approve`, whoever proposed it.
@MainActor public struct SafetyGate {
    let rules: SafetyRules
    let screen: any ScreenReading
    let confirmer: any Confirming

    public init(rules: SafetyRules, screen: any ScreenReading, confirmer: any Confirming) {
        self.rules = rules
        self.screen = screen
        self.confirmer = confirmer
    }

    public func approve(_ action: Action, on snapshot: ScreenSnapshot, origin: Origin) async throws -> ApprovedAction {
        switch rules.check(action, on: snapshot, origin: origin) {
        case .block(let reason):
            throw EngineFailure.blocked(reason)
        case .allow:
            try Task.checkCancellation()
            return ApprovedAction(action: action, screen: snapshot)
        case .confirm(let question):
            guard await confirmer.confirm(question) else { throw EngineFailure.declined }
            try Task.checkCancellation()
            // The screen may have changed while the question was open, so the yes only counts for the same target.
            let now = try await screen.snapshot()
            guard Self.sameTarget(action, snapshot, now) else { throw EngineFailure.screenChanged }
            if case .block(let reason) = rules.check(action, on: now, origin: origin) { throw EngineFailure.blocked(reason) }
            try Task.checkCancellation()
            return ApprovedAction(action: action, screen: now)
        }
    }

    static func sameTarget(_ action: Action, _ old: ScreenSnapshot, _ new: ScreenSnapshot) -> Bool {
        if case .openApp = action { return true }
        guard old.processID == new.processID, old.bundleID == new.bundleID, old.windowTitle == new.windowTitle, old.url == new.url else { return false }
        switch action {
        case .click(let id):
            guard let before = old.element(id), let after = new.element(id) else { return false }
            return before.role == after.role && before.label == after.label && before.identifier == after.identifier
                && (!before.label.isEmpty || before.frame == after.frame)
        case .type, .press:
            return old.focused?.role == new.focused?.role && old.focused?.label == new.focused?.label
        default:
            return true
        }
    }
}

@MainActor public final class Engine {
    public static let hardStepLimit = 25

    public enum Event: Sendable, Equatable { case thinking, step(Int, String), finished(String) }

    let rules: SafetyRules
    let screen: any ScreenReading
    let performer: any ActionPerforming
    let confirmer: any Confirming
    let stepLimit: Int
    let settle: Duration

    public init(rules: SafetyRules, screen: any ScreenReading, performer: any ActionPerforming, confirmer: any Confirming,
                stepLimit: Int, settle: Duration = .milliseconds(120)) {
        self.rules = rules
        self.screen = screen
        self.performer = performer
        self.confirmer = confirmer
        self.stepLimit = min(max(stepLimit, 1), Self.hardStepLimit)
        self.settle = settle
    }

    /// Runs one command. Cancelling the surrounding task stops it before the next action.
    /// `previous` is the unfinished command that this one corrects, if any.
    /// `numbered` is the screen whose numbers the user can see, so "click 12" means the 12 they saw.
    public func run(_ text: String, previous: String? = nil, numbered: ScreenSnapshot? = nil, parser: CommandParser, planner: (any Planning)?,
                    onEvent: (Event) -> Void) async throws {
        if let actions = parser.parse(text) {
            try await run(actions, numbered: numbered, onEvent: onEvent)
            return
        }

        guard let planner else { throw EngineFailure.noModel("That is not a simple command, and no local model is ready. See Settings.") }
        let request = previous.map { "\($0). Correction from the user: \(text)" } ?? text
        var history: [String] = []
        for number in 1...stepLimit {
            try Task.checkCancellation()
            onEvent(.thinking)
            let snapshot = try await screen.snapshot()
            // Do not even show a blocked window to the model.
            if let reason = rules.blockedPlace(snapshot), !snapshot.bundleID.isEmpty, snapshot.bundleID.lowercased() != rules.ownBundleID.lowercased() {
                throw EngineFailure.blocked(reason)
            }
            var action = try await planner.nextAction(request: request, history: history, screen: snapshot)
            try Task.checkCancellation()
            if case .finish(let message) = action {
                onEvent(.finished(message.isEmpty ? "Done" : message))
                return
            }
            // The model may say "Text Edit"; use the installed name.
            if case .openApp(let name) = action {
                guard let real = parser.appName(name) else { throw EngineFailure.blocked("No app called \(name) is installed.") }
                action = .openApp(real)
            }
            let summary = action.summary
            if history.suffix(2) == [summary, summary] { throw EngineFailure.repeating }
            try await step(action, number: number, origin: .model(instruction: request), plannedOn: snapshot, onEvent: onEvent)
            history.append(summary)
        }
        throw EngineFailure.stepLimit(stepLimit)
    }

    /// Runs actions the user asked for directly, without a model.
    public func run(_ actions: [Action], numbered: ScreenSnapshot? = nil, onEvent: (Event) -> Void) async throws {
        guard actions.count <= stepLimit else { throw EngineFailure.stepLimit(stepLimit) }
        for (index, action) in actions.enumerated() {
            if case .click = action {
                guard let numbered else { throw EngineFailure.noNumbers }
                try await step(action, number: index + 1, origin: .user, plannedOn: numbered, onEvent: onEvent)
                continue
            }
            try await step(action, number: index + 1, origin: .user, onEvent: onEvent)
        }
        onEvent(.finished("Done"))
    }

    private func step(_ requested: Action, number: Int, origin: Origin, plannedOn: ScreenSnapshot? = nil,
                      onEvent: (Event) -> Void) async throws {
        try Task.checkCancellation()
        let snapshot = try await screen.snapshot()
        // The model chose from an older picture of the screen; refuse if its target is no longer the same.
        if let plannedOn, !SafetyGate.sameTarget(requested, plannedOn, snapshot) { throw EngineFailure.screenChanged }
        let action = try resolve(requested, on: snapshot)
        onEvent(.step(number, summary(action, on: snapshot)))
        let gate = SafetyGate(rules: rules, screen: screen, confirmer: confirmer)
        let approved = try await gate.approve(action, on: snapshot, origin: origin)
        try await performer.perform(approved)
        try await Task.sleep(for: settle)
    }

    private func resolve(_ action: Action, on snapshot: ScreenSnapshot) throws -> Action {
        guard case .clickLabel(let label) = action else { return action }
        switch snapshot.find(label) {
        case .one(let element): return .click(element.id)
        case .many(let elements): throw EngineFailure.ambiguous(label, elements.count)
        case .none: return action
        }
    }

    private func summary(_ action: Action, on snapshot: ScreenSnapshot) -> String {
        if case .click(let id) = action, let label = snapshot.element(id)?.label, !label.isEmpty { return "Click \"\(label)\"" }
        return action.summary
    }
}
