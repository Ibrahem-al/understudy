import Foundation

/// Small sounds and words that mean "go on, I'm listening", not "stop talking".
public enum Backchannel {
    private static let words: Set<String> = [
        "m", "mm", "mhm", "mmhm", "mmhmm", "mmm", "hm", "hmm", "uhhuh", "uh", "huh", "um", "ah", "oh", "aha", "yeah", "yep", "yup", "yes",
        "right", "ok", "okay", "sure", "wow", "nice", "cool", "great", "true", "exactly", "totally", "definitely", "really", "interesting",
    ]
    private static let phrases = ["got it", "i see", "makes sense", "of course", "good point", "fair enough", "no way", "go on", "that's true"]

    public static func matches(_ text: String) -> Bool {
        var rest = SpokenText.words(text).joined(separator: " ")
        for p in phrases { rest = rest.replacingOccurrences(of: p, with: "") }
        let left = rest.split(separator: " ")
        return left.count <= 4 && left.allSatisfy { words.contains(String($0)) }
    }
}

/// Catches the agent hearing itself through the speakers when echo cancellation lets some of it through.
public enum Echo {
    /// `asking`: it has just asked something, and they may answer already. "The morning train" is an answer then, and only a longer piece is an echo.
    /// "Stop it" is always taken for the person's: at worst it goes quiet too early.
    public static func isOwn(_ heard: String, spoken: String, asking: Bool) -> Bool {
        if StopWord.matches(heard) { return false }
        guard asking else { return matches(heard, spoken: spoken) }
        let h = SpokenText.words(heard)
        // "The one from work, please": only somebody who answers says that.
        if h.contains(where: answering.contains), Set(h).intersection(answering).isDisjoint(with: SpokenText.words(spoken)) { return false }
        return h.count < 6 ? asksItself(heard, spoken: spoken) : matches(heard, spoken: spoken)
    }
    private static let answering: Set<String> = ["yes", "yeah", "yep", "no", "nope", "please", "thanks", "okay", "ok"]
    /// A short piece of its own question, word for word, with something in it that only the one who asks says: "should I book". "Sam Bell" can be the answer, although it has just said that name.
    /// So can "the trash can", "World War I" or a title: such a word only counts where it asks.
    private static func asksItself(_ heard: String, spoken: String) -> Bool {
        // A title is something to choose.
        let h = SpokenText.words(heard), s = SpokenText.words(spoken.replacing(#/“[^”]*”|"[^"]*"/#, with: " … "))
        guard h.count >= 2, s.count >= h.count else { return false }
        let runs = (0...(s.count - h.count)).filter { Array(s[$0..<($0 + h.count)]) == h }
        // Four or five words are its own, too, unless they name one thing: "the one from work".
        if h.count > 3, runs.isEmpty || !["the", "a", "an", "my"].contains(h[0]) || h.contains(where: links.contains) { return matches(heard, spoken: spoken) }
        // "…should I book for you?" Not where that is one of the things to choose: "Is it for me or for you?"
        let choice = SpokenText.sentences(spoken).last.map { SpokenText.words($0).contains("or") } ?? false
        func asks(_ i: Int) -> Bool {
            let before = i > 0 ? s[i - 1] : "", after = i + 1 < s.count ? s[i + 1] : ""
            switch s[i] {
            case "should", "shall", "does", "did", "would", "could", "want", "mean": return true
            case "can", "do": return people.contains(before) || people.contains(after)
            case "i", "you": return verbs.contains(before) || verbs.contains(after) || i == s.count - 1 && !choice && ["for", "help", "to", "with"].contains(before)
            case "which", "what", "who", "whose", "when", "where", "how": return !["", "or", "and"].contains(after) && !["the", "a", "an"].contains(before)
            default: return false
            }
        }
        return runs.contains { a in (a..<(a + h.count)).contains(where: asks) }
    }
    private static let links: Set<String> = ["or", "and", "is", "are", "was", "were", "has", "have", "had", "will", "would", "should", "can't", "isn't", "there"]
    private static let people: Set<String> = ["i", "you", "we", "it", "they", "he", "she"]
    private static let verbs: Set<String> = ["should", "shall", "do", "does", "did", "would", "could", "can", "want", "wanted", "mean", "meant", "am", "are", "was", "were", "will", "have", "had", "may", "might", "must"]
    public static func matches(_ heard: String, spoken: String) -> Bool {
        let h = SpokenText.words(heard), s = SpokenText.words(spoken)
        guard h.count >= 2, s.count >= h.count else { return false }
        // The words must appear in the same order and close together, as they do in an echo.
        for start in 0...(s.count - h.count) {
            let window = s[start..<min(s.count, start + h.count + 2)]
            var hits = 0, i = window.startIndex
            for w in h { if let j = window[i...].firstIndex(of: w) { hits += 1; i = window.index(after: j) } }
            if Double(hits) >= 0.75 * Double(h.count) { return true }
        }
        return false
    }
}

/// "Stop" on its own asks for quiet, not for an answer.
public enum StopWord {
    private static let all: Set<String> = ["stop", "wait", "hold on", "be quiet", "quiet", "shush", "shh", "shut up", "pause", "stop talking", "stop it", "okay stop", "ok stop", "never mind", "nevermind", "stop stop"]
    public static func matches(_ text: String) -> Bool { all.contains(SpokenText.words(text).joined(separator: " ")) }
    /// It also takes back what was just asked: "Okay, stop." "Nevermind." After "wait" or "be quiet" they may still answer.
    public static func drops(_ text: String) -> Bool { text.split { ".!?,…".contains($0) }.map(String.init).contains { KeepListening.givesUp($0) || matches($0) && SpokenText.words($0).contains("stop") } }
    /// Also after other words: "It's in the kitchen. Stop."
    public static func ends(_ text: String) -> Bool { text.split { ".!?,…".contains($0) }.last { $0.contains { $0.isLetter } }.map { matches(String($0)) } ?? false }
}
