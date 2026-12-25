import AppKit
import Synchronization
import TalkCore

/// The words of one call as a text file on this Mac, written line by line so that they survive a crash. No sound. Only the user can read it.
final class CallTranscript: Sendable {
    static let standardFolder = URL.applicationSupportDirectory.appending(path: "Talk Back/Transcripts")

    /// Makes the folder if need be and shows it in the Finder.
    @MainActor static func showFolder() {
        try? FileManager.default.createDirectory(at: standardFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(standardFolder)
    }

    let file: URL
    private let began = Date(), wanted: @Sendable () -> Bool, trouble: @Sendable (String) -> Void
    private struct State { var handle: FileHandle?, failed = false, lines: [(at: Date, text: String)] = [], spoke = Date() }
    private let state = Mutex(State())

    /// `wanted` is asked before every line, so switching transcripts off works during a call too.
    init(folder: URL = standardFolder, wanted: @escaping @Sendable () -> Bool = { Settings.saveTranscripts }, trouble: @escaping @Sendable (String) -> Void) {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        file = folder.appending(path: f.string(from: began) + ".txt"); self.wanted = wanted; self.trouble = trouble
    }

    func note(_ e: Conversation.Event) {
        func reply(_ s: Brain.Source?) -> String { App.name + (s.map { $0 == .haiku ? " (Claude Haiku)" : " (this Mac)" } ?? "") }
        let spoke = state.withLock { s in if case .speaking = e { s.spoke = Date() }; return s.spoke }
        switch e {
        case .said(let l, let at): write((l.person == 0 ? "Someone" : "Person \(l.person)") + ": " + l.text, at)
        case .agent(let t, let s): write(reply(s) + ": " + t + (t.hasSuffix("—") ? " (cut off)" : ""), spoke)
        case .dropped("", _): write("(\(App.name) held back its answer, because people went on talking.)")
        case .dropped(let t, let s): write(reply(s) + ": " + t + "— (stopped, because people went on talking)", spoke)
        case .task(let what): write("(\(what))")
        case .problem(let p): write("(Problem: \(p))")
        case .resting: write("(The microphone is off)")
        case .awake: write("(The microphone is on again)")
        default: break
        }
    }

    /// The end of the call. Lines were written as soon as they were known; now they are put in the order they were said.
    func end() {
        write("(End of the call)")
        state.withLock { s in
            guard let h = s.handle else { return }
            let sorted = s.lines.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
            let all = Data((head + sorted.map(Self.line).joined()).utf8)
            // In one go, so there is always a whole file.
            if (try? all.write(to: file, options: .atomic)) != nil { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
            try? h.close(); s.handle = nil; s.failed = true
        }
    }

    private var head: String { "\(App.name), \(began.formatted(date: .complete, time: .shortened))\n\n" }
    private static func line(_ at: Date, _ text: String) -> String {
        at.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current)) + "  " + text + "\n"
    }

    private func write(_ text: String, _ at: Date = Date()) {
        guard wanted() else { return }
        let failure: String? = state.withLock { s in
            guard !s.failed else { return nil }
            do {
                if s.handle == nil {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    guard FileManager.default.createFile(atPath: file.path, contents: Data(head.utf8), attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                    s.handle = try FileHandle(forWritingTo: file); try s.handle!.seekToEnd()
                }
                let new = (at: at, text: text.replacingOccurrences(of: "\n", with: " "))
                s.lines.append(new); try s.handle!.write(contentsOf: Data(Self.line(new.at, new.text).utf8)); return nil
            } catch { s.failed = true; return error.localizedDescription }
        }
        if let failure { trouble("The transcript can't be saved: " + failure) }
    }
}
