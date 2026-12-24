import AppKit
import SwiftUI
import VoiceControlCore

/// Connects listening, the engine, the voice and the windows.
@MainActor @Observable final class AppModel: Confirming {
    enum Phase: Equatable { case idle, listening, hearing, working, asking(String), stopped(String), ended(String, failed: Bool) }

    static let shared = AppModel()

    let settings = AppSettings()
    private(set) var phase = Phase.idle
    private(set) var transcript = ""
    private(set) var step = ""
    private(set) var microphoneIsOn = false
    private(set) var voiceState = VoiceSession.State.asleep

    @ObservationIgnored private let apps = InstalledApps()
    @ObservationIgnored private let reader = ScreenReader()
    @ObservationIgnored private lazy var performer = Performer(reader: reader, apps: apps)
    @ObservationIgnored private let listener = Listener()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private let hotKeys = HotKeys()
    @ObservationIgnored private let watcher = TakeoverWatcher()
    @ObservationIgnored private let windows = Windows()

    @ObservationIgnored private var voice = VoiceSession()
    @ObservationIgnored private var lastSoundCheck = 0.0
    @ObservationIgnored private var heardByKey = ""
    @ObservationIgnored private var finalByKey = ""
    @ObservationIgnored private var dictated: [String] = []
    @ObservationIgnored private var speechID = 0

    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var runID = 0
    @ObservationIgnored private var hideTask: Task<Void, any Error>?
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var numbered: ScreenSnapshot?
    @ObservationIgnored private var talkHeld = false
    @ObservationIgnored private var talkingByKey = false
    /// The command that was interrupted, kept in memory so the next one can correct it.
    @ObservationIgnored private var interrupted: (text: String, at: Date)?

    var isBusy: Bool { run != nil }
    private var isHandsFree: Bool { microphoneIsOn && !talkingByKey }
    private let ownBundleID = Bundle.main.bundleIdentifier ?? "com.orchestrsim.jebsvoicecontrolai"

    #if DEBUG
    @ObservationIgnored var testAudio: TestAudio?
    #endif

    func start() {
        performer.onNumbers = { [weak self] screen in
            self?.numbered = screen
            self?.windows.showNumbers(screen)
        }
        performer.aroundEscape = { [weak self] press in
            // Our own Escape must reach the app in front, not our stop shortcut.
            self?.hotKeys.unregister(.escape)
            press()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                if self?.isBusy == true { self?.registerEscape() }
            }
        }
        hotKeys.onPress = { [weak self] kind in
            switch kind {
            case .talk: self?.talkPressed()
            case .command: self?.showCommandField()
            case .escape: self?.stop("Stopped")
            }
        }
        hotKeys.onRelease = { [weak self] kind in if kind == .talk { self?.talkReleased() } }
        settings.onTalkKeyChange = { [weak self] in self?.registerTalkKey() }
        settings.onHandsFreeChange = { [weak self] in self?.handsFreeChanged() }
        listener.onWords = { [weak self] words, final in self?.heard(words, final) }
        listener.onAudio = { [weak self] time, level in self?.audio(time, level) }
        listener.onFailure = { [weak self] message in self?.listeningFailed(message) }
        registerTalkKey()
        hotKeys.register(.command, key: 17 /* T */, modifiers: Int(4096 | 2048) /* Control + Option */)
        if settings.handsFree { handsFreeChanged() }
    }

    private func registerTalkKey() {
        if !hotKeys.register(.talk, key: settings.talkKey.key, modifiers: settings.talkKey.modifiers) {
            end("\(settings.talkKey.title) is already used by another app. Choose another shortcut in Settings.", failed: true)
        }
    }

    private func registerEscape() { hotKeys.register(.escape, key: 53, modifiers: 0) }

    // MARK: Typing and push to talk

    func showCommandField() {
        if isBusy { stop("Stopped") }
        windows.showCommandField(model: self)
    }

    func submit(_ text: String) {
        windows.hideCommandField()
        execute(text)
    }

    private func talkPressed() {
        guard !talkHeld else { return }
        talkHeld = true
        // Speaking interrupts whatever is running.
        if isBusy { stop("Stopped") }
        if isHandsFree { wakeByKey(); return }
        talkingByKey = true
        heardByKey = ""
        finalByKey = ""
        Task {
            do {
                try await Microphone.requestPermission()
                guard talkHeld else { talkingByKey = false; return end("Hold \(settings.talkKey.title) while you speak.", failed: false) }
                try await openMicrophone()
                transcript = ""
                step = ""
                show(.listening)
                registerEscape()
                if !talkHeld { finishTalking() }
            } catch { talkingByKey = false; end(error.localizedDescription, failed: true) }
        }
    }

    private func talkReleased() {
        talkHeld = false
        if talkingByKey, microphoneIsOn { finishTalking() }
    }

    private func finishTalking() {
        guard phase == .listening else { return }
        phase = .hearing
        Task {
            await listener.finish()
            microphoneIsOn = false
            talkingByKey = false
            windows.showMicrophoneSign(nil)
            // Escape may have ended it while the last words were being read.
            guard phase == .hearing else { return }
            if heardByKey.isEmpty { end("Nothing was heard.", failed: false) } else { execute(heardByKey) }
        }
    }

    private func wakeByKey() {
        voice.wake()
        voiceState = voice.state
    }

    // MARK: Hands-free listening

    private func openMicrophone() async throws {
        #if DEBUG
        if let testAudio {
            try await listener.start(source: testAudio, language: settings.language, expecting: apps.names)
            microphoneIsOn = true
            windows.showMicrophoneSign(self)
            return
        }
        #endif
        let microphone = Microphone()
        microphone.onChange = { [weak self] in self?.listeningFailed("") }
        try await listener.start(source: microphone, language: settings.language, expecting: apps.names)
        microphoneIsOn = true
        windows.showMicrophoneSign(self)
    }

    private func handsFreeChanged() {
        Task {
            guard settings.handsFree else { return await closeMicrophone() }
            do {
                #if DEBUG
                if testAudio == nil { try await Microphone.requestPermission() }
                #else
                try await Microphone.requestPermission()
                #endif
                voice = VoiceSession()
                voiceState = .asleep
                try await openMicrophone()
            } catch {
                settings.handsFree = false
                end(error.localizedDescription, failed: true)
            }
        }
    }

    private func closeMicrophone() async {
        await listener.stop()
        microphoneIsOn = false
        reply(false)
        windows.showMicrophoneSign(nil)
    }

    /// Starts listening again after the microphone changed or recognition failed. Gives up if that fails too.
    private func listeningFailed(_ message: String) {
        guard isHandsFree, settings.handsFree else { return }
        if isBusy { stop("Stopped, because listening was interrupted.") }
        Task {
            await closeMicrophone()
            try? await Task.sleep(for: .seconds(1))
            if settings.handsFree { handsFreeChanged() }
        }
    }

    private func heard(_ words: [HeardWord], _ final: Bool) {
        if talkingByKey {
            let text = words.map(\.text).joined(separator: " ")
            heardByKey = [finalByKey, text].filter { !$0.isEmpty }.joined(separator: " ")
            if final { finalByKey = heardByKey }
            transcript = heardByKey
            return
        }
        log("heard \(final ? "final" : "partial"): \(words.map(\.text).joined(separator: " "))")
        handle(voice.heard(words, isFinal: final))
        let text = voice.currentText
        if !text.isEmpty, voice.state != .asking {
            if !isBusy { transcript = text; if phase != .listening { show(.listening) } }
        }
    }

    private func audio(_ time: Double, _ level: Double) {
        guard !talkingByKey else { return }
        if voice.isWaitingForAnswer, time - lastSoundCheck > 0.25 {
            lastSoundCheck = time
            if OtherSound.isPlaying { voice.otherSoundPlaying() }
        }
        handle(voice.audio(until: time, level: level))
        if voiceState != voice.state { voiceState = voice.state }
    }

    private func handle(_ outputs: [VoiceSession.Output]) {
        for output in outputs {
            log("means \(output)")
            switch output {
            case .stop:
                speechID += 1
                speaker.hush()
                stop("Stopped")
            case .answer(let yes, let reason):
                if yes { reply(true); break }
                reply(false)
                switch reason {
                case .otherSound: say("Other sound is playing, so I can't take a spoken answer. Nothing was done.")
                case .said: say("Okay, not done.")
                case .unclear: say("I didn't hear a clear answer. Nothing was done.")
                case .silence: say("No answer. Nothing was done.")
                }
            case .command(let text):
                // With numbers on screen, a number is enough.
                if numbered != nil, let number = CommandParser.number(Words.normalize(text)) { execute("click \(number)", spoken: true) } else { execute(text, spoken: true) }
            case .dictate(let text):
                dictated.append(text + " ")
                typeDictated()
            case .woke: say("Listening.")
            case .dictationStarted: say("Dictation on.")
            case .dictationEnded: say("Dictation off.")
            case .slept:
                if phase == .listening { hide() }
            case .turnOff:
                say("Microphone off.")
                settings.handsFree = false
            }
        }
    }

    private func typeDictated() {
        guard !isBusy, !dictated.isEmpty else { return }
        let text = dictated.joined()
        dictated = []
        execute(text, actions: [.type(text)], spoken: true)
    }

    /// Speaks a short reply when hands-free, and tells the session to ignore it.
    private func say(_ text: String) { Task { await speak(text) } }

    private func speak(_ text: String) async {
        guard isHandsFree, settings.speaksReplies || answer != nil || pendingQuestion else { return }
        let text = Spoken.safe(text)
        speechID += 1
        let id = speechID
        log("says \(text)")
        voice.startedSpeaking(text)
        await speaker.say(text, language: settings.language)
        guard id == speechID else { return }
        #if DEBUG
        testAudio?.ownVoiceEnded()
        #endif
        voice.endedSpeaking()
    }

    // MARK: Running

    func execute(_ text: String, actions: [Action]? = nil, spoken: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if isBusy { stop("Stopped") }
        transcript = text
        if actions == nil, ["stop", "cancel", "never mind", "stop it"].contains(Words.normalize(text)) {
            interrupted = nil
            return end("Stopped", failed: false)
        }

        let previous = interrupted.flatMap { Date.now.timeIntervalSince($0.at) < 30 ? $0.text : nil }
        interrupted = nil
        step = ""
        runID += 1
        let id = runID
        let seen = numbered
        numbered = nil
        windows.showNumbers(nil)
        show(.working)
        registerEscape()
        voice.setBusy(true)
        watcher.start { [weak self] reason in self?.stop(reason) }
        watcher.isPaused = false

        run = Task {
            var message = "Done", failed = false, declined = false
            do {
                let parser = CommandParser(installedApps: apps.names)
                let engine = Engine(rules: SafetyRules(ownBundleID: ownBundleID), screen: reader, performer: performer, confirmer: self, stepLimit: settings.stepLimit)
                let onEvent: (Engine.Event) -> Void = { event in
                    guard id == self.runID, !Task.isCancelled else { return }
                    switch event {
                    case .thinking: self.step = "Thinking"
                    case .step(let number, let summary): self.step = "\(number). \(summary)"
                    case .finished(let result): message = result
                    }
                }
                // Give the keyboard back to the app in front after the command field closes.
                try await Task.sleep(for: .milliseconds(60))
                if let actions {
                    try await engine.run(actions, onEvent: onEvent)
                } else {
                    let planner = parser.parse(text) == nil ? try settings.makePlanner() : nil
                    try await engine.run(text, previous: previous, numbered: seen, parser: parser, planner: planner, onEvent: onEvent)
                }
            } catch is CancellationError { return } catch {
                message = error.localizedDescription
                failed = true
                declined = error as? EngineFailure == .declined
                if case .ambiguous(let label, _) = error as? EngineFailure, id == self.runID { message = offerNumbers(label) ?? message }
            }
            guard id == self.runID else { return }
            finishRun()
            end(message, failed: failed)
            // A spoken no already has its own reply, and dictation should not be interrupted by "Done".
            if spoken, !declined, failed || actions == nil { say(message) }
            typeDictated()
        }
    }

    /// Several items share a name: number just those, so one can be chosen by voice.
    private func offerNumbers(_ label: String) -> String? {
        guard var screen = reader.last, case .many(let matches) = screen.find(label) else { return nil }
        numbered = screen
        screen.elements = matches
        windows.showNumbers(screen)
        return "\(matches.count) items are called \(label). Say the number."
    }

    /// Stops at once: no further event is posted after this returns.
    func stop(_ reason: String) {
        log("stopped: \(reason)")
        if isBusy { interrupted = (transcript, .now) }
        run?.cancel()
        runID += 1
        dictated = []
        if talkingByKey {
            talkingByKey = false
            Task { await closeMicrophone() }
        }
        finishRun()
        hotKeys.unregister(.escape)
        show(.stopped(reason))
        hideSoon(after: 3)
    }

    private func finishRun() {
        run = nil
        voice.setBusy(false)
        watcher.stop()
        hotKeys.unregister(.escape)
        reply(false)
    }

    // MARK: Confirmation

    @ObservationIgnored private var pendingQuestion = false

    func confirm(_ question: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        // The user needs the mouse to answer.
        watcher.isPaused = true
        let id = runID
        show(.asking(question))
        let byVoice = isHandsFree
        let limit = Task { try await Task.sleep(for: .seconds(byVoice ? 90 : 30)); if id == self.runID { self.reply(false) } }
        if byVoice {
            // Read it out, then listen. The session answers no after silence.
            pendingQuestion = true
            voice.ask()
            Task { await speak(question); pendingQuestion = false }
        }
        let result = await withCheckedContinuation { answer = $0 }
        limit.cancel()
        voice.questionClosed()
        if id == runID {
            pendingQuestion = false
            if byVoice, result { speechID += 1; speaker.hush(); voice.endedSpeaking() }
            show(.working)
            // Let the click on the button finish before watching again.
            try? await Task.sleep(for: .milliseconds(350))
            watcher.isPaused = false
        }
        return result && id == runID
    }

    func reply(_ allowed: Bool) {
        answer?.resume(returning: allowed)
        answer = nil
    }

    // MARK: Overlay

    private func show(_ new: Phase) {
        hideTask?.cancel()
        phase = new
        windows.showStatus(model: self)
    }

    private func end(_ message: String, failed: Bool) {
        log("ended: \(message)")
        hotKeys.unregister(.escape)
        show(.ended(message, failed: failed))
        hideSoon(after: failed ? 7 : 3)
    }

    private func hideSoon(after seconds: Int) {
        hideTask = Task {
            try await Task.sleep(for: .seconds(seconds))
            hide()
        }
    }

    private func hide() {
        hideTask?.cancel()
        phase = .idle
        windows.hideStatus()
    }

    func showSettings() { windows.showSettings(model: self) }

    // MARK: Development

    /// Development builds print what they hear. Release builds never write commands or transcripts anywhere.
    private func log(_ text: @autoclosure () -> String) {
        #if DEBUG
        if testAudio != nil { print(String(format: "%6.2f ", voice.now) + text()); fflush(stdout) }
        #endif
    }

    #if DEBUG
    func listen(to audio: TestAudio, echo: Bool) {
        testAudio = audio
        speaker.isMuted = true
        audio.moment = { [weak self] in
            guard let self else { return "" }
            if self.voice.isWaitingForAnswer { return "asking" }
            if self.speechID != 0, self.speaker.isTalking { return "speaking" }
            return self.isBusy ? "busy" : "idle"
        }
        if echo { speaker.onUtterance = { audio.hearOwnVoice($0) } }
        settings.handsFree = true
        handsFreeChanged()
    }
    #endif
}
