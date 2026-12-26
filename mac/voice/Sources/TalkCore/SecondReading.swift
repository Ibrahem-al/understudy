import Foundation
import Synchronization

/// A finished sentence is read once more by Cohere Transcribe 2.0, which hears names better and is too slow for everything live. This decides which of the two readings counts.
public enum SecondReading {
    /// How long a reply waits for it, in seconds.
    public static let limit = 0.6
    /// Its model file. Nil: it isn't there, or not all of it, and then there is no second reading.
    public static func file(in home: URL) -> URL? {
        let f = home.appending(path: "Library/Application Support/Understudy/Models/cohere-transcribe-2.0-Q8_0.gguf")
        return (try? FileManager.default.attributesOfItem(atPath: f.path)[.size] as? Int) == 2_352_361_856 ? f : nil
    }

    private static let no: Set<String> = ["no", "nope", "nah", "not", "don't", "never", "nevermind", "forget"], stop: Set<String> = ["stop", "cancel", "wait"]
    /// Without any of these it is no yes to anything.
    private static let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "right", "alright", "correct", "exactly", "perfect", "absolutely", "definitely", "ok", "okay", "fine", "good", "great", "course", "go", "do", "it", "that", "this", "one"]
    /// `second` is empty if it failed or came too late. `asked`: something waits for a yes.
    ///
    /// While something waits for a yes, the first reading stays, and the second can only add a no or a stop. Where the first one could be a yes, nothing but that is left. So nothing is ever allowed that the first one wouldn't have allowed.
    /// At any time, a "no" or "stop" that only one of them has still counts.
    public static func best(_ first: String, _ second: String, asked: Bool) -> String {
        let a = SpokenText.words(first), b = SpokenText.words(second); guard !b.isEmpty else { return first }
        func sentence(_ words: [String]) -> String { let s = words.map { no.contains($0) ? "no" : $0 }.joined(separator: ", "); return s.prefix(1).uppercased() + s.dropFirst() + "." }
        let new = [no, stop].compactMap { k in a.contains(where: k.contains) ? nil : b.first(where: k.contains) }, lost = [no, stop].contains { k in a.contains(where: k.contains) && !b.contains(where: k.contains) }
        let added = new.isEmpty ? first : a.isEmpty ? sentence(new) : SpokenText.followed(first, sentence(new))
        if asked { return !new.isEmpty && (a.contains(where: yes.contains) || b.allSatisfy { no.contains($0) || stop.contains($0) }) ? sentence([no, stop].compactMap { k in (a + b).first(where: k.contains) }) : added }
        // That much longer, it has mostly written down what other people said as well.
        let n = first.split(separator: " ").count, longer = Double(second.split(separator: " ").count - n) > max(2, 0.3 * Double(n))
        // Among several people, only who calls it by name is surely talking to it.
        if lost || longer || a == b || Addressed.called(first) == true && Addressed.called(second) != true { return added }
        return second
    }

    /// Nil if it isn't there in time. The work goes on.
    public static func inTime<T: Sendable>(_ work: Task<T, Never>, by: Date) async -> T? {
        let once = Once()
        return await withCheckedContinuation { c in
            Task { let x = await work.value; if once.first() { c.resume(returning: x) } }
            Task { try? await Task.sleep(for: .seconds(max(0, by.timeIntervalSinceNow))); if once.first() { c.resume(returning: nil) } }
        }
    }
    private final class Once: Sendable { let used = Mutex(false); func first() -> Bool { used.withLock { let was = $0; $0 = true; return !was } } }
}
