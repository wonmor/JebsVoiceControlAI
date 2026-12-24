import AVFoundation
import CoreAudio
import VoiceControlCore

/// Short spoken replies with a voice installed on this Mac.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var waiting: CheckedContinuation<Void, Never>?
    private var current: AVSpeechUtterance?
    #if DEBUG
    /// Lets tests feed the app's own voice back into its ears.
    var onUtterance: ((AVSpeechUtterance) -> Void)?
    var isMuted = false
    #endif

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Returns when the reply has been spoken or cut short.
    func say(_ text: String, language: String) async {
        hush()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.08
        #if DEBUG
        onUtterance?(utterance)
        if isMuted { utterance.volume = 0 }
        #endif
        current = utterance
        // If macOS never reports the end, do not stay deaf.
        let limit = Task { try await Task.sleep(for: .seconds(5 + Double(text.count) * 0.12)); if self.current === utterance { self.hush() } }
        await withCheckedContinuation { continuation in
            waiting = continuation
            synthesizer.speak(utterance)
        }
        limit.cancel()
    }

    var isTalking: Bool { waiting != nil }

    func hush() {
        synthesizer.stopSpeaking(at: .immediate)
        done()
    }

    private func done() {
        current = nil
        waiting?.resume()
        waiting = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let ended = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(ended) }
    }

    private func finished(_ utterance: ObjectIdentifier) { if let current, ObjectIdentifier(current) == utterance { done() } }
}

/// Knows whether other apps are playing sound. It reads a list from macOS and hears nothing.
enum OtherSound {
    static var isPlaying: Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        // If macOS cannot say, assume there is sound: a spoken yes then does not count.
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return true }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return true }
        return processes.contains { value($0, kAudioProcessPropertyPID) != UInt32(getpid()) && value($0, kAudioProcessPropertyIsRunningOutput) == 1 }
    }

    private static func value(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result)
        return result
    }
}
