import Foundation

/// Ending the call by voice. Only the plain ways to say it are decided here; for the others Haiku has a tool.
public enum Goodbye {
    /// `bye`: also a mere "bye" or "good night", which people in a room say to each other too.
    public static func matches(_ text: String, bye: Bool = true) -> Bool {
        guard !text.contains("\n") else { return false }
        var said = SpokenText.words(text).joined(separator: " ")
        // "How do you say goodbye in Spanish?" has words around it that aren't in either of these.
        said = said.replacing(#/^((hey|hi|okay|ok|alright|all right|well|so|and|oh|no|yeah|yes|great|cool|perfect|nice|now|then|just|please|thanks( a lot| so much)?|thank you( so much| very much)?|that's (it|all|everything|enough)( for (now|today))?|that is all|i'm (done|good|finished)( here| now| for now| for today)?|we're done( here)?|you can|you may|can you|could you|would you|will you|can we|let's|i want( you)? to|i'd like( you)? to|go ahead and|under ?study|talk ?back) )+/#, with: "")
        said = said.replacing(#/( (please|now|then|for now|for today|for me|thanks|thank you|okay|bye|goodbye|good ?night|under ?study|talk ?back))+$/#, with: "")
        if said.wholeMatch(of: #/(end|stop|finish|quit) (this|the|our) (call|chat|conversation|voice chat|voice call|session)|hang up( the (phone|call))?|(turn|switch) off (the |your |my )?(microphone|mic)|(turn|switch) (the |your |my )?(microphone|mic) off|stop listening( to me| to us)?/#) != nil { return true }
        return bye && said.wholeMatch(of: #/(good ?bye|bye)( ?bye)*|(see you|talk to you|speak to you)( later| soon| tomorrow| then)|good ?night/#) != nil
    }
    /// The reply says that it is ending the call. Then it has to end.
    public static func promises(_ reply: String) -> Bool {
        // "Say goodbye and I'll hang up" and "I'll end the call whenever you like" are offers.
        reply.replacingOccurrences(of: "’", with: "'").split(whereSeparator: { ".!?\n".contains($0) }).contains { promisesNow(String($0)) }
    }
    private static func promisesNow(_ r: String) -> Bool {
        if r.firstMatch(of: #/(?i)\b(if|when|whenever|once|just say|say (the word|goodbye|bye)|want me to|should I|shall I)\b/#) != nil { return false }
        return r.firstMatch(of: #/(?i)\b(I'll|I will|I'm|I am|let me|I'm going to|I am going to)( just| now| go ahead and)* ((end|ending) (this|the|our) (call|chat|conversation|session)|hang(ing)? up|sign(ing)? off)\b/#.wordBoundaryKind(.simple)) != nil
    }
    /// Said over its goodbye, and nothing but politeness: the call still ends.
    public static func isPolite(_ text: String) -> Bool {
        let w = SpokenText.words(text); return !w.isEmpty && w.count <= 10 && w.allSatisfy(polite.contains)
    }
    private static let polite: Set<String> = ["okay", "ok", "thanks", "thank", "you", "too", "bye", "byebye", "goodbye", "good", "night", "goodnight", "great", "cool", "nice", "perfect", "yeah", "yes", "yep", "sure", "alright", "all", "right", "have", "a", "day", "evening", "one", "see", "talk", "to", "later", "soon", "tomorrow", "then", "same", "two", "so", "much", "very", "take", "care", "cheers", "understudy", "mhm", "mm", "hm", "oh", "well"]
    /// There is a goodbye in it already, so it needs no second one.
    public static func isIn(_ reply: String) -> Bool { reply.firstMatch(of: #/(?i)\b(good ?bye|bye|good ?night|take care|sleep well|(talk|speak) to you|see you)\b/#) != nil }
    /// What is said last. Tasks go on without the call.
    public static func words(_ jobs: [Understudy.Job], _ turn: Int) -> String {
        let n = jobs.count { [.working, .waiting].contains($0.state) }
        return n > 0 ? "Okay, bye. \(n > 1 ? "Your tasks go" : "Your task goes") on." : ["Okay, bye.", "Okay, talk to you later."][turn % 2]
    }
}
