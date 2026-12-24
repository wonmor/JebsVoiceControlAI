import Foundation

/// One recognised word and when it was said, in seconds of audio since listening began.
public struct HeardWord: Sendable, Equatable {
    public let text: String
    public let start: Double
    public let end: Double
    public let confidence: Double

    public init(_ text: String, start: Double, end: Double, confidence: Double = 1) {
        self.text = text
        self.start = start
        self.end = end
        self.confidence = confidence
    }
}

/// Decides what heard words mean when nobody touches the Mac: wake phrase, end of speech, stop, answers and dictation.
/// It keeps time by the audio itself and holds only the current sentence, in memory.
public struct VoiceSession: Sendable {
    public enum Output: Sendable, Equatable {
        case woke, command(String), stop, answer(Bool, Reason), dictate(String), dictationStarted, dictationEnded, slept, turnOff
    }

    public enum Reason: Sendable, Equatable { case said, unclear, silence, otherSound }
    public enum State: Sendable, Equatable { case asleep, awake, dictating, asking }

    public static let wakePhrase = "Hey Jeb"

    /// Seconds without a new word, and of quiet, that end a sentence.
    var pause = 0.9
    /// In constant noise there is no quiet, so a longer time without new words ends it.
    var pauseInNoise = 2.2
    var followUp = 12.0
    var answerTime = 8.0
    /// Echo and speech recognition timing are not exact, so ignore a little after our own voice ends.
    var afterOwnVoice = 0.35
    var minimumYesConfidence = 0.5

    public private(set) var now = 0.0
    private var finals: [HeardWord] = []
    private var volatiles: [HeardWord] = []
    private var cutoff = 0.0
    private var lastChange = 0.0
    private var lastText = ""
    private var lastLoud = -10.0
    private var floor = -50.0

    private var awakeUntil = 0.0
    private var isAwake = false
    private var isDictating = false
    private var isBusy = false
    private var isSpeaking = false
    private var spokenText = ""
    private var spokenEnd = -10.0
    private var spokenStart = 0.0
    private var isAsking = false
    private var answerBy = Double.infinity
    private var soundDuringQuestion = false
    private var stoppedAt = -10.0

    public init() {}

    public var state: State { isAsking ? .asking : isDictating ? .dictating : isAwake ? .awake : .asleep }
    public var isWaitingForAnswer: Bool { isAsking && !isSpeaking }
    /// The words of the sentence being spoken now, for the live transcript.
    public var currentText: String { isSpeaking || (state == .asleep && Self.afterWake(Self.join(fresh)) == nil) ? "" : Self.join(fresh) }

    // MARK: What the app reports

    public mutating func wake() { isAwake = true; stayAwake() }

    public mutating func setBusy(_ busy: Bool) {
        isBusy = busy
        stayAwake()
    }

    public mutating func startedSpeaking(_ text: String) {
        isSpeaking = true
        spokenText = Words.normalize(text)
        spokenStart = now
    }

    public mutating func endedSpeaking() {
        guard isSpeaking else { return }
        isSpeaking = false
        spokenEnd = now
        cutoff = max(cutoff, now + afterOwnVoice)
        if isAsking { answerBy = now + answerTime }
        stayAwake()
    }

    /// Call before the question is read out. Only words said after it has been read count.
    public mutating func ask() {
        isAsking = true
        soundDuringQuestion = false
        cutoff = max(cutoff, now)
        answerBy = now + answerTime
    }

    public mutating func questionClosed() { isAsking = false; answerBy = .infinity }

    /// Another app is playing sound, so a "yes" may have come from the Mac's own speakers.
    public mutating func otherSoundPlaying() { if isWaitingForAnswer { soundDuringQuestion = true } }

    // MARK: What the microphone reports

    public mutating func heard(_ words: [HeardWord], isFinal: Bool) -> [Output] {
        if isFinal { finals += words; volatiles = [] } else { volatiles = words }
        finals.removeAll { $0.end < min(cutoff, now - 30) }

        let text = Self.join(fresh)
        if text != lastText { lastText = text; lastChange = now }

        // "Stop" acts on the first sign of the word, without waiting for the end of the sentence.
        guard isBusy || isSpeaking || isAsking else { return [] }
        let candidates = isSpeaking ? (finals + volatiles).filter { Self.middle($0) > max(spokenStart, stoppedAt) } : fresh
        guard let stop = candidates.last(where: { Self.stopWords.contains(Words.normalize($0.text)) }) else { return [] }
        if isDictating, !isAsking, Self.stopWords.contains(Words.normalize(Self.join(candidates))) == false { return [] }
        cutoff = max(cutoff, stop.end)
        stoppedAt = stop.end
        lastText = Self.join(fresh)
        isSpeaking = false
        isBusy = false
        isDictating = false
        questionClosed()
        wake()
        return [.stop]
    }

    /// Reports audio up to `time` with its loudness in decibels.
    public mutating func audio(until time: Double, level: Double) -> [Output] {
        floor = min(max(level, -80), floor + 3 * max(0, time - now))
        now = time
        if level > max(floor + 12, -55) { lastLoud = time }
        if isSpeaking { return [] }

        let words = fresh
        if !words.isEmpty {
            let still = now - lastChange, quiet = now - lastLoud
            // A provisional word may still be corrected, so give the final version a moment to arrive.
            let wait = volatiles.contains { Self.middle($0) > cutoff } ? pause + 0.8 : pause
            if (still >= wait && quiet >= wait) || still >= pauseInNoise {
                cutoff = max(words.last!.end, now - 0.3)
                lastText = ""
                return sentence(words)
            }
        }
        // Silence, or speech that never became words, means no.
        if isAsking, now > answerBy, words.isEmpty || now > answerBy + 4 {
            questionClosed()
            return [.answer(false, now - lastLoud < answerTime ? .unclear : .silence)]
        }
        if isDictating, !isBusy, words.isEmpty, now > awakeUntil + 20 { isDictating = false; return [.dictationEnded] }
        if isAwake, !isBusy, !isAsking, !isDictating, words.isEmpty, now > awakeUntil, now - lastLoud > 1 { isAwake = false; return [.slept] }
        return []
    }

    // MARK: Meaning

    private mutating func sentence(_ words: [HeardWord]) -> [Output] {
        let raw = Self.join(words)
        var plain = Words.normalize(raw)
        guard !plain.isEmpty else { return [] }

        // Our own voice, heard late through the microphone.
        if now - spokenEnd < 4, " \(spokenText) ".contains(" \(plain) ") { return [] }

        if isAsking {
            questionClosed()
            stayAwake()
            let answer = Self.afterWake(raw).map(Words.normalize) ?? plain
            guard Self.yes.contains(answer) else { return [.answer(false, Self.isNo(answer) ? .said : .unclear)] }
            if soundDuringQuestion { return [.answer(false, .otherSound)] }
            let confidence = words.map(\.confidence).min() ?? 0
            return [confidence >= minimumYesConfidence ? .answer(true, .said) : .answer(false, .unclear)]
        }

        if isDictating {
            stayAwake()
            if Self.endDictation.contains(plain) { isDictating = false; return [.dictationEnded] }
            return [.dictate(raw)]
        }

        var rest = raw
        let called = Self.afterWake(raw)
        if let called { rest = called } else if !isAwake { return [] }
        plain = Words.normalize(rest)

        // The first word of "stop listening" may already have been used to stop.
        if words[0].start - stoppedAt < 0.8, plain == "listening" { plain = "stop listening" }
        if isBusy {
            // Talking in the room is not a command. A correction is.
            guard called != nil || Self.corrections.contains(plain.components(separatedBy: " ")[0]) else { return [] }
            guard !plain.isEmpty else { return [] }
            isBusy = false
            wake()
            return [.stop, .command(Self.clean(rest))]
        }
        wake()
        if Self.sleep.contains(plain) { isAwake = false; return [.slept] }
        if Self.off.contains(plain) { isAwake = false; return [.turnOff] }
        if Self.startDictation.contains(plain) { isDictating = true; return [.dictationStarted] }
        if plain.isEmpty { return [.woke] }
        if Self.stopWords.contains(plain) { return [] }
        return [.command(Self.clean(rest))]
    }

    static let stopWords: Set<String> = ["stop", "cancel", "halt"]
    static let yes: Set<String> = ["yes", "yes please", "yes do it", "yes go ahead", "do it", "go ahead"]
    static let corrections: Set<String> = ["no", "actually", "wait", "instead", "not"]
    static let sleep: Set<String> = ["go to sleep", "sleep now", "good night"]
    static let off: Set<String> = ["stop listening", "turn off listening", "turn off the microphone", "turn the microphone off", "microphone off"]
    static let startDictation: Set<String> = ["start dictation", "begin dictation", "start dictating", "dictation"]
    static let endDictation: Set<String> = ["end dictation", "stop dictation", "stop dictating", "finish dictation", "stop"]

    static func isNo(_ text: String) -> Bool { ["no", "nope", "dont", "never"].contains(text.components(separatedBy: " ")[0]) }

    /// The words after the last wake phrase, or nil when it was not said. Speech recognition often
    /// writes "Jeb" as another short name, so those count too. Waking by mistake is harmless: risky steps still ask.
    static func afterWake(_ text: String) -> String? {
        text.matches(of: /\b(?:hey|hay|hi|hello|okay|ok)[ ,.!]+(?:jeb|jebb|jep|jab|jebs|jed|geb|deb|jim|jeff|jig|jam)\b[ ,.!?]*/.ignoresCase()).last.map { String(text[$0.range.upperBound...]) }
    }

    /// Speech recognition ends sentences with a full stop, which nobody asked to have typed.
    static func clean(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    // MARK: Words

    private var fresh: [HeardWord] { (finals + volatiles).filter { Self.middle($0) > cutoff } }
    private static func middle(_ word: HeardWord) -> Double { (word.start + word.end) / 2 }
    private static func join(_ words: [HeardWord]) -> String { words.map(\.text).joined(separator: " ") }
    private mutating func stayAwake() { awakeUntil = now + followUp }
}

/// Prepares text for the spoken reply.
public enum Spoken {
    /// The app listens for "stop" while it talks, so it never says that word itself. The exact text stays on screen.
    public static func safe(_ text: String, limit: Int = 400) -> String {
        var result = text.replacing(/\bstop(ped|ping|s)?\b/.ignoresCase()) { "halt" + (($0.output.1.map { $0 == "ped" ? "ed" : $0 == "ping" ? "ing" : "s" }) ?? "") }
        result = result.replacing(/\bcancell?(ed|ing|s)?\b/.ignoresCase()) { $0.output.1 == "ed" ? "called off" : "call off" }
        result = result.replacing(/\bhey,? jeb\b/.ignoresCase(), with: "the wake phrase")
        guard result.count > limit else { return result }
        return result.prefix(limit) + ". The rest is on screen."
    }
}
