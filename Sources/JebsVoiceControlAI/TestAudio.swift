#if DEBUG
import AVFoundation

/// Development builds only: plays recordings into the same path as the microphone, each at a chosen moment.
/// `--cues "start:/a.wav,asking:/b.wav" --echo` starts a.wav first and b.wav once the app waits for an answer.
/// `--echo` also mixes the app's own voice into what it hears.
@MainActor final class TestAudio: AudioSource {
    private var cues: [(moment: String, samples: [Float])] = []
    private var playing: [Float] = []
    private var echo: [Float] = []
    private var task: Task<Void, Never>?
    private let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
    private let synthesizer = AVSpeechSynthesizer()
    var moment: () -> String = { "" }

    init(cues text: String) {
        for cue in text.split(separator: ",") {
            let parts = cue.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let file = try? AVAudioFile(forReading: URL(fileURLWithPath: parts[1])),
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                  (try? file.read(into: buffer)) != nil else { print("cannot read \(cue)"); continue }
            cues.append((parts[0], samples(buffer)))
        }
    }

    func hearOwnVoice(_ utterance: AVSpeechUtterance) {
        let copy = AVSpeechUtterance(string: utterance.speechString)
        copy.voice = utterance.voice
        copy.rate = utterance.rate
        synthesizer.write(copy) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return }
            MainActor.assumeIsolated { self.echo += self.samples(buffer).map { $0 * 0.5 } }
        }
    }

    func ownVoiceEnded() { echo = [] }

    private func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let converter = AVAudioConverter(from: buffer.format, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 22_050 / buffer.format.sampleRate) + 64)
        else { return [] }
        var used = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = used ? .endOfStream : .haveData
            defer { used = true }
            return used ? nil : buffer
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    func start(_ deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        task = Task {
            let clock = ContinuousClock()
            var next = clock.now + .seconds(1)
            var steady = 0
            while !Task.isCancelled {
                try? await clock.sleep(until: next)
                next += .milliseconds(50)
                let count = 1_102
                if playing.isEmpty, let cue = cues.first {
                    steady = cue.moment == "start" || cue.moment == moment() ? steady + 1 : 0
                    if steady > (cue.moment == "start" || cue.moment == "idle" ? 50 : 12) { print("cue \(cue.moment)"); playing = cue.samples; cues.removeFirst(); steady = 0 }
                }
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
                buffer.frameLength = AVAudioFrameCount(count)
                for index in 0..<count {
                    var sample = Float.random(in: -0.0005...0.0005)
                    if index < playing.count { sample += playing[index] }
                    if index < echo.count { sample += echo[index] }
                    buffer.floatChannelData![0][index] = sample
                }
                playing.removeFirst(min(count, playing.count))
                echo.removeFirst(min(count, echo.count))
                deliver(buffer)
            }
        }
    }

    func stop() { task?.cancel() }
}
#endif
