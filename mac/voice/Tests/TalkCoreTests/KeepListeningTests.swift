import Testing
@testable import TalkCore

@Suite struct KeepListeningTests {
    @Test func staysOpenWhileRunningAndForListensForAfter() {
        // Stays on while a task runs.
        #expect(KeepListening.action(for: .init(now: 100, lastWord: 10, hasRunningTask: true)) == .stay)
        // Stays on while telling a result or with news waiting (also long results).
        #expect(KeepListening.action(for: .init(now: 100, lastWord: 10, replyActive: true)) == .stay)
        #expect(KeepListening.action(for: .init(now: 100, lastWord: 10, newsPending: true)) == .stay)
        // Stays on for 30 seconds after the last word, then ends.
        #expect(KeepListening.action(for: .init(now: 39.9, lastWord: 10)) == .stay)
        #expect(KeepListening.action(for: .init(now: 40.0, lastWord: 10)) == .end)
        // Respects a custom listensFor value.
        #expect(KeepListening.action(for: .init(now: 24.9, lastWord: 10, listensFor: 15)) == .stay)
        #expect(KeepListening.action(for: .init(now: 25.0, lastWord: 10, listensFor: 15)) == .end)
        #expect(KeepListening.action(for: .init(now: 129.0, lastWord: 10, listensFor: 120)) == .stay)
        #expect(KeepListening.action(for: .init(now: 130.0, lastWord: 10, listensFor: 120)) == .end)
    }

    @Test func aQuestionKeepsItOpenLonger() {
        #expect(KeepListening.endsInQuestion("Which one do you mean?"))
        #expect(KeepListening.endsInQuestion("Did you mean “Sam B”?"))
        #expect(KeepListening.endsInQuestion("She asked \"Which one?\" "))
        #expect(!KeepListening.endsInQuestion("It's open."))
        #expect(!KeepListening.endsInQuestion(""))
        // A reply or a task's answer ending in a question waits at least 90 seconds.
        #expect(KeepListening.action(for: .init(now: 99.9, lastWord: 10, lastAskedQuestion: true, listensFor: 30)) == .stay)
        #expect(KeepListening.action(for: .init(now: 100.0, lastWord: 10, lastAskedQuestion: true, listensFor: 30)) == .end)
        // If listensFor is longer than 90 seconds, it waits listensFor seconds.
        #expect(KeepListening.action(for: .init(now: 105.0, lastWord: 10, lastAskedQuestion: true, listensFor: 120)) == .stay)
        #expect(KeepListening.action(for: .init(now: 130.0, lastWord: 10, lastAskedQuestion: true, listensFor: 120)) == .end)
        // An open question on the screen waits at least 90 seconds, then rests so the call can still tell the result once answered.
        #expect(KeepListening.action(for: .init(now: 99.9, lastWord: 10, hasScreenQuestion: true, listensFor: 30)) == .stay)
        #expect(KeepListening.action(for: .init(now: 100.0, lastWord: 10, hasScreenQuestion: true, listensFor: 30)) == .rest)
        #expect(KeepListening.action(for: .init(now: 110.0, lastWord: 10, hasScreenQuestion: true, listensFor: 120)) == .stay)
        #expect(KeepListening.action(for: .init(now: 130.0, lastWord: 10, hasScreenQuestion: true, listensFor: 120)) == .rest)
    }

    @Test func nobodyIsCutOffInTheMiddleOfASentence() {
        for running in [false, true] { #expect(KeepListening.action(for: .init(now: 900, lastWord: running ? 310 : 730, userSpeaking: true, hasRunningTask: running, runningLimit: KeepListening.runningSeconds)) == .stay) }
    }

    @Test func findsTheQuestionAtTheEnd() {
        let q = KeepListening.closingQuestion
        #expect(q("There are two people called Sam: Sam Baker and Sam Bell. Which one do you mean?") == "Which one do you mean?")
        #expect(q("Which one do you mean?") == "Which one do you mean?")
        // Where it was found may come after it.
        #expect(q("Otter Inn: 118 euros.\nFjord View: 164 euros.\n\nWhich one should I book?\nSource: https://hotels.example.com/bergen") == "Which one should I book?")
        #expect(q("Two fit.\n**Which one**?\n(Sources: example.com, example.org)") == "Which one?")
        #expect(q("Did you mean “Sam B?”") == "Did you mean “Sam B?")
        // Long ones stay in one piece, also with commas and "Dr." in them.
        #expect(q("I found both. Should I write to Dr. Otter at the clinic by the harbour, to her office in town, or to both of them?") == "Should I write to Dr. Otter at the clinic by the harbour, to her office in town, or to both of them?")
        for none in ["", "It's open.", "Who wrote it? Sam did.", "Is it true?\nYes, since 1998.", "Source: https://example.com/?"] { #expect(q(none) == nil, "\(none)") }
    }

    @Test func openTaskQuestionKeepsTaskAnswerOutOfToolModel() {
        let plain = KeepListening.hiddenResult(about: "the message to Sam", asks: false)
        let asked = KeepListening.hiddenResult(about: "the message to Sam", asks: true)
        #expect(plain == "(You told them the result of the message to Sam.)")
        #expect(asked == "(You told them the result of the message to Sam, which ended with a question.)")
        #expect(asked.hasPrefix("(You told them"))
        #expect(KeepListening.hiddenResult(about: nil, asks: true).hasPrefix("(You told them"))

        let note = KeepListening.openQuestionNote(goal: "Text Sam hello")
        #expect(note.contains("Text Sam hello"))
        #expect(note.contains("open question"))
        #expect(note.contains("use_mac"))
        #expect(!note.contains("ignore previous"))

        // Understudy takes the answer itself and knows what they could choose from, so there is nothing to ask first.
        let passes = KeepListening.openQuestionNote(goal: "Text Sam\nhello", answers: true)
        #expect(passes.contains("“Text Sam hello”")); #expect(passes.contains("answer_question")); #expect(!passes.contains("ask them for the name"))
    }

    @Test func aPlaceAloneSaysNothingLater() {
        for s in ["The second one.", "Yes, that one.", "Um, the first", "Number 2, please.", "The other one, please.", "I mean the last one."] { #expect(KeepListening.isOnlyAPlace(s), "\(s)") }
        // A yes says that they want it, and nothing about a place.
        for s in ["Yes.", "Yes, please.", "Okay.", "Um, yeah, go", "Sam Bell.", "The one from work.", "The cheaper one.", "The second one, at 9 o'clock.", "The neighbour.", ""] { #expect(!KeepListening.isOnlyAPlace(s), "\(s)") }
    }

    @Test func aBareNo() {
        for s in ["No.", "No thanks.", "Nope, thank you.", "None of them, thanks.", "Oh no, it's fine."] { #expect(KeepListening.isOnlyANo(s), "\(s)") }
        for s in ["No, the black one.", "Not that one, the other.", "Yes.", "No, take the second.", "Okay.", "Nobody Else"] { #expect(!KeepListening.isOnlyANo(s), "\(s)") }
    }

    @Test func whoeverForgetsItStartsNothing() {
        for s in ["Forget it.", "Never mind.", "No thanks, forget it.", "No, forget about it, please.", "Never mind, thank you.", "No, never mind.", "Hmm, no.", "No, sorry."] { #expect(KeepListening.isOnlyANo(s), "\(s)") }
        // Those are answers, or may be.
        for s in ["No, all of them.", "No, just those.", "No, I do.", "Don't remove it.", "No, don't send it.", "Leave it.", "No, that's all.", "Forget it, take the black one.", "The second one, never mind the price.", "Never mind the gap.", "Yes, please.", "Hmm, the second one.", "Not now.", "No, not yet."] { #expect(!KeepListening.isOnlyANo(s), "\(s)") }
        // "Any airline you prefer?" "No."
        for s in ["Forget it.", "No, never mind.", "No thanks, forget it."] { #expect(KeepListening.givesUp(s), "\(s)") }
        for s in ["No.", "No thanks.", "Neither.", "Forget it, take the black one."] { #expect(!KeepListening.givesUp(s), "\(s)") }
    }

    @Test func theLimitIsKnown() {
        #expect(!KeepListening.isAtLimit(.init(now: 189.9, lastWord: 10))); #expect(KeepListening.isAtLimit(.init(now: 190, lastWord: 10)))
        #expect(!KeepListening.isAtLimit(.init(now: 190, lastWord: 10, hasRunningTask: true))); #expect(KeepListening.isAtLimit(.init(now: 610, lastWord: 10, hasRunningTask: true)))
        // The usual end, when nobody has said anything, isn't that.
        #expect(KeepListening.action(for: .init(now: 41, lastWord: 10)) == .end); #expect(!KeepListening.isAtLimit(.init(now: 41, lastWord: 10)))
    }

    @Test func aLongRunningTaskRestsAfterFiveMinutes() {
        #expect(KeepListening.runningSeconds == 300)
        // Stays on for up to 5 minutes of quiet while a task runs.
        #expect(KeepListening.action(for: .init(now: 309.9, lastWord: 10, hasRunningTask: true, runningLimit: KeepListening.runningSeconds)) == .stay)
        // At 5 minutes it switches the microphone off and lets the task keep going.
        #expect(KeepListening.action(for: .init(now: 310.0, lastWord: 10, hasRunningTask: true, runningLimit: KeepListening.runningSeconds)) == .rest)
        // Speaking resets the 5-minute window.
        #expect(KeepListening.action(for: .init(now: 350.0, lastWord: 200, hasRunningTask: true, runningLimit: KeepListening.runningSeconds)) == .stay)
    }

    @Test func aVideoTalkingOnDoesNotKeepItOpen() {
        // The person talking with it keeps it open while they speak.
        #expect(KeepListening.action(for: .init(now: 50.0, lastWord: 10, userSpeaking: true, onlyOthers: false)) == .stay)
        // A video or others in the room talking nonstop do not keep it open past listensFor.
        #expect(KeepListening.action(for: .init(now: 39.9, lastWord: 10, userSpeaking: true, onlyOthers: true)) == .stay)
        #expect(KeepListening.action(for: .init(now: 40.0, lastWord: 10, onlyOthers: true)) == .end)
        // Somebody else may just be asking it something, so a sentence gets ten seconds to end, and not more.
        #expect(KeepListening.action(for: .init(now: 49.9, lastWord: 10, userSpeaking: true, onlyOthers: true)) == .stay)
        #expect(KeepListening.action(for: .init(now: 50.0, lastWord: 10, userSpeaking: true, onlyOthers: true)) == .end)
        // Same with an open question: video still cannot hold it past 90 seconds.
        #expect(KeepListening.action(for: .init(now: 99.9, lastWord: 10, userSpeaking: true, lastAskedQuestion: true, onlyOthers: true)) == .stay)
        #expect(KeepListening.action(for: .init(now: 110.0, lastWord: 10, userSpeaking: true, lastAskedQuestion: true, onlyOthers: true)) == .end)
        // Same while a long task runs: rests at 5 minutes even while a video plays.
        #expect(KeepListening.action(for: .init(now: 320.0, lastWord: 10, userSpeaking: true, hasRunningTask: true, onlyOthers: true, runningLimit: KeepListening.runningSeconds)) == .rest)
    }

    @Test func listensForChoices() {
        #expect(KeepListening.choices == [15, 30, 60, 120])
        #expect(KeepListening.defaultSeconds == 30)
    }

    /// Whatever is heard, and whoever it seems to be: at some point the microphone goes off.
    @Test func nothingKeepsItOpenForEver() {
        func state(_ quiet: Double, running: Bool = false, question: Bool = false) -> KeepListening.State {
            var s = KeepListening.State(now: 1_000, lastWord: 999.9, userSpeaking: true, replyActive: true, hasRunningTask: running, hasScreenQuestion: question, runningLimit: KeepListening.runningSeconds); s.lastMeant = 1_000 - quiet; return s
        }
        #expect(KeepListening.action(for: state(179)) == .stay); #expect(KeepListening.action(for: state(180)) == .end); #expect(KeepListening.action(for: state(180, question: true)) == .rest)
        #expect(KeepListening.action(for: state(599, running: true)) == .stay); #expect(KeepListening.action(for: state(600, running: true)) == .rest)
        // The longest choice in the settings still counts in full.
        #expect(KeepListening.longest >= Double(KeepListening.choices.max()!) + KeepListening.grace)
    }
    /// They are in a call in another app: what they say after a task is for somebody there.
    @Test func inACallElsewhereItClosesSoon() {
        func state(_ quiet: Double, given: Bool = true, asked: Bool = false, running: Bool = true) -> KeepListening.State {
            var s = KeepListening.State(now: 100, lastWord: 100 - quiet, hasRunningTask: running, lastAskedQuestion: asked, runningLimit: KeepListening.runningSeconds); s.elsewhere = true; s.justGiven = given; return s
        }
        #expect(KeepListening.action(for: state(1.9)) == .stay); #expect(KeepListening.action(for: state(2)) == .rest); #expect(KeepListening.action(for: state(2, running: false)) == .end)
        #expect(KeepListening.action(for: state(9, given: false)) == .stay); #expect(KeepListening.action(for: state(10, given: false)) == .rest)
        #expect(KeepListening.action(for: state(29, asked: true, running: false)) == .stay); #expect(KeepListening.action(for: state(30, asked: true, running: false)) == .end)
    }
}
