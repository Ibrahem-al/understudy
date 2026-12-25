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
        !StopWord.matches(heard) && (asking && SpokenText.words(heard).count < 4 ? asksItself(heard, spoken: spoken) : matches(heard, spoken: spoken))
    }
    /// A short piece of its own question, word for word, with something in it that only the one who asks says: "should I book". "Sam Bell" can be the answer, although it has just said that name.
    private static func asksItself(_ heard: String, spoken: String) -> Bool {
        let h = SpokenText.words(heard), s = SpokenText.words(spoken)
        guard h.count >= 2, s.count >= h.count, h.contains(where: asking.contains) else { return false }
        return (0...(s.count - h.count)).contains { Array(s[$0..<($0 + h.count)]) == h }
    }
    private static let asking: Set<String> = ["i", "you", "should", "shall", "which", "what", "who", "whose", "when", "where", "how", "do", "does", "did", "would", "could", "can", "want", "mean"]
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
    /// Also after other words: "It's in the kitchen. Stop."
    public static func ends(_ text: String) -> Bool { text.split { ".!?,…".contains($0) }.last { $0.contains { $0.isLetter } }.map { matches(String($0)) } ?? false }
}
