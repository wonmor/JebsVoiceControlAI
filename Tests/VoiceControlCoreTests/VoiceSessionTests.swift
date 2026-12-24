import Testing
@testable import VoiceControlCore

/// Feeds words and loudness the way the listener does, in steps of 50 ms.
struct Room {
    var session = VoiceSession()
    var time = 0.0
    var outputs: [VoiceSession.Output] = []

    mutating func quiet(_ seconds: Double, level: Double = -60) {
        for _ in 0..<Int((seconds / 0.05).rounded()) { time += 0.05; outputs += session.audio(until: time, level: level) }
    }

    /// Says words at three per second, reported word by word and then as final.
    mutating func say(_ text: String, confidence: Double = 1) {
        var words: [HeardWord] = []
        for word in text.split(separator: " ") {
            words.append(HeardWord(String(word), start: time, end: time + 0.3, confidence: confidence))
            quiet(0.35, level: -20)
            outputs += session.heard(words, isFinal: false)
        }
        outputs += session.heard(words, isFinal: true)
    }

    mutating func speak(_ text: String, heardByMicrophone: Bool = true) {
        session.startedSpeaking(text)
        if heardByMicrophone { say(text) } else { quiet(1) }
        session.endedSpeaking()
    }

    mutating func take() -> [VoiceSession.Output] { defer { outputs = [] }; return outputs }
}

struct VoiceSessionTests {
    @Test func nothingHappensWithoutTheWakePhrase() {
        var room = Room()
        room.say("open notes and delete everything")
        room.quiet(3)
        #expect(room.take().isEmpty)
    }

    @Test func wakePhraseAndCommandInOneSentence() {
        var room = Room()
        room.say("so anyway Hey Jeb, open notes.")
        #expect(room.take().isEmpty)
        room.quiet(0.5)
        #expect(room.take().isEmpty, "a short pause does not end the command")
        room.quiet(1)
        #expect(room.take() == [.command("open notes")])
    }

    @Test(arguments: ["Hey, Jeb, scroll down.", "Okay, Jed, scroll down.", "Hello Jeb. Scroll down.", "Hey Jim, scroll down"])
    func waysTheWakePhraseIsWritten(text: String) {
        var room = Room()
        room.say(text); room.quiet(1.5)
        #expect(room.take().count == 1)
        #expect(room.session.state == .awake)
    }

    @Test func wakePhraseAloneThenFollowUps() {
        var room = Room()
        room.say("Hey Jeb"); room.quiet(1.5)
        #expect(room.take() == [.woke])
        room.say("scroll down"); room.quiet(1.5)
        room.say("scroll up"); room.quiet(1.5)
        #expect(room.take() == [.command("scroll down"), .command("scroll up")])
        room.quiet(15)
        #expect(room.take() == [.slept])
        room.say("scroll down"); room.quiet(2)
        #expect(room.take().isEmpty)
    }

    @Test func waitsForTheFinalWordsBeforeActing() {
        var room = Room()
        room.quiet(1)
        _ = room.session.heard([HeardWord("Hey", start: 0.1, end: 0.3), HeardWord("Jeb", start: 0.3, end: 0.5), HeardWord("notesno", start: 0.5, end: 0.9)], isFinal: false)
        room.quiet(1.2)
        #expect(room.take().isEmpty)
        _ = room.session.heard([HeardWord("Hey", start: 0.1, end: 0.3), HeardWord("Jeb", start: 0.3, end: 0.5), HeardWord("open notes", start: 0.5, end: 0.9)], isFinal: true)
        room.quiet(1.2)
        #expect(room.take() == [.command("open notes")])
    }

    @Test func commandEndsInConstantNoise() {
        var room = Room()
        room.quiet(5, level: -30)
        room.say("Hey Jeb scroll down")
        room.quiet(3, level: -30)
        #expect(room.take() == [.command("scroll down")])
    }

    @Test func stopActsBeforeTheSentenceEnds() {
        var room = Room()
        room.session.wake()
        room.session.setBusy(true)
        room.say("stop")
        #expect(room.take() == [.stop])
        room.quiet(2)
        #expect(room.take().isEmpty)
    }

    @Test func stopWorksWithoutTheWakePhraseAndDuringOwnVoice() {
        var room = Room()
        room.session.startedSpeaking("I found three items")
        room.say("I found stop")
        #expect(room.take() == [.stop])
        #expect(room.session.state == .awake)
    }

    @Test func wordsAfterStopAreTheNextCommand() {
        var room = Room()
        room.session.wake()
        room.session.setBusy(true)
        room.say("stop scroll up"); room.quiet(2)
        #expect(room.take() == [.stop, .command("scroll up")])
    }

    @Test func talkInTheRoomIsIgnoredWhileWorkingButCorrectionsCount() {
        var room = Room()
        room.session.wake()
        room.session.setBusy(true)
        room.say("did you feed the cat"); room.quiet(2)
        #expect(room.take().isEmpty)
        room.say("no the blue one"); room.quiet(2)
        #expect(room.take() == [.stop, .command("no the blue one")])
    }

    @Test func ownVoiceIsNeverACommandOrAnAnswer() {
        var room = Room()
        room.session.wake()
        room.speak("Hey Jeb open notes"); room.quiet(3)
        #expect(room.take().isEmpty)
        room.session.ask()
        room.speak("Type yes into Mail?")
        room.quiet(1)
        #expect(room.take().isEmpty)
        room.quiet(9)
        #expect(room.take() == [.answer(false, .silence)])
    }

    @Test func lateEchoOfOwnVoiceIsRejected() {
        var room = Room()
        room.session.wake()
        room.session.ask()
        room.speak("Type yes into Mail?", heardByMicrophone: false)
        room.quiet(0.5)
        room.say("yes"); room.quiet(1.5)
        #expect(!room.take().contains(.answer(true, .said)))
    }

    @Test(arguments: ["yes", "Yes.", "yes do it", "Hey Jeb, yes", "go ahead"])
    func clearYes(text: String) {
        #expect(answer(text) == [.answer(true, .said)])
    }

    @Test(arguments: ["no", "no don't", "yes no", "yesterday", "yes but not that one", "maybe", "yeah right", "what", "um yes I think so maybe"])
    func anythingElseIsNo(text: String) {
        let result = answer(text)
        #expect(result == [.answer(false, .said)] || result == [.answer(false, .unclear)])
    }

    @Test func unclearYesIsNo() { #expect(answer("yes", confidence: 0.3) == [.answer(false, .unclear)]) }
    @Test func yesWhileTheMacPlaysSoundIsNo() { #expect(answer("yes", sound: true) == [.answer(false, .otherSound)]) }
    @Test func stopIsAlsoAnAnswer() { #expect(answer("stop") == [.stop]) }

    @Test func yesBeforeTheQuestionIsReadDoesNotCount() {
        var room = Room()
        room.session.wake()
        room.say("yes")
        room.session.ask()
        room.speak("Click Send in Mail?", heardByMicrophone: false)
        room.quiet(10)
        #expect(room.take() == [.answer(false, .silence)])
    }

    @Test func earlyYesDoesNotCountEvenBeforeReadingStarts() {
        var room = Room()
        room.session.wake()
        room.say("yes")
        room.session.ask()
        room.quiet(3)
        #expect(room.take().isEmpty)
    }

    @Test func dictationTypesEverythingUntilItEnds() {
        var room = Room()
        room.session.wake()
        room.say("start dictation"); room.quiet(1.5)
        room.session.setBusy(true)
        room.say("Please stop by at noon and open notes."); room.quiet(1.5)
        room.session.setBusy(false)
        room.say("end dictation"); room.quiet(1.5)
        #expect(room.take() == [.dictationStarted, .dictate("Please stop by at noon and open notes."), .dictationEnded])
    }

    @Test func sleepAndOff() {
        var room = Room()
        room.session.wake()
        room.say("go to sleep"); room.quiet(1.5)
        #expect(room.take() == [.slept])
        room.say("scroll down"); room.quiet(1.5)
        #expect(room.take().isEmpty)
        room.say("Hey Jeb stop listening"); room.quiet(1.5)
        #expect(room.take() == [.turnOff])
        room.session.wake()
        room.session.setBusy(true)
        room.say("stop listening"); room.quiet(1.5)
        #expect(room.take() == [.stop, .turnOff])
    }

    @Test func spokenTextNeverContainsWordsTheAppListensFor() {
        let text = Words.normalize(Spoken.safe("Click \"Stop Sharing\"? You stopped. Cancel, cancelled. Hey Jeb"))
        for word in ["stop", "stopped", "cancel", "cancelled", "jeb"] { #expect(!" \(text) ".contains(" \(word) ")) }
    }

    func answer(_ text: String, confidence: Double = 1, sound: Bool = false) -> [VoiceSession.Output] {
        var room = Room()
        room.session.wake()
        room.session.ask()
        room.speak("Click Send in Mail?")
        room.quiet(0.6)
        if sound { room.session.otherSoundPlaying() }
        room.say(text, confidence: confidence)
        room.quiet(1.5)
        return room.take()
    }
}
