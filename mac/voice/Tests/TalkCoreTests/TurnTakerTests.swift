import Foundation

import Testing
@testable import TalkCore

/// Runs a TurnTaker on a made-up conversation: spans of voice, and what the ears would have understood by then.
private struct Room {
    var turns = TurnTaker(), t = 0.0, log: [TurnTaker.Action] = [], words = ""

    mutating func talk(_ seconds: Double, _ text: String) { words = text; run(seconds, voice: true) }
    mutating func quiet(_ seconds: Double) { run(seconds, voice: false) }
    private mutating func run(_ seconds: Double, voice: Bool) {
        for _ in 0..<Int((seconds / 0.02).rounded()) {
            t += 0.02
            for a in turns.frame(voice: voice, at: t) { log.append(a); if a == .check { log += turns.heard(words, at: t) } }
        }
    }
    func has(_ a: TurnTaker.Action) -> Bool { log.contains(a) }
    var said: [String] { log.compactMap { if case .commit(let s) = $0 { s } else { nil } } }
}

@Suite struct TurnTakerTests {
    @Test func answersSoonAfterAQuestion() {
        var r = Room(); r.talk(1.5, "What is the capital of Canada?"); r.quiet(0.3)
        #expect(r.has(.prepare("What is the capital of Canada?"))); #expect(r.said.isEmpty)
        r.quiet(0.4); #expect(r.said == ["What is the capital of Canada?"])
    }

    /// Whoever talks on and on without a gap is read in between, and when the time is up, that is what they said.
    @Test func neverPausing() {
        var r = Room(); r.talk(65, "So this is a very long story"); #expect(r.log.count { $0 == .check } == 3); #expect(r.said.isEmpty); #expect(r.turns.userIsSpeaking)
        #expect(r.turns.cut("So this is a very long story and it goes on") == [.commit("So this is a very long story and it goes on")])
        #expect(!r.turns.userIsTalking); #expect(r.turns.cut("and on") == [])
        var q = Room(); q.talk(1, ""); #expect(q.turns.cut("") == []); #expect(q.turns.userIsTalking)
        // Nobody is read for nothing.
        var s = Room(); s.talk(15, "Look up the weather in Oslo"); #expect(!s.has(.check))
    }

    /// Keys next to the microphone: nothing that is waiting to be said may wait for them.
    @Test func typingIsNobodySpeaking() {
        var r = Room(); r.talk(1, "Show me the page."); r.quiet(1); let spoken = r.turns.lastSyllable
        for _ in 0..<20 { r.talk(0.04, ""); r.quiet(0.2) }
        #expect(!r.turns.userIsTalking); #expect(r.turns.lastSyllable == spoken)
        // Hard ones are as long as a syllable, and look like somebody who has started to talk until the ears have looked.
        r.talk(0.12, ""); #expect(r.turns.userIsSpeaking)
        for _ in 0..<20 { r.quiet(0.24); r.talk(0.06, "") }
        #expect(r.turns.userIsTalking); #expect(!r.turns.userIsSpeaking); #expect(r.t - r.turns.lastSyllable > 1)
        // However long they are.
        for _ in 0..<5 { r.talk(0.12, ""); r.quiet(0.24) }
        #expect(r.t - r.turns.lastSyllable > 1)
        // Words in the middle of that count as ever.
        r.talk(1, "Wait."); #expect(r.t - r.turns.lastSyllable < 0.1); r.quiet(0.3); #expect(r.turns.userIsSpeaking)
        r.quiet(1); #expect(r.said == ["Show me the page.", "Wait."])
    }

    @Test func waitsForSomeoneStillThinking() {
        var r = Room(); r.talk(1.5, "I was thinking about going to."); r.quiet(1.4)
        #expect(r.said.isEmpty)
        r.talk(1, "I was thinking about going to Italy."); r.quiet(1)
        #expect(r.said == ["I was thinking about going to Italy."]); #expect(r.has(.prepare("I was thinking about going to Italy.")))
        // Alone, nobody works on half a sentence, and what is being worked on isn't dropped for a breath.
        #expect(!r.has(.prepare("I was thinking about going to."))); #expect(!r.has(.abandon))
        var g = Room(); g.turns.crowd = true; g.talk(1.5, "I like it."); g.quiet(0.4); g.talk(1, "I like it a lot."); #expect(g.has(.abandon))
    }

    /// Nothing is lost if they go on after "open YouTube", so it needn't wait for long. Closing something can't be undone.
    @Test func waitsLessForAWholeRequest() {
        func waits(_ s: String, crowd: Bool = false) -> Double { TurnTaker.patience(s, crowd: crowd) }
        #expect(waits("Open YouTube.") == 0.35); #expect(waits("Go to my mail") == 0.35); #expect(waits("Pause the music.") == 0.35)
        #expect(waits("Look up the train prices to Lyon.") == 0.65); #expect(waits("Look up the train prices to Lyon") == 0.9); #expect(waits("Look up the train prices to") == 1.7)
        #expect(waits("Play the song") == 0.6); #expect(waits("Write an email to Anna saying") == 1.7); #expect(waits("Look up the opening hours") == 1.3); #expect(waits("Look up the opening hours.") == 0.8); #expect(waits("Look for running shoes.") == 0.8)
        for s in ["Close all my tabs.", "Quit Spotify.", "Delete this mail.", "Send it to Anna.", "Buy the second one.", "Get me two tickets for the concert.", "Write Anna that I can't come.", "Click the submit button.", "Put this mail in the trash.", "Turn off the Mac."] { #expect(waits(s) >= 0.8, "\(s)") }
        #expect(waits("Open YouTube.", crowd: true) == 0.8); #expect(waits("Pause the music.", crowd: true) == 0.8); #expect(waits("Open the") == 1.7); #expect(waits("Open YouTube,") == 1.7)
    }
    /// The first reading comes so soon that it may lack the end of the last word. Nothing is decided before the second one is there.
    @Test func readsAgainBeforeItActs() {
        var t = TurnTaker(), checks: [Double] = [], log: [TurnTaker.Action] = []
        func run(_ from: Double, _ to: Double, _ voice: Bool) { for i in Int((from * 50).rounded())..<Int((to * 50).rounded()) { let now = Double(i + 1) * 0.02; for a in t.frame(voice: voice, at: now) { log.append(a); if a == .check { checks.append(now) } } } }
        run(0, 1, true); run(1, 1.2, false); #expect(checks.count == 1); log += t.heard("Open you", at: 1.2, upTo: checks[0])
        run(1.2, 1.8, false); #expect(checks.count == 2); #expect(!log.contains { if case .commit = $0 { true } else { false } })
        log += t.heard("Open YouTube.", at: 1.8, upTo: checks[1]); run(1.8, 1.84, false)
        #expect(log.contains(.commit("Open YouTube."))); #expect(!log.contains(.commit("Open you")))
        // Also if somebody else turns out to be there in between.
        t = TurnTaker(); checks = []; log = []; run(0, 1, true); run(1, 1.16, false); #expect(checks.count == 1); t.crowd = true; run(1.16, 1.4, false); #expect(checks.count == 2)
    }
    /// Two readings of the same words: one may have lost the full stop, and that makes no new request.
    @Test func keepsTheFullStop() {
        var r = Room(); r.talk(1, "Look up the train prices to Lyon."); r.quiet(0.2); r.words = "Look up the train prices to Lyon"; r.quiet(0.6)
        #expect(r.said == ["Look up the train prices to Lyon."]); #expect(r.log.count { if case .prepare = $0 { true } else { false } } == 1)
    }

    @Test func countsTheWaitFromWhenTheVoiceReallyStopped() {
        // In a noisy room that is only known a third of a second later.
        var t = TurnTaker(), said: Double?
        for i in 1...200 {
            let now = Double(i) * 0.02
            for a in t.frame(voice: now <= 2.3, at: now, since: now > 2.3 ? 2 : nil) {
                if a == .check { _ = t.heard("What is the capital of Canada?", at: now) }
                if case .commit = a { said = now }
            }
        }
        #expect(said != nil && abs(said! - 2.65) < 0.05)
    }

    /// The Mac is busy: the words since the last pause come back late.
    @Test func neverAnswersOldWords() {
        var t = TurnTaker(), log: [TurnTaker.Action] = [], asked: [Double] = []
        func run(_ from: Double, _ to: Double, _ voice: Bool) { for i in Int((from * 50).rounded())..<Int((to * 50).rounded()) { let now = Double(i + 1) * 0.02; for a in t.frame(voice: voice, at: now) { log.append(a); if a == .check { asked.append(now) } } } }
        run(0, 3, true); run(3, 3.4, false); log += t.heard("The first half of it.", at: 3.4, upTo: asked[0])
        run(3.4, 8, true); run(8, 11, false)
        #expect(asked.count == 4); #expect(!log.contains { if case .commit = $0 { true } else { $0 == .dismissed } })
        // An answer to the first question that comes in late doesn't count either.
        log += t.heard("The first half of it.", at: 11, upTo: asked[0]); run(11, 11.1, false); #expect(!log.contains { if case .commit = $0 { true } else { false } })
        log += t.heard("The first half of it and the second.", at: 11.1, upTo: asked[3]); run(11.1, 11.2, false)
        #expect(log.last == .commit("The first half of it and the second."))
    }

    @Test func inAGroupItSpeaksThroughTheOthersTalk() {
        var r = Room(); r.turns.crowd = true
        r.talk(2, "And then we went to the lake and"); r.turns.agentSpeaking = true; r.talk(2, "And then we went to the lake and swam all day long."); #expect(!r.has(.interrupt))
        r.quiet(1); #expect(r.has(.aside("And then we went to the lake and swam all day long."))); #expect(r.said.isEmpty)
        // Whoever starts talking after that stops it, but not with a word or two.
        r.talk(0.6, "The lake?"); #expect(!r.has(.interrupt)); r.quiet(1); r.talk(0.8, "No, tell me about Rome"); #expect(r.has(.interrupt))
    }

    @Test func inAGroupStopAlwaysWorks() {
        var r = Room(); r.turns.crowd = true
        r.talk(2, "And then we went to the lake"); r.turns.agentSpeaking = true; r.talk(1, "And then we went to the lake. Stop."); #expect(r.has(.interrupt))
        #expect(StopWord.ends("It's in the kitchen. Stop!")); #expect(!StopWord.ends("Don't stop me now.")); #expect(!StopWord.ends(""))
    }

    @Test func inAGroupTheTalkIsAnsweredOnceTheAgentIsDone() {
        var r = Room(); r.turns.crowd = true
        r.talk(1, "What about"); r.turns.agentSpeaking = true; r.talk(1, "What about tomorrow?"); r.turns.agentSpeaking = false; r.quiet(1); #expect(r.said == ["What about tomorrow?"])
    }

    @Test func waitsWhenTheSentenceDoesntSoundFinished() {
        var r = Room(); r.talk(2, "The king has fled in disgrace and your friends"); r.quiet(1.1); #expect(r.said.isEmpty)
        r.quiet(0.3); #expect(r.said.count == 1)
    }

    @Test func carriesOnThroughMmHm() {
        for word in ["", "Yeah.", "Right, okay.", "Mm-hm."] {
            var r = Room(); r.turns.agentSpeaking = true; r.talk(0.5, word); r.quiet(0.6)
            #expect(r.has(.began) && r.has(.dismissed) && !r.has(.interrupt), "\(word)")
        }
    }

    @Test func stopsForRealWords() {
        var r = Room(); r.turns.agentSpeaking = true; r.talk(0.4, "Wait")
        #expect(r.has(.interrupt)); #expect(r.t < 0.41)
        r.talk(1.5, "Wait, what is 2+2?"); r.quiet(1); #expect(r.said == ["Wait, what is 2+2?"])
    }

    @Test func stopsWhenYeahTurnsIntoMore() {
        var r = Room(); r.turns.agentSpeaking = true; r.talk(0.5, "Yeah"); #expect(!r.has(.interrupt))
        r.talk(0.5, "Yeah but what about"); #expect(r.has(.interrupt))
    }

    @Test func looksTwiceAtHalfAWord() {
        var r = Room(); r.turns.agentSpeaking = true
        r.talk(0.5, "Right, but"); #expect(!r.has(.interrupt)); r.talk(0.4, "Right, okay."); r.quiet(1); #expect(!r.has(.interrupt)); #expect(r.has(.dismissed))
        var s = Room(); s.turns.agentSpeaking = true; s.talk(0.5, "Right, but"); s.talk(0.4, "Right, but why"); #expect(s.has(.interrupt))
        var e = Room(); e.turns.agentSpeaking = true; e.talk(0.5, "Yeah, but"); e.quiet(0.3); #expect(e.has(.interrupt))
        var w = Room(); w.turns.agentSpeaking = true; w.talk(0.4, "Okay, stop"); #expect(w.has(.interrupt))
    }

    @Test func stopsForOneShortWord() {
        var r = Room(); r.turns.agentSpeaking = true; r.talk(0.2, "Stop."); r.quiet(0.25); #expect(r.has(.interrupt))
    }

    @Test func ignoresClicks() {
        var r = Room(); r.talk(0.04, ""); r.quiet(0.5); #expect(r.log.isEmpty)
    }

    @Test func forgetsNoise() {
        var r = Room(); r.talk(0.3, ""); r.quiet(1); #expect(r.has(.dismissed) && r.said.isEmpty && !r.turns.userIsTalking)
    }
}

@Suite struct WordsTests {
    @Test func backchannels() {
        for s in ["Mm-hm.", "M M.", "MMM.", "Yeah, yeah.", "Oh, I see.", "Got it.", "Okay.", "Uh-huh"] { #expect(Backchannel.matches(s), "\(s)") }
        for s in ["Stop.", "Yeah but why", "What?", "No.", "Okay, tell me about Rome", "Wait"] { #expect(!Backchannel.matches(s), "\(s)") }
    }

    @Test func theirOwnWords() {
        #expect(SpokenText.contains("The second one, and open YouTube.", "the second one")); #expect(SpokenText.contains("Sam Bell.", "Sam Bell")); #expect(!SpokenText.contains("The second one, and open YouTube.", "Sam Bell"))
        #expect(!SpokenText.contains("The second one.", "")); #expect(!SpokenText.contains("Six.", "six people")); #expect(!SpokenText.contains("the one from work", "the work"))
        #expect(SpokenText.followed("Text Sam hello", "the second one") == "Text Sam hello. The second one"); #expect(SpokenText.followed("Text Sam hello.", "Sam Bell.") == "Text Sam hello. Sam Bell.")
    }

    @Test func echo() {
        let spoken = "The sky looks blue because air scatters blue light more than red light."
        #expect(Echo.matches("air scatters blue light", spoken: spoken)); #expect(Echo.matches("because air scatter blue light more", spoken: spoken))
        #expect(!Echo.matches("wait what about sunsets", spoken: spoken)); #expect(!Echo.matches("blue", spoken: spoken))
        // An answer sounds like the question. A longer piece of it is the echo all the same.
        let asks = "Do you want the morning train or the evening train to Marseille?"
        #expect(!Echo.isOwn("the evening train", spoken: asks, asking: true)); #expect(Echo.isOwn("the evening train", spoken: asks, asking: false))
        #expect(Echo.isOwn("or the evening train to Marseille", spoken: asks, asking: true))
        #expect(!Echo.isOwn("Stop it.", spoken: "I can't hold it, I can only stop it.", asking: false))
        // A piece of its own question is no answer to it. A name it has just said is.
        let which = "There are two people called Sam: Sam Baker and Sam Bell. Which one should I write to?"
        for t in ["should I write", "Which one", "one should I"] { #expect(Echo.isOwn(t, spoken: which, asking: true), "\(t)") }
        for t in ["Sam Bell", "Sam Baker", "Sam Bell.", "the second one", "should you", "Bell"] { #expect(!Echo.isOwn(t, spoken: which, asking: true), "\(t)") }
        // A word that also asks doesn't make an echo of one of the things they can choose.
        for (asks, choices) in [("Should I empty the recycling bin or the trash can?", ["The trash can.", "trash can", "the recycling bin"]), ("Is it on the to do list or the shopping list?", ["The to do list.", "to do"]),
                                ("Is the book about World War I or World War II?", ["World War I."]), ("Do you mean The Who or Doctor Who?", ["The Who.", "Doctor Who."]), ("Did you mean “What You Know” or “Do I Care”?", ["What you know.", "Do I care."]),
                                ("Which one, the new one or the one you saved?", ["one you saved"]), ("Can I put it next to the tin can, or on the shelf?", ["the tin can"]),
                                ("Which Sam, the one from work or the neighbour?", ["The one from work.", "The one from work, please.", "the neighbour", "Yes, the one from work", "from work"]), ("There are two: the early train at nine, and a late one. Which one should I book?", ["the early train at nine", "a late one"])] {
            for t in choices { #expect(!Echo.isOwn(t, spoken: asks, asking: true), "\(t)") }
        }
        for (asks, own) in [("Should I empty the recycling bin or the trash can?", ["Should I", "should I empty", "I empty"]), ("Which one can I delete?", ["can I delete", "which one can", "one can I"]), ("Do you mean The Who or Doctor Who?", ["do you", "do you mean", "you mean the", "mean the"]),
                            ("What should I do next?", ["What should", "I do next", "do next"]), ("Can you say which day you want?", ["can you", "which day", "day you want", "you want"]), ("Did you mean “What You Know” or “Do I Care”?", ["did you mean", "you mean"]), ("How many do you need?", ["how many", "many do you"]),
                            ("Which Sam, the one from work or the neighbour?", ["the one from work or", "from work or the", "which Sam", "work or the neighbour"]), ("The harbour hotel has a room, the other one is full. Shall I book it?", ["the harbour hotel has a", "the other one is full", "shall I book it"])] {
            for t in own { #expect(Echo.isOwn(t, spoken: asks, asking: true), "\(t)") }
        }
    }

    @Test func theEndOfItsOwnQuestion() {
        for (asks, own) in [("Two trains fit. Which one should I book for you?", ["for you", "book for you", "I book for you"]), ("What can I do to help you?", ["help you", "to help you"])] { for t in own { #expect(Echo.isOwn(t, spoken: asks, asking: true), "\(t)") } }
        // There it is one of the things they can choose, or a part of one.
        for (asks, choices) in [("Is the parcel for Sam or for you?", ["For you.", "for Sam"]), ("Which one, the new one or the one you saved?", ["one you saved", "the one you saved"]), ("There's a room for you and one for Sam. Which one should I book?", ["for you", "for Sam"])] { for t in choices { #expect(!Echo.isOwn(t, spoken: asks, asking: true), "\(t)") } }
    }

    @Test func aLongPieceIsCutBetweenTwoWords() {
        // Words of 0.4 s with gaps of 0.12 s, in a room that isn't silent.
        func speech(_ seconds: Double) -> [Float] { (0..<Int(seconds * 16_000)).map { i in let t = Double(i) / 16_000, speaks = t.truncatingRemainder(dividingBy: 0.52) < 0.4; return Float(sin(t * 1_400)) * (speaks ? 0.2 : 0.004) } }
        for s in [20.2, 20.3, 17.1] {
            let sound = speech(s), cut = QuietSpot.last(in: sound), at = (Double(cut) / 16_000).truncatingRemainder(dividingBy: 0.52)
            #expect(cut < sound.count && cut > sound.count - 82_000, "\(s)"); #expect(at > 0.4, "\(s): \(at)")
        }
        // They have stopped speaking: then all of it is read.
        let over = speech(18) + (0..<4_800).map { _ in Float(0.003) }; #expect(QuietSpot.last(in: over) == over.count)
        #expect(QuietSpot.last(in: []) == 0); #expect(QuietSpot.last(in: [Float](repeating: 0, count: 90_000)) == 90_000)
    }

    @Test func stopWords() { #expect(StopWord.matches("Stop.")); #expect(StopWord.matches("Hold on")); #expect(!StopWord.matches("Stop, what is 2+2?")) }

    private func pieces(_ chunks: [String]) -> [String] { var c = SpokenText(); var out = chunks.flatMap { c.add($0) }; if let l = c.finish() { out.append(l) }; return out }

    @Test func cutsSentences() {
        #expect(pieces(["Hi the", "re. How are", " you? Fine", "."]) == ["Hi there.", "How are you?", "Fine."])
        #expect(pieces(["It's 3.5 miles to Dr. Smith. He opens at 9 a.m. on weekdays. Go!"]) == ["It's 3.5 miles to Dr. Smith.", "He opens at 9 a.m. on weekdays.", "Go!"])
        #expect(pieces(["It's noon there, at 12 p.m. That's three hours earlier."]) == ["It's noon there, at 12 p.m.", "That's three hours earlier."])
    }

    @Test func startsEarlyAtAPause() {
        #expect(pieces(["When light from the sun hits the air above us, it scatters."]) == ["When light from the sun hits the air above us,", "it scatters."])
    }

    @Test func removesMarkdown() {
        #expect(SpokenText.clean("**Sure!** See [this](https://x.y) 🙂") == "Sure! See this"); #expect(SpokenText.clean("- *Eggs*") == "Eggs"); #expect(SpokenText.clean("—") == "")
    }
}

@Suite struct HaikuTests {
    @Test func readsTheStream() {
        #expect(Haiku.read(#"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hi"}}"#) == .text("Hi"))
        #expect(Haiku.read(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"x"}}"#) == .other)
        #expect(Haiku.read(#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":1}}"#) == .stopped("refusal"))
        #expect(Haiku.read(#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#) == .error("overloaded_error", "Overloaded"))
        #expect(Haiku.read("event: ping") == .other)
    }

    @Test func asksOnlyHaiku() throws {
        let j = try #require(try JSONSerialization.jsonObject(with: Haiku.body(system: "s", messages: [.init(role: "user", content: "q")])) as? [String: Any])
        #expect(j["model"] as? String == "claude-haiku-5-5"); #expect(j["stream"] as? Bool == true); #expect(j["temperature"] == nil)
        #expect((j["output_config"] as? [String: String]) == ["effort": "low"]); #expect(j["thinking"] == nil)
        let q = try #require(try JSONSerialization.jsonObject(with: Haiku.body(fixed: "f", system: "s", messages: [], thinks: false)) as? [String: Any]); #expect(q["thinking"] as? [String: String] == ["type": "disabled"])
        // What is the same every time comes first, and is kept.
        let blocks = try #require(q["system"] as? [[String: Any]]); #expect(blocks.map { $0["text"] as? String } == ["f", "s"]); #expect(blocks[0]["cache_control"] != nil); #expect(blocks[1]["cache_control"] == nil)
    }

    private typealias Parts = [(Double, Haiku.Part)]
    private func answer(_ parts: Parts, ends: Double, _ error: Haiku.Failure? = nil) -> AsyncThrowingStream<Haiku.Part, Error> {
        AsyncThrowingStream { out in
            let t = Task { var at = 0.0
                for (when, p) in parts { try? await Task.sleep(for: .seconds(when - at)); at = when; out.yield(p) }
                try? await Task.sleep(for: .seconds(ends - at)); if let error { out.finish(throwing: error) } else { out.finish() } }
            out.onTermination = { _ in t.cancel() }
        }
    }
    private func sooner(_ quick: AsyncThrowingStream<Haiku.Part, Error>, _ careful: AsyncThrowingStream<Haiku.Part, Error>, _ pieces: Int = 1) async throws -> [Haiku.Part] {
        var all: [Haiku.Part] = []; for try await p in Haiku.sooner(quick, careful, using: "use_mac", pieces: pieces) { all.append(p) }; return all
    }
    /// The answer without thinking counts only if it does nothing but hand over a task.
    @Test func takesTheQuickAnswerOnlyForATask() async throws {
        let q: Parts = [(0.02, .begins("use_mac")), (0.04, .use("use_mac", input: "q"))], c: Parts = [(0.2, .begins("use_mac")), (0.22, .use("use_mac", input: "c"))]
        let quick: [Haiku.Part] = q.map(\.1), careful: [Haiku.Part] = c.map(\.1)
        #expect(try await sooner(answer(q, ends: 0.06), answer(c, ends: 0.24)) == quick)
        // It asks back, says something first, uses something else, fails, or has left out half of it.
        #expect(try await sooner(answer([(0.02, .text("Which one?"))], ends: 0.04), answer(c, ends: 0.24)) == careful)
        #expect(try await sooner(answer([(0.02, .text("I'll do that.")), (0.03, .begins("use_mac")), (0.04, .use("use_mac", input: "q"))], ends: 0.05), answer(c, ends: 0.24)) == careful)
        #expect(try await sooner(answer([(0.02, .begins("stop_task")), (0.03, .use("stop_task", input: ""))], ends: 0.05), answer(c, ends: 0.24)) == careful)
        #expect(try await sooner(answer([], ends: 0.02, .tooBusy), answer(c, ends: 0.24)) == careful)
        #expect(try await sooner(answer(q, ends: 0.06), answer(c, ends: 0.24), 2) == careful)
        #expect(try await sooner(answer(q + [(0.05, .begins("use_mac")), (0.06, .use("use_mac", input: "2"))], ends: 0.08), answer(c, ends: 0.24), 2) == quick + [.begins("use_mac"), .use("use_mac", input: "2")])
        // Once it counts, only its tasks do.
        #expect(try await sooner(answer(q + [(0.05, .text("Done.")), (0.06, .begins("stop_task")), (0.07, .use("stop_task", input: ""))], ends: 0.08), answer(c, ends: 0.24)) == quick)
        // The careful one is there first, or is the only one.
        #expect(try await sooner(answer([(0.3, .begins("use_mac")), (0.32, .use("use_mac", input: "q"))], ends: 0.34), answer(c, ends: 0.24)) == careful)
        #expect(try await sooner(answer(q, ends: 0.06), answer([], ends: 0.01, .tooBusy)) == quick)
        await #expect(throws: Haiku.Failure.tooBusy) { try await sooner(answer([(0.02, .text("Which one?"))], ends: 0.04), answer([], ends: 0.01, .tooBusy)) }
    }
}

@Suite struct VoiceActivityTests {
    @Test func hearsVoiceOverABackground() {
        var v = VoiceActivity(); let hum = (0..<320).map { 0.004 * sin(Float($0) * .pi / 8) }, loud = (0..<320).map { 0.05 * sin(Float($0) * .pi / 8) }
        for _ in 0..<150 { let on = v.isVoice(hum[...]); #expect(!on) }
        let onVoice = v.isVoice(loud[...]), onHum = v.isVoice(hum[...]); #expect(onVoice); #expect(!onHum)
    }
}

@Suite struct RoomNoise {
    /// Noise like a fan, the same every run.
    struct Fan { var g = SystemSeed(), last: Float = 0
        mutating func frame(_ level: Float) -> [Float] { (0..<320).map { _ in last = 0.6 * last + Float.random(in: -1...1, using: &g); return level * last } }
    }
    struct SystemSeed: RandomNumberGenerator { var x: UInt64 = 42; mutating func next() -> UInt64 { x = x &* 6364136223846793005 &+ 1442695040888963407; return x ^ (x >> 29) } }
    static func voice(_ level: Float) -> [Float] { (0..<320).map { level * sin(Float($0) * .pi / 16) } }

    /// Right after the microphone opens, with a moment of nothing first.
    @Test func aFanIsNotAVoice() {
        var v = VoiceActivity(), fan = Fan(), voiced = 0
        for i in 0..<250 { voiced += v.isVoice((i < 12 ? [Float](repeating: 0, count: 320) : fan.frame(0.014))[...]) ? 1 : 0 }
        #expect(voiced <= 2)
        let on = v.isVoice(Self.voice(0.12)[...]); #expect(on)
    }

    /// The agent tells a long story and nobody says a word for two minutes.
    @Test func aFanIsStillNotAVoiceMinutesLater() {
        var v = VoiceActivity(), fan = Fan(), voiced = 0
        for _ in 0..<50 { _ = v.isVoice(fan.frame(0.008)[...]) }
        for _ in 0..<75 { let on = v.isVoice(zip(Self.voice(0.1), fan.frame(0.008)).map { $0 + $1 }[...]); #expect(on) }
        for _ in 0..<6_000 { voiced += v.isVoice(fan.frame(0.008)[...]) ? 1 : 0 }
        #expect(voiced <= 60)
    }

    /// A video cuts in while a result is told: that is no interruption, and whoever speaks up after it still is one.
    @Test func aVideoDoesNotCutItOffButAPersonDoes() {
        var t = TurnTaker(); t.crowd = true; t.agentSpeaking = true; var at = 0.0
        func talk(_ seconds: Double) { for _ in 0..<Int(seconds / 0.02) { at += 0.02; _ = t.frame(voice: true, at: at) } }
        talk(0.6); #expect(t.heard("the old town was built", at: at) == [.interrupt])
        t.goesOn(); #expect(t.agentSpeaking)
        talk(0.4); #expect(t.heard("the old town was built on the hill no wait", at: at) == [.interrupt])
    }
}
