import Foundation

/// The only way the app builds a model server address. Anything that is not this Mac is refused.
public struct LoopbackAddress: Sendable, Equatable {
    public enum Failure: Error, Equatable, LocalizedError {
        case invalid, notLoopback(String)
        public var errorDescription: String? {
            switch self {
            case .invalid: "That is not a valid address. Use something like http://127.0.0.1:11434"
            case .notLoopback(let host): "\(host) is not this Mac. Only 127.0.0.1, ::1 and localhost are allowed."
            }
        }
    }

    public let url: URL

    public init(_ text: String) throws {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(), !host.isEmpty
        else { throw Failure.invalid }
        guard let literal = Self.loopbackLiteral(host) else { throw Failure.notLoopback(host) }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = literal
        clean.port = parts.port
        clean.path = parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path
        guard let url = clean.url else { throw Failure.invalid }
        self.url = url
    }

    /// Returns an IP literal, so a changed hosts file or DNS answer for "localhost" cannot redirect the app.
    static func loopbackLiteral(_ host: String) -> String? {
        if host == "localhost" { return "127.0.0.1" }
        if host == "::1" || host == "[::1]" { return "[::1]" }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.first == "127",
              octets.allSatisfy({ part in
                  !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber } && (part.count == 1 || part.first != "0")
                      && (Int(part) ?? 256) < 256
              })
        else { return nil }
        return host
    }
}

/// A local Ollama server can pass "cloud" models on to a remote computer. Those are refused too.
public enum LocalModelCheck {
    public static func isCloudName(_ name: String) -> Bool {
        let name = name.lowercased()
        return name.hasSuffix(":cloud") || name.hasSuffix("-cloud")
    }

    /// `details` is the JSON object the local server returned for the model.
    public static func isRemote(name: String, details: [String: Any]) -> Bool {
        if isCloudName(name) { return true }
        return ["remote_host", "remote_model"].contains { !((details[$0] as? String) ?? "").isEmpty }
    }
}

/// Speech is only started when macOS can recognise it on this Mac.
public enum SpeechRule {
    public static func refusal(recognizerExists: Bool, available: Bool, supportsOnDevice: Bool, language: String) -> String? {
        if !recognizerExists { return "macOS has no speech recognition for \(language). Type the command instead." }
        if !supportsOnDevice {
            return "On-device speech recognition is not available for \(language), and this app never sends audio to a server. "
                + "Download the language in this app's Settings, or type the command instead."
        }
        if !available { return "Speech recognition is not available right now. Type the command instead." }
        return nil
    }
}
