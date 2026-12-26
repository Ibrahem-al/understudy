import Foundation

/// Decides who has the floor. It gets one voice / no voice reading every 20 ms plus the words heard so far, and says what to do.
/// It never looks at a clock itself, so every rule can be tested.
public struct TurnTaker {
    public enum Action: Equatable {
        /// The person started making sound: lower the agent's voice, or hold a reply that hasn't started.
        case began
        /// Get the words heard so far, now.
        case check
        /// It was a "mm-hm", an echo or a noise: carry on as before.
        case dismissed
        /// The person is really saying something: stop talking.
        case interrupt
        /// The person may be done: start working on a reply, but don't say it yet.
        case prepare(String)
        /// They went on after all: drop the prepared reply.
        case abandon
        /// They are done: this is what they said.
        case commit(String)
        /// They are done, but they were only talking on while the agent said something: nothing to answer.
        case aside(String)
    }

    /// Whether the agent can be heard right now.
    public var agentSpeaking = false { didSet { if agentSpeaking, !oldValue, crowd, began != nil { over = true } } }
    /// There are several people. Then somebody is often talking when the agent starts, and that doesn't stop it. What stops it is somebody
    /// who starts talking after that.
    public var crowd = false
    /// Somebody was already talking when the agent started.
    private var over = false

    private var began: Double?, lastVoice = 0.0, voiced = 0.0, recent = 0
    private var announced = false, nextCheck = 0.0, askedAfterSilence = false, askedEarly = false, askedAgain = false, sure = 0.0
    private var text = "", prepared: String?, readTo = 0.0, longCheck = 0.0
    private static let unread = 20.0

    public init() {}

    public var userIsTalking: Bool { began != nil }
    /// The same, but not once the ears have looked and found no words: keys, clicks and rustling next to the microphone can go on for minutes, and nothing may wait for them.
    public var userIsSpeaking: Bool { began != nil && (readTo == 0 || !text.isEmpty) }
    /// They have just stopped, and that may have been all.
    public var isPausing: Bool { askedAfterSilence && !askedAgain && !agentSpeaking }
    /// When there was last a sound as long as a syllable. Most key presses are over sooner, and the others are taken back once the ears have found no words in them.
    public private(set) var lastSyllable = -60.0
    private var spokeAt = -60.0

    /// `since`: when somebody was last heard, if that is only known now, some time later.
    public mutating func frame(voice: Bool, at t: Double, since: Double? = nil) -> [Action] {
        // Four of the last five readings, so a key press or a click isn't taken for a voice.
        recent = ((recent << 1) | (voice ? 1 : 0)) & 0b11111
        if recent.nonzeroBitCount >= 4 { lastSyllable = t }
        guard began != nil || recent.nonzeroBitCount >= 4 else { return [] }
        var out: [Action] = []
        if began == nil { began = t; voiced = 0.08; lastVoice = t; askedAfterSilence = false; nextCheck = 0 }
        if !announced { announced = true; out.append(.began) }
        if voice {
            voiced += 0.02
            // Two readings in a row, so one crackle in a pause doesn't restart the wait.
            if recent & 0b10 != 0 {
                lastVoice = t; askedAfterSilence = false; askedAgain = false
                // With one person, what is being worked on goes on: it may only have been a breath or a key, and it can't act before they are done. New words replace it.
                if crowd, prepared != nil { prepared = nil; out.append(.abandon) }
            }
            if agentSpeaking, voiced >= 0.3, t >= nextCheck { nextCheck = t + 0.25; out.append(.check) }
            // Somebody who talks on and on without the shortest gap. The ears keep the sound for two minutes only, so it has to be read in between.
            else if !agentSpeaking, t - max(began!, readTo, longCheck) >= Self.unread { longCheck = t; out.append(.check) }
            return out
        }
        // How far the words we have go is compared with the last sound itself, not with what it's taken for later.
        let sound = lastVoice
        if let since { lastVoice = min(lastVoice, since) }
        let silence = t - lastVoice
        if silence >= (crowd || agentSpeaking ? 0.2 : 0.1), !askedAfterSilence { askedAfterSilence = true; askedEarly = silence < 0.2; out.append(.check) }
        // That was so soon that the very last sound may have been cut off, so it reads once more before anything is done. What is being worked on goes on if the words are the same.
        else if askedEarly, !askedAgain, silence >= 0.24 { askedAgain = true; sure = t; out.append(.check) }
        // The words since the last pause aren't back yet: neither answer the older ones nor drop anything.
        guard readTo >= max(min(sound, lastVoice), sure) else { return out }
        if agentSpeaking && !over || text.isEmpty {
            // Nothing worth stopping for was said.
            if silence >= (agentSpeaking ? 0.45 : 0.9) { if text.isEmpty { lastSyllable = spokeAt }; reset(); out.append(.dismissed) }
        } else if silence >= Self.patience(text, crowd: crowd) {
            let said = text, aside = agentSpeaking; reset(); out.append(!aside ? .commit(said) : Backchannel.matches(said) ? .dismissed : .aside(said))
        }
        return out
    }

    /// All the words of this turn up to the moment `upTo`, which is when they were asked for. (Reading them takes a while.)
    public mutating func heard(_ words: String, at t: Double, upTo: Double? = nil) -> [Action] {
        guard began != nil else { return [] }
        readTo = upTo ?? t
        // Of two readings of the same words, one may have lost the full stop.
        if !Self.same(text, words) || text.last.map({ !".!?".contains($0) }) ?? true { text = words }
        if !words.isEmpty { spokeAt = lastSyllable } else if lastSyllable <= readTo { lastSyllable = spokeAt }
        if agentSpeaking {
            guard !words.isEmpty, !Backchannel.matches(words) else { return [] }
            // Half of "right, okay" can read as "right, but". While that word is still being said, the next reading decides.
            let all = SpokenText.words(words)
            if t - lastVoice < 0.1, all.count > 1, !StopWord.ends(words), Backchannel.matches(all.dropLast().joined(separator: " ")) { return [] }
            // Among several people one stray word isn't meant for the agent.
            if !StopWord.ends(words), over || crowd && SpokenText.words(words).count < 3 && !(Addressed.called(words) == true && Goodbye.matches(words)) { return [] }
            agentSpeaking = false; over = false
            return [.interrupt]
        }
        // Alone, somebody who stops in the middle of "open the" isn't done, so there is nothing to work on yet.
        if askedAfterSilence, !words.isEmpty, prepared.map({ !Self.same($0, words) }) ?? true, crowd || !Self.isOpen(words) { prepared = words; return [.prepare(words)] }
        return []
    }
    /// The same words. The marks between them come and go while somebody is still speaking.
    public static func same(_ a: String, _ b: String) -> Bool { a == b || SpokenText.words(a) == SpokenText.words(b) }

    /// That interruption wasn't one: only others in the room are talking, or a video. The agent goes on, and the next words are looked at again.
    public mutating func goesOn() { agentSpeaking = true; over = false }

    /// The time is up while they are still speaking: what has been said so far is what they said.
    public mutating func cut(_ words: String) -> [Action] {
        guard began != nil, !words.isEmpty else { return [] }
        reset(); return [.commit(words)]
    }

    public mutating func reset() {
        began = nil; announced = false; text = ""; prepared = nil; voiced = 0; recent = 0; askedAfterSilence = false; over = false; readTo = 0; askedAgain = false; sure = 0; longCheck = 0
    }

    /// How long to wait in silence before answering. Someone who stops at "I want to go to" is still thinking.
    /// A whole request needs less: nothing is lost if they go on, because the rest then changes or replaces it. What closes something keeps the longer wait. So does everything among several people.
    static func patience(_ text: String, crowd: Bool = false) -> Double {
        let words = SpokenText.words(text)
        guard let last = words.last else { return 0.9 }
        let open = unfinished.contains(last), ended = text.last.map { ".!?".contains($0) } ?? false
        if !crowd, !open, !",…-".contains(text.last!), !lasts(text) {
            // "Play the song …" may go on with its name.
            if let w = QuickWords.wish(text) { if !w.closes { return w.bare || words.contains("play") ? 0.6 : 0.35 } }
            // Understudy can get ready meanwhile, so these few tenths cost nothing.
            else if let p = PlainTask(text) { if p.opens { return 0.35 }; if p.isWhole { return ended ? 0.65 : 0.9 } }
            // The answer isn't there any sooner anyway.
            else if words.count > 2, Understudy.isForHaiku(text), !PlainTask.ofSomething.contains(last) { return ended ? 0.65 : 0.9 }
        }
        switch text.last {
        case "?": return open ? 1.2 : 0.65
        case ".", "!": return open ? 1.7 : 0.8
        case ",", "…", "-": return 1.7
        // The speech recognition leaves the mark off when the sentence doesn't sound finished.
        default: return open ? 1.7 : words.count <= 2 ? 0.8 : 1.3
        }
    }

    /// What can't be undone, or gets to other people.
    private static func lasts(_ text: String) -> Bool {
        text.lowercased().firstMatch(of: #/\b(close|quit|delete|remove|erase|send|reply|forward|message|tell (?!me\b)|write|post|publish|submit|share|buy|order|book|reserve|pay|check ?out|tickets?|stop|cancel|clear|empty|trash|install|uninstall|subscribe|unsubscribe|sign up|(log|sign) out|turn off|shut ?down|restart|get me)\b|^(please |can you |could you )?(text|email|call|sign) /#) != nil
    }
    static func isOpen(_ text: String) -> Bool { SpokenText.words(text).last.map(unfinished.contains) ?? true || text.last == "," }
    private static let unfinished: Set<String> = [
        "a", "an", "the", "to", "of", "for", "with", "at", "from", "by", "into", "about", "and", "but", "or", "so", "because", "if", "when", "while",
        "that", "which", "who", "than", "as", "like", "my", "your", "his", "her", "our", "their", "is", "are", "was", "were", "am", "be", "i", "we", "they",
        "um", "uh", "er", "hmm", "says", "saying", "called", "named", "i'm", "it's", "i'd", "i'll", "i've", "can", "could", "would", "should", "will", "maybe", "also", "then", "between", "very", "some",
    ]
}
