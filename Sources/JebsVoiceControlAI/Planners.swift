import AppKit
import FoundationModels
import VoiceControlCore

enum PlannerFailure: Error, LocalizedError {
    case unavailable(String), remoteModel(String), server(String)
    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .remoteModel(let name): "\(name) runs on another computer. This app only uses models on this Mac."
        case .server(let reason): reason
        }
    }
}

// MARK: Apple's built-in model

@Generable struct PlannedStep {
    @Guide(description: "The kind of step", .anyOf(["open", "click", "type", "press", "scroll", "done"]))
    var action: String
    @Guide(description: "App name, words to type, key, direction, or the final result. Empty for click.")
    var text: String
    @Guide(description: "Item number for click, otherwise 0")
    var item: Int
}

@MainActor final class ApplePlanner: Planning {
    /// Always the on-device system model, never a server-side one.
    private let model = SystemLanguageModel.default

    static var problem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This Mac cannot run Apple's on-device model."
        case .unavailable(.appleIntelligenceNotEnabled): "Apple Intelligence is off. Turn it on in System Settings, or choose a local server in Settings."
        case .unavailable(.modelNotReady): "macOS has not finished downloading Apple's on-device model."
        case .unavailable: "Apple's on-device model is not available."
        }
    }

    func nextAction(request: String, history: [String], screen: ScreenSnapshot) async throws -> Action {
        if let problem = Self.problem { throw PlannerFailure.unavailable(problem) }
        // A new session each step keeps the small context window free.
        let session = LanguageModelSession(model: model, instructions: ModelPlan.instructions)
        let prompt = ModelPlan.prompt(request: request, history: history, screen: screen, maxElements: 45)
        let step = try await session.respond(to: prompt, generating: PlannedStep.self, options: GenerationOptions(temperature: 0)).content
        return try ModelPlan.action(name: step.action, text: step.text, item: step.action == "click" ? step.item : nil)
    }
}

// MARK: A model server on this Mac

enum ServerKind: String, CaseIterable, Identifiable {
    case ollama, chatCompletions
    var id: String { rawValue }
}

/// Talks to a model server on this Mac and to nothing else.
@MainActor final class ServerPlanner: Planning {
    private let address: LoopbackAddress
    private let kind: ServerKind
    private let model: String
    private let screenshots: Bool
    private var checked = false

    /// No proxy, no cookies, no cache, no redirects.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 90
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    init(address: String, kind: ServerKind, model: String, screenshots: Bool) throws {
        self.address = try LoopbackAddress(address)
        self.kind = kind
        self.model = model.trimmingCharacters(in: .whitespaces)
        self.screenshots = screenshots
        guard !self.model.isEmpty else { throw PlannerFailure.unavailable("Choose a model name in Settings.") }
        guard !LocalModelCheck.isCloudName(self.model) else { throw PlannerFailure.remoteModel(self.model) }
    }

    func nextAction(request: String, history: [String], screen: ScreenSnapshot) async throws -> Action {
        if !checked { try await checkModelIsLocal() }
        var prompt = ModelPlan.prompt(request: request, history: history, screen: screen, maxElements: 100)
        var image: String?
        // Pixels only when the window says almost nothing about itself.
        if screenshots, screen.elements.filter({ $0.role != "AXMenuBarItem" }).count < 5 {
            image = try await Screenshot.frontWindow(processID: screen.processID).base64EncodedString()
            prompt += "\nThe picture shows the window. If no numbered item fits, reply "
                + "{\"action\":\"click\",\"x\":0.5,\"y\":0.5} with the position as fractions of the picture's width and height."
        }
        return try ModelPlan.decode(try await ask(prompt, image: image))
    }

    func checkModelIsLocal() async throws {
        if kind == .ollama {
            let details = try await post("api/show", ["model": model])
            if LocalModelCheck.isRemote(name: model, details: details) { throw PlannerFailure.remoteModel(model) }
        }
        checked = true
    }

    private func ask(_ prompt: String, image: String?) async throws -> String {
        let system: [String: Any] = ["role": "system", "content": ModelPlan.instructions]
        switch kind {
        case .ollama:
            var user: [String: Any] = ["role": "user", "content": prompt]
            if let image { user["images"] = [image] }
            var body: [String: Any] = ["model": model, "stream": false, "think": false, "messages": [system, user], "keep_alive": "10m",
                                       "options": ["temperature": 0, "num_predict": 300, "num_ctx": 8192]]
            // The schema has no x and y, so it is left out when a picture is sent.
            body["format"] = image == nil ? ModelPlan.jsonSchema : "json"
            let reply = try await post("api/chat", body)
            guard let text = (reply["message"] as? [String: Any])?["content"] as? String else { throw PlannerFailure.server("The model server sent an empty answer.") }
            return text
        case .chatCompletions:
            let content: Any = image.map { [["type": "text", "text": prompt], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\($0)"]]] } ?? prompt
            let reply = try await post("v1/chat/completions", ["model": model, "temperature": 0, "max_tokens": 300, "stream": false,
                                                               "messages": [system, ["role": "user", "content": content]]])
            guard let text = ((reply["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
            else { throw PlannerFailure.server("The model server sent an empty answer.") }
            return text
        }
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: address.url.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.session.data(for: request) } catch let error as URLError where error.code == .cannotConnectToHost {
            throw PlannerFailure.server("No model server is running at \(address.url.absoluteString).")
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw PlannerFailure.server("The model server refused the request. Check that \(model) is installed.")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PlannerFailure.server("The model server sent an unreadable answer.") }
        return object
    }
}
