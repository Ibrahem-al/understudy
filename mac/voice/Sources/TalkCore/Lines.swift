import Foundation

/// The lines of a pipe, split at the newline byte only. `bytes.lines` also splits at characters that JSON leaves as they are inside a text, like
/// U+2028, so one odd character from a web page would have torn a message apart.
public enum Lines {
    public static func of(_ file: FileHandle) -> AsyncStream<String> {
        let (lines, feed) = AsyncStream.makeStream(of: String.self)
        Thread.detachNewThread {
            var rest = Data()
            while case let d = file.availableData, !d.isEmpty { rest += d; while let l = next(&rest) { feed.yield(l) } }
            feed.finish()
        }
        return lines
    }
    static func next(_ data: inout Data) -> String? {
        guard let end = data.firstIndex(of: 10) else { return nil }
        defer { data = Data(data[(end + 1)...]) }
        return String(decoding: data[data.startIndex..<end], as: UTF8.self)
    }
}
