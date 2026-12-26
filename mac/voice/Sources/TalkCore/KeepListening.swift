import Foundation

/// How long the microphone stays open after a task has been given, and whether a task's answer ended with an open question.
public enum KeepListening {
    public static let defaultSeconds = 30.0
    public static let questionSeconds = 90.0
    public static let runningSeconds = 300.0
    /// Somebody else may have begun a sentence to it just before the end. So long it waits for that to be over and judged; a video gets no more than this either.
    public static let grace = 10.0
    /// The hard stop, whatever is heard: so long after the last thing that was surely meant for it, or that it said itself. It needs to know nothing about who is talking.
    public static let longest = 180.0, longestRunning = 600.0
    /// With another app on the microphone they are in a call there, and talk to somebody else. After "Okay" and after other talk.
    public static let elsewhereSeconds = 2.0, elsewhereTalkSeconds = 10.0
    public static let choices = [15, 30, 60, 120]

    /// What to do while the microphone is on after a task has been given.
    public enum Action: Equatable, Sendable {
        /// Keep the microphone on.
        case stay
        /// Switch the microphone off, while the call goes on for running work or an open question on the screen.
        case rest
        /// Switch the microphone off and end the call: nothing is running or left to tell.
        case end
    }

    public struct State: Equatable, Sendable {
        public var now: Double
        /// Latest word on either side (theirs, its own, a result, or waking the mic).
        public var lastWord: Double
        public var userSpeaking = false
        public var replyActive = false
        public var newsPending = false
        public var hasRunningTask = false
        public var hasScreenQuestion = false
        public var lastAskedQuestion = false
        /// Only others in the room or a video have been talking since `lastWord`.
        public var onlyOthers = false
        public var listensFor = defaultSeconds
        /// The last thing that was surely meant for it, or that it said, or a task's end. Nil: as `lastWord`.
        public var lastMeant: Double? = nil
        /// Another app uses a microphone too. `justGiven`: the last thing they said was a task.
        public var elsewhere = false, justGiven = false
        /// Nil disables the cap while tasks run (or set to `runningSeconds` = 5 minutes).
        public var runningLimit: Double? = nil

        public init(now: Double, lastWord: Double, userSpeaking: Bool = false, replyActive: Bool = false, newsPending: Bool = false, hasRunningTask: Bool = false, hasScreenQuestion: Bool = false, lastAskedQuestion: Bool = false, onlyOthers: Bool = false, listensFor: Double = defaultSeconds, runningLimit: Double? = nil) {
            (self.now, self.lastWord, self.userSpeaking, self.replyActive, self.newsPending, self.hasRunningTask, self.hasScreenQuestion, self.lastAskedQuestion, self.onlyOthers, self.listensFor, self.runningLimit) = (now, lastWord, userSpeaking, replyActive, newsPending, hasRunningTask, hasScreenQuestion, lastAskedQuestion, onlyOthers, listensFor, runningLimit)
        }
    }

    /// How long to wait without a word from the people talking with it, in seconds.
    public static func wait(listensFor: Double, questionOpen: Bool) -> Double {
        let base = max(1, listensFor)
        return questionOpen ? max(questionSeconds, base) : base
    }

    /// The hard stop has come.
    public static func isAtLimit(_ s: State) -> Bool { s.now - (s.lastMeant ?? s.lastWord) >= (s.hasRunningTask ? longestRunning : longest) }
    public static func action(for s: State) -> Action {
        if isAtLimit(s) { return s.hasRunningTask || s.hasScreenQuestion || s.newsPending ? .rest : .end }
        if s.replyActive || s.newsPending { return .stay }
        let quiet = s.now - s.lastWord
        // What it has just asked may still be answered, but not for longer than usual.
        let short = !s.elsewhere ? nil : s.lastAskedQuestion ? max(1, s.listensFor) : s.justGiven ? elsewhereSeconds : elsewhereTalkSeconds
        guard let limit = short ?? (s.hasRunningTask ? s.runningLimit : wait(listensFor: s.listensFor, questionOpen: s.lastAskedQuestion || s.hasScreenQuestion)), quiet >= limit else { return .stay }
        if s.userSpeaking, !s.onlyOthers || quiet < limit + grace { return .stay }
        return s.hasRunningTask || s.hasScreenQuestion ? .rest : .end
    }

    /// Whether the text ends with a question (also with a closing quote or bracket after `?`).
    public static func endsInQuestion(_ text: String) -> Bool {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, "\"”'’)]".contains(last) { t.removeLast() }
        return t.hasSuffix("?")
    }

    /// The question at the end of a task's answer, in its own words, also when only where it was found comes after it. It is passed on to the person and to nobody else: it may come from a web page.
    public static func closingQuestion(_ answer: String) -> String? {
        var lines = answer.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        while let last = lines.last, last.lowercased().firstMatch(of: #/^(\W*(sources?|from|page|link)\W*:.*|\W*https?:\S+)$/#) != nil { lines.removeLast() }
        guard let last = lines.last, endsInQuestion(last) else { return nil }
        return SpokenText.sentences(last).last { endsInQuestion($0) }
    }

    /// How a task result is shown in the conversation history of the model that has tools: never any word from the task's answer,
    /// only that it was told and whether it ended with a question.
    public static func hiddenResult(about: String?, asks: Bool) -> String {
        let tail = asks ? ", which ended with a question" : ""
        return about.map { "(You told them the result of \($0)\(tail).)" } ?? "(You told them what came back from a task\(asks ? tail : ", or how it's going").)"
    }

    /// Safe prompt note for the model with tools when the last told task ended with an open question: only the user's own original wish, never the task's answer.
    /// `answers`: Understudy takes the answer as it was said and knows what they could choose from.
    public static func openQuestionNote(goal: String, answers: Bool = false) -> String {
        let clean = goal.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(300)
        if answers { return " The last task (“\(clean)”) ended with an open question. If they are answering it (like “the first one”, “Sam B”, “yes, that one”), use answer_question and not use_mac. You don't know what they could choose from, but the helper does, so never ask them which one they mean. If they want something else instead, that is no answer to it." }
        return " The last task (“\(clean)”) ended with an open question. If they are answering it (like “the first one”, “Sam B”, “yes, that one”), hand over a new use_mac task whose goal is what they first wanted together with their answer, so it makes sense on its own. You don't know what they could choose from: if they only say its place, like “the second one”, and it's about a person, a message, money or deleting something, ask them for the name first."
    }
    /// "No." "No thanks." "Neither, thank you." "No thanks, forget it." Every other wording is for the task to understand.
    public static func isOnlyANo(_ answer: String) -> Bool {
        let no: Set<String> = ["no", "nope", "nah", "neither", "none", "nothing"], fill: Set<String> = ["thanks", "thank", "you", "it's", "fine", "okay", "ok", "oh", "um", "uh", "well", "of", "them", "those", "these", "actually", "please", "not", "now", "i'm", "good", "really", "hmm", "hm", "ah", "er", "mm", "sorry"]
        let words = SpokenText.words(answer); if words.contains(where: no.contains), words.allSatisfy({ no.contains($0) || fill.contains($0) }) { return true }
        return givesUp(answer)
    }
    /// "Forget it." "No, never mind." A mere "no" can also be the answer to "Any airline you prefer?".
    public static func givesUp(_ answer: String) -> Bool {
        SpokenText.words(answer).joined(separator: " ").wholeMatch(of: #/((no|thanks|thank you|please) )*(forget it|never ?mind|forget about it)( (no|thanks|thank you|please))*/#) != nil
    }
    /// They only say which place it has, or point at it: "the second one", "yes, that one". On its own that doesn't tell what they chose. "Yes" alone is something else.
    public static func isOnlyAPlace(_ answer: String) -> Bool {
        let fill: Set<String> = ["yes", "yeah", "yep", "ok", "okay", "um", "uh", "oh", "the", "please", "i", "mean", "meant", "want", "take", "i'll", "i'd", "like", "it's", "number", "option", "with", "go", "just", "and", "then", "well", "actually", "no", "not"]
        let places: Set<String> = ["one", "first", "second", "third", "fourth", "fifth", "last", "other", "former", "latter", "middle", "top", "bottom", "left", "right", "this", "that", "it", "both", "two", "three", "four", "five", "1st", "2nd", "3rd", "4th", "5th", "1", "2", "3", "4", "5"]
        let words = SpokenText.words(answer); return words.contains(where: places.contains) && words.allSatisfy { fill.contains($0) || places.contains($0) }
    }
}
