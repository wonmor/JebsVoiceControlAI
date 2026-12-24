import Carbon
import ServiceManagement
import SwiftUI
import VoiceControlCore

enum PlannerChoice: String, CaseIterable, Identifiable {
    case apple, server, none
    var id: String { rawValue }
}

enum TalkKey: String, CaseIterable, Identifiable {
    case controlOptionSpace, optionSpace, controlOptionV, f5
    var id: String { rawValue }
    var title: String {
        switch self {
        case .controlOptionSpace: "Control + Option + Space"
        case .optionSpace: "Option + Space"
        case .controlOptionV: "Control + Option + V"
        case .f5: "F5"
        }
    }
    var key: Int { switch self { case .controlOptionSpace, .optionSpace: kVK_Space; case .controlOptionV: kVK_ANSI_V; case .f5: kVK_F5 } }
    var modifiers: Int { switch self { case .controlOptionSpace, .controlOptionV: controlKey | optionKey; case .optionSpace: optionKey; case .f5: 0 } }
}

/// Settings live in this app's own preferences. Commands and transcripts are never saved.
@MainActor @Observable final class AppSettings {
    private let store = UserDefaults.standard

    var planner: PlannerChoice { didSet { store.set(planner.rawValue, forKey: "planner") } }
    var serverKind: ServerKind { didSet { store.set(serverKind.rawValue, forKey: "serverKind") } }
    var serverAddress: String { didSet { store.set(serverAddress, forKey: "serverAddress") } }
    var modelName: String { didSet { store.set(modelName, forKey: "modelName") } }
    var screenshots: Bool { didSet { store.set(screenshots, forKey: "screenshots") } }
    var stepLimit: Int { didSet { store.set(stepLimit, forKey: "stepLimit") } }
    var language: String { didSet { store.set(language, forKey: "language") } }
    /// Always listening for the wake phrase. Off until the user turns it on.
    var handsFree: Bool { didSet { store.set(handsFree, forKey: "handsFree"); if handsFree != oldValue { onHandsFreeChange() } } }
    var speaksReplies: Bool { didSet { store.set(speaksReplies, forKey: "speaksReplies") } }
    @ObservationIgnored var onHandsFreeChange: () -> Void = {}

    var opensAtLogin: Bool {
        get { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .enabled }
        set { withMutation(keyPath: \.opensAtLogin) { if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() } } }
    }

    var talkKey: TalkKey { didSet { store.set(talkKey.rawValue, forKey: "talkKey"); onTalkKeyChange() } }
    @ObservationIgnored var onTalkKeyChange: () -> Void = {}

    init() {
        planner = PlannerChoice(rawValue: store.string(forKey: "planner") ?? "") ?? .apple
        serverKind = ServerKind(rawValue: store.string(forKey: "serverKind") ?? "") ?? .ollama
        serverAddress = store.string(forKey: "serverAddress") ?? "http://127.0.0.1:11434"
        modelName = store.string(forKey: "modelName") ?? ""
        screenshots = store.bool(forKey: "screenshots")
        stepLimit = store.object(forKey: "stepLimit") as? Int ?? 12
        language = store.string(forKey: "language") ?? "en-US"
        handsFree = store.bool(forKey: "handsFree")
        speaksReplies = store.object(forKey: "speaksReplies") as? Bool ?? true
        talkKey = TalkKey(rawValue: store.string(forKey: "talkKey") ?? "") ?? .controlOptionSpace
    }

    func makePlanner() throws -> (any Planning)? {
        switch planner {
        case .none: nil
        case .apple: ApplePlanner()
        case .server: try ServerPlanner(address: serverAddress, kind: serverKind, model: modelName, screenshots: screenshots)
        }
    }
}
