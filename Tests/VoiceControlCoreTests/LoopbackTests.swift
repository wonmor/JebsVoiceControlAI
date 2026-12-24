import Foundation
import Testing
@testable import VoiceControlCore

struct LoopbackTests {
    @Test(arguments: [
        ("http://127.0.0.1:11434", "http://127.0.0.1:11434"), ("http://localhost:1234/", "http://127.0.0.1:1234"),
        ("http://[::1]:8080", "http://[::1]:8080"), (" HTTP://LOCALHOST:11434 ", "http://127.0.0.1:11434"), ("http://127.1.2.3", "http://127.1.2.3"),
    ])
    func acceptsThisMac(text: String, expected: String) throws {
        #expect(try LoopbackAddress(text).url.absoluteString == expected)
    }

    @Test(arguments: [
        "http://example.com", "https://api.example.com/v1", "http://192.168.1.10:11434", "http://10.0.0.1", "http://0.0.0.0:11434",
        "http://localhost.example.com", "http://127.0.0.1.example.com", "http://127.0.0.1@example.com", "http://user:pass@127.0.0.1",
        "http://2130706433", "http://0x7f.0.0.1", "http://127.1", "http://127.0.0.01", "http://127.0.0.256", "http://[::ffff:8.8.8.8]", "http://[::]",
        "file:///etc/hosts", "ftp://127.0.0.1", "127.0.0.1:11434", "", "http://", "http://mymac.local:11434",
    ])
    func refusesEverythingElse(text: String) {
        #expect(throws: LoopbackAddress.Failure.self) { try LoopbackAddress(text) }
    }

    @Test func refusesCloudModelsBehindLocalServer() {
        #expect(LocalModelCheck.isRemote(name: "big-model:cloud", details: [:]))
        #expect(LocalModelCheck.isRemote(name: "big-model:120b-cloud", details: [:]))
        #expect(LocalModelCheck.isRemote(name: "renamed", details: ["remote_host": "https://example.com"]))
        #expect(LocalModelCheck.isRemote(name: "renamed", details: ["remote_model": "x"]))
        #expect(!LocalModelCheck.isRemote(name: "small:4b", details: ["remote_host": ""]))
    }

    @Test func speechNeedsOnDeviceSupport() {
        #expect(SpeechRule.refusal(recognizerExists: true, available: true, supportsOnDevice: true, language: "en-US") == nil)
        #expect(SpeechRule.refusal(recognizerExists: true, available: true, supportsOnDevice: false, language: "xx")?.contains("On-device") == true)
        #expect(SpeechRule.refusal(recognizerExists: false, available: false, supportsOnDevice: false, language: "xx") != nil)
        #expect(SpeechRule.refusal(recognizerExists: true, available: false, supportsOnDevice: true, language: "en-US") != nil)
    }
}
