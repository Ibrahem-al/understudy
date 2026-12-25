import Foundation

/// Turns a model's streamed text into pieces a voice can say one after another.
public struct SpokenText {
    private var buffer = ""
    private var first = true
    public init() {}

    /// Adds streamed text and returns the pieces that are ready to be spoken.
    public mutating func add(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        while let end = cut() {
            let piece = Self.clean(String(buffer[..<end]))
            buffer = String(buffer[end...])
            if !piece.isEmpty { out.append(piece); first = false }
        }
        return out
    }

    /// Its sentences, the way they are spoken.
    public static func sentences(_ text: String) -> [String] { var s = SpokenText(); s.first = false; return s.add(text) + [s.finish()].compactMap(\.self) }

    /// The last piece, once the model is done.
    public mutating func finish() -> String? {
        let piece = Self.clean(buffer); buffer = ""
        return piece.isEmpty ? nil : piece
    }

    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "e.g", "i.e", "a.m", "p.m", "u.s", "no", "prof", "jr", "sr"]

    /// Where the next piece ends. A mark counts only once the character after it has arrived.
    private func cut() -> String.Index? {
        var i = buffer.startIndex
        while i < buffer.endIndex {
            let c = buffer[i], next = buffer.index(after: i)
            if c == "\n" { return next }
            guard next < buffer.endIndex else { return nil }
            if buffer[next].isWhitespace || "\"”’)".contains(buffer[next]) {
                if "!?…".contains(c) { return next }
                if c == "." {
                    let word = buffer[..<i].split(whereSeparator: \.isWhitespace).last.map { $0.lowercased() } ?? ""
                    let numbered = !word.isEmpty && word.allSatisfy(\.isNumber) && buffer[..<i].allSatisfy { $0.isNumber || $0.isWhitespace }
                    // "3 p.m. in Los Angeles" goes on; "at 3 p.m. Then" doesn't.
                    let goesOn = buffer[next...].first { !$0.isWhitespace }.map { !$0.isUppercase } ?? true
                    if !numbered, !(Self.abbreviations.contains(word) && (goesOn || word.count < 4 && !word.contains("."))) { return next }
                }
                // The first words may start at a pause inside the sentence, so the voice begins sooner.
                if first, ",;:—".contains(c), buffer.distance(from: buffer.startIndex, to: i) >= 40 { return next }
            }
            i = next
        }
        return nil
    }

    /// Removes what a voice shouldn't read out.
    public static func clean(_ text: String) -> String {
        var t = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?m)^\s*(#{1,6}|[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_`#]+"#, with: "", options: .regularExpression)
        t = String(t.unicodeScalars.filter { !($0.properties.isEmojiPresentation || $0.value == 0xFE0F) })
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return t.contains { $0.isLetter || $0.isNumber } ? t : ""
    }

    /// Lowercase words without punctuation: "Mm-hm, okay." -> ["mmhm", "okay"].
    /// Two sentences in a row. The first one may have come without its full stop.
    public static func followed(_ first: String, _ more: String) -> String { first + (first.last.map { ".!?".contains($0) } == true ? " " : ". ") + more.prefix(1).uppercased() + more.dropFirst() }
    /// Whether these very words are in it, one after the other.
    public static func contains(_ all: String, _ part: String) -> Bool {
        let a = words(all), p = words(part); guard !p.isEmpty, a.count >= p.count else { return false }
        return (0...(a.count - p.count)).contains { Array(a[$0..<($0 + p.count)]) == p }
    }
    public static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "-", with: "")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }
}
