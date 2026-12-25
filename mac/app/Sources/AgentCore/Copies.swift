import Foundation

/// Copies of the user's files as they were before an agent worked on them.
package enum Copies {
    /// Kept for a week. Of each file the oldest stays, which is the user's own, and the newest five. Only what this made itself is ever cleared away.
    package static func keep(_ file: String, in folder: URL, now: Date = Date()) throws {
        let files = FileManager.default, from = URL(fileURLWithPath: file), f = DateFormatter()
        (f.locale, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd HH.mm.ss.SSS")
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try files.copyItem(at: from, to: folder.appendingPathComponent("\(f.string(from: now)) \(from.lastPathComponent)"))
        } catch { throw Failure("no safety copy of \(from.lastPathComponent) could be made (\(error.localizedDescription))") }
        let mine = ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { n in f.date(from: String(n.prefix(23))).map { (n, $0) } }.sorted { $0.1 > $1.1 }
        let week = mine.filter { $0.1 >= now.addingTimeInterval(-7 * 86_400) }
        let kept = Set(Dictionary(grouping: week) { String($0.0.dropFirst(24)) }.values.flatMap { $0.prefix(5) + $0.suffix(1) }.map(\.0))
        for (n, _) in mine where !kept.contains(n) { try? files.removeItem(at: folder.appendingPathComponent(n)) }
    }
}
