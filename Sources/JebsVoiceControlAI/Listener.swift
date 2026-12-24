import AVFoundation
import Speech
import VoiceControlCore

enum ListenFailure: Error, LocalizedError {
    case refused(String)
    var errorDescription: String? { switch self { case .refused(let reason): reason } }
}

/// Where the audio comes from: the microphone, or test recordings in development builds.
@MainActor protocol AudioSource: AnyObject {
    func start(_ deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws
    func stop()
}

@MainActor final class Microphone: AudioSource {
    private let engine = AVAudioEngine()
    private var observer: Any?
    var onChange: () -> Void = {}

    /// Shows the macOS question if it has not been answered yet.
    static func requestPermission() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw ListenFailure.refused("Microphone access is off. Turn it on in System Settings, Privacy & Security, Microphone.")
        }
    }

    func start(_ deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenFailure.refused("No microphone was found.") }
        Self.tap(input, format, deliver)
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        // Plugging in headphones changes the input, so listening starts again.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange() }
        }
    }

    // Outside the main actor, because audio arrives on its own thread.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        input.installTap(onBus: 0, bufferSize: 2_048, format: format) { buffer, _ in deliver(buffer) }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Turns audio into words with Apple's on-device transcriber. Audio passes through memory only.
@MainActor final class Listener {
    var onWords: ([HeardWord], Bool) -> Void = { _, _ in }
    var onAudio: (Double, Double) -> Void = { _, _ in }
    var onFailure: (String) -> Void = { _ in }

    private(set) var isListening = false
    private var source: (any AudioSource)?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var buffers: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var feeding: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var session = 0

    // MARK: Language

    private static func same(_ a: Locale, _ b: Locale) -> Bool { a.identifier(.bcp47) == b.identifier(.bcp47) }

    static func problem(language: String) async -> String? {
        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
        let installed = await SpeechTranscriber.installedLocales
        return SpeechRule.refusal(recognizerExists: supported != nil, available: SpeechTranscriber.isAvailable,
                                  supportsOnDevice: supported.map { locale in installed.contains { same($0, locale) } } ?? false,
                                  language: Locale.current.localizedString(forIdentifier: language) ?? language)
    }

    /// Asks macOS to download its speech model. Only the button in Settings calls this.
    static func download(language: String) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(locale)]) { try await request.downloadAndInstall() }
    }

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                          attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    }

    // MARK: Listening

    func start(source: any AudioSource, language: String, expecting words: [String]) async throws {
        await stop()
        session += 1
        let current = session
        if let problem = await Self.problem(language: language) { throw ListenFailure.refused(problem) }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return }
        let transcriber = Self.transcriber(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings[.general] = [VoiceSession.wakePhrase, "Jeb"] + words.prefix(90)
        try await analyzer.setContext(context)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw ListenFailure.refused("Speech recognition is not available right now. Type the command instead.")
        }
        guard current == session else { return }

        let (inputs, input) = AsyncStream<AnalyzerInput>.makeStream()
        let (buffers, bufferInput) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingNewest(200))
        self.input = input
        self.buffers = bufferInput
        self.analyzer = analyzer

        reading = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, self.session == current else { return }
                    self.onWords(Self.words(result.text, in: result.range), result.isFinal)
                }
            } catch is CancellationError {} catch {
                if let self, self.session == current { self.onFailure("Listening stopped: \(error.localizedDescription)") }
            }
        }
        feeding = Task { [weak self] in
            var converter: AVAudioConverter?
            var seconds = 0.0
            for await buffer in buffers {
                guard let self, self.session == current else { break }
                if converter?.inputFormat != buffer.format {
                    converter = AVAudioConverter(from: buffer.format, to: format)
                    converter?.primeMethod = .none
                }
                guard let converter, let ready = Self.convert(buffer, with: converter, to: format), ready.frameLength > 0 else { continue }
                input.yield(AnalyzerInput(buffer: ready))
                seconds += Double(ready.frameLength) / format.sampleRate
                self.onAudio(seconds, Self.level(buffer))
            }
            input.finish()
        }
        try await analyzer.start(inputSequence: inputs)
        guard current == session else { return }
        try source.start { bufferInput.yield($0) }
        self.source = source
        isListening = true
    }

    /// Turns the microphone off at once.
    func stop() async {
        session += 1
        halt()
        feeding = nil
        reading?.cancel()
        reading = nil
        let old = analyzer
        analyzer = nil
        await old?.cancelAndFinishNow()
    }

    /// Turns the microphone off and waits for the last words, for push to talk.
    func finish() async {
        halt()
        await feeding?.value
        let ending = Task { [analyzer, reading] in
            try? await analyzer?.finalizeAndFinishThroughEndOfInput()
            await reading?.value
        }
        let limit = Task { try await Task.sleep(for: .seconds(3)); ending.cancel(); reading?.cancel() }
        await ending.value
        limit.cancel()
        await stop()
    }

    private func halt() {
        source?.stop()
        source = nil
        buffers?.finish()
        buffers = nil
        isListening = false
    }

    // MARK: Conversion

    private static func words(_ text: AttributedString, in range: CMTimeRange) -> [HeardWord] {
        var result: [HeardWord] = []
        for run in text.runs {
            let pieces = String(text[run.range].characters).split(whereSeparator: \.isWhitespace)
            guard !pieces.isEmpty else { continue }
            let time = run.audioTimeRange ?? range
            let start = time.start.seconds, length = time.duration.seconds / Double(pieces.count)
            for (index, piece) in pieces.enumerated() {
                // Punctuation belongs to the word before it.
                if piece.allSatisfy(\.isPunctuation), let last = result.popLast() {
                    result.append(HeardWord(last.text + piece, start: last.start, end: last.end, confidence: last.confidence))
                    continue
                }
                result.append(HeardWord(String(piece), start: start + Double(index) * length, end: start + Double(index + 1) * length,
                                        confidence: run.transcriptionConfidence ?? 1))
            }
        }
        return result
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var used = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = used ? .noDataNow : .haveData
            defer { used = true }
            return used ? nil : buffer
        }
        return output
    }

    private static func level(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return -80 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index * buffer.stride] * samples[index * buffer.stride] }
        return Double(10 * log10(max(sum / Float(buffer.frameLength), 1e-10)))
    }
}
