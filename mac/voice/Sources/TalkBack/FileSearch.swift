import CoreServices
import Foundation
import Synchronization
import TalkCore

/// Looks for a file by the name somebody said. Only names and dates are read, never what is in a file, and all of it stays on this Mac.
struct FileSearch: Sendable {
    /// The folder it looks in: the user's own, or that of a test.
    let home: String
    /// The user's files belong to the app itself, started the ordinary way. A test looks in its own folder, `TALK_FILES`, or nowhere.
    static func here() -> FileSearch? {
        if CommandLine.arguments.count == 1 || CommandLine.arguments.dropFirst().first == "--engine" && CommandLine.arguments.count == 2 { return FileSearch(home: NSHomeDirectory()) }
        return ProcessInfo.processInfo.environment["TALK_FILES"].flatMap { $0.count > 1 ? FileSearch(home: $0) : nil }
    }

    /// None, one, or two to choose from.
    /// `sure`: Spotlight has answered in time, so there is hardly another one that would fit as well.
    func find(_ w: Files.Wish) async -> (found: [Files.Found], sure: Bool) {
        let endings = Files.endings(w)
        async let known = Self.within(3) { spotlight(endings) }, seen = Self.within(3.5) { walk(endings, seconds: 3) }
        let all = await known, paths = (all ?? []) + (await seen ?? [])
        // Spotlight can still know files that are gone.
        return (Files.choose(Files.best(w, paths.filter { Files.mayShow($0, home: home) }).compactMap { f in
            var s = stat(); guard lstat(f.path, &s) == 0, s.st_mode & S_IFMT != S_IFLNK else { return nil }
            // Keynote's ending is also that of private keys, which are tiny.
            if f.path.hasSuffix(".key"), s.st_mode & S_IFMT == S_IFREG, s.st_size < 20_000 { return nil }
            var f = f; f.changed = Double(s.st_mtimespec.tv_sec); return f
        }), all != nil)
    }

    /// Nil: it took too long.
    private static func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () -> T) async -> T? {
        await withCheckedContinuation { c in
            let open = Mutex(true)
            @Sendable func end(_ v: T?) { if open.withLock({ let o = $0; $0 = false; return o }) { c.resume(returning: v) } }
            DispatchQueue.global(qos: .userInitiated).async { end(work()) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { end(nil) }
        }
    }

    private func spotlight(_ endings: Set<String>) -> [String] {
        let text = endings.map { "kMDItemFSName == \"*.\($0)\"c" }.joined(separator: " || ")
        guard let q = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(q, [home] as CFArray, 0)
        guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(q)).compactMap { i in
            MDQueryGetResultAtIndex(q, i).flatMap { MDItemCopyAttribute(Unmanaged<MDItem>.fromOpaque($0).takeUnretainedValue(), kMDItemPath) as? String }
        }
    }

    // Spotlight doesn't know everything. macOS would ask for permission before the first ones, so there it is left to Spotlight. The others hold what programs made.
    private static let asks: Set<String> = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Library", "Applications", "Public"]
    private static let made: Set<String> = ["node_modules", "venv", "env", "site-packages", "__pycache__", "build", "DerivedData", "Pods", "dist", "target", "checkpoints"]
    /// The folders themselves, the nearest first, until the time is up.
    private func walk(_ endings: Set<String>, seconds: Double) -> [String] {
        let until = Date().addingTimeInterval(seconds), top = home == NSHomeDirectory(); var level = [home], found: [String] = [], deep = 0
        while !level.isEmpty, deep < 10 {
            var next: [String] = []
            for folder in level {
                if Date() > until { return found }
                guard let d = opendir(folder) else { continue }; defer { closedir(d) }
                while let e = readdir(d) {
                    let name = withUnsafePointer(to: e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
                    if name.hasPrefix(".") { continue }
                    let dot = name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? ""
                    // Some documents are folders, too.
                    if endings.contains(dot) { found.append(folder + "/" + name) } else if e.pointee.d_type == DT_DIR, !Self.made.contains(name), !(top && deep == 0 && Self.asks.contains(name)), !["app", "bundle", "framework", "photoslibrary", "xcodeproj", "mlpackage", "mlmodelc"].contains(dot) { next.append(folder + "/" + name) }
                }
            }
            level = next; deep += 1
        }
        return found
    }
}
