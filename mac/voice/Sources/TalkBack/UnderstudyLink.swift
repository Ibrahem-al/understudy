import Foundation
import Synchronization
import TalkCore

/// The line to Understudy. It belongs to the app itself, because Understudy lets nobody else in, not even the call's own process. It stays while the
/// app is open: that is how the user's key in Understudy starts a call. It never starts Understudy. When the line drops, it tries again; tasks go on meanwhile.
@MainActor final class UnderstudyLink {
    /// Nil: this process may not use it.
    static var socket: String? { App.isInside ? nil : Understudy.socket(arguments: CommandLine.arguments.count, home: ProcessInfo.processInfo.environment["UNDERSTUDY_HOME"]) }

    nonisolated static var isPrivate: Bool { CommandLine.arguments.count > 1 && !Voice.isOn || !(ProcessInfo.processInfo.environment["UNDERSTUDY_HOME"] ?? "").isEmpty }
    /// Nil: Understudy has handed over its line when it started this program, and there is no other.
    private let path: String?, news: (Understudy.News) -> Void, lost: () -> Void
    /// What the other side can do. 0: not connected.
    private(set) var version = 0
    private var fd: Int32 = -1, lastID = 0, hello = 0, asked: [Int: CheckedContinuation<Understudy.Reply, any Error>] = [:], late: Set<Int> = [], over = false, keeping: Task<Void, Never>?

    init(_ path: String, lost: @escaping () -> Void = {}, news: @escaping (Understudy.News) -> Void) {
        self.path = path; self.news = news; self.lost = lost
        keeping = Task { [weak self] in while !Task.isCancelled { self?.connect(); try? await Task.sleep(for: .seconds(3)) } }
    }

    /// The line that Understudy has made for this program.
    init(line: Int32, lost: @escaping () -> Void, news: @escaping (Understudy.News) -> Void) { path = nil; self.news = news; self.lost = lost; Self.prepare(line); use(line) }

    func warm() { if fd >= 0 { lastID += 1; send(.warm, lastID) } }
    func close() { over = true; keeping?.cancel(); if fd >= 0 { shutdown(fd, SHUT_RDWR) } }

    /// Asks for everything that matters to a call that is just starting: the tasks, and any question that is open.
    func greet() { if fd < 0 { connect() } else { lastID += 1; hello = lastID; send(.hello, lastID) } }
    var isConnected: Bool { fd >= 0 }
    /// Tells Understudy's box how the call goes. False: it couldn't be told.
    @discardableResult func show(_ call: Int?, _ s: Understudy.Showing) -> Bool { guard fd >= 0, version > 2 else { return false }; lastID += 1; send(.call(call, s), lastID); return true }

    /// How loud the user is, for the wave.
    func level(_ call: Int, _ v: Double) { if fd >= 0 { send(.level(call, v), 0) } }

    /// What was spent on Claude. It waits until Understudy is there, if that one counts it.
    func spent(_ dollars: Double) { unpaid += dollars; if fd >= 0, counts, unpaid > 0 { send(.spent(unpaid), 0); unpaid = 0 } }
    private var unpaid = 0.0, counts = false

    /// Whether the user has just pressed the key and is waiting for a call. For the moment this app is opened, so it can stay out of sight. Takes a few
    /// thousandths of a second; without an answer, no.
    nonisolated static func isAwaited(_ path: String?) -> Bool {
        guard let path, let s = open(path) else { return false }
        defer { Darwin.close(s) }
        var limit = timeval(tv_sec: 0, tv_usec: 400_000); setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let d = Understudy.write(.hello, 1); guard d.withUnsafeBytes({ Darwin.write(s, $0.baseAddress, d.count) }) == d.count else { return false }
        var all = Data(), part = [UInt8](repeating: 0, count: 16_384)
        while all.count < 1_000_000 {
            let n = Darwin.read(s, &part, part.count); guard n > 0 else { return false }
            all += part[0..<n]
            while let end = all.firstIndex(of: 10) { let l = String(decoding: all[all.startIndex..<end], as: UTF8.self); all = Data(all[(end + 1)...]); if case .reply(1, let r) = Understudy.read(l) { return r.listen } }
        }
        return false
    }

    /// Understudy isn't there, or doesn't let us in.
    struct Missing: Error {}

    /// The reply may say that it wasn't possible (`error`).
    func ask(_ order: Understudy.Order) async throws -> Understudy.Reply {
        connect(); guard fd >= 0 else { throw Missing() }
        lastID += 1; let id = lastID
        Task { try? await Task.sleep(for: .seconds(5)); if let a = asked.removeValue(forKey: id) { if case .task = order { late.insert(id) }; a.resume(throwing: Missing()) } }
        return try await withCheckedThrowingContinuation { asked[id] = $0; send(order, id) }
    }

    /// A line to the program that listens there, if that is Understudy.
    nonisolated private static func open(_ path: String) -> Int32? {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        let s = Darwin.socket(AF_UNIX, SOCK_STREAM, 0); guard s >= 0 else { return nil }
        prepare(s)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else { Darwin.close(s); return nil }
        if let why = Peer.refusal(s, privateCopy: isPrivate) { NSLog("Talk Back: not talking to the program at Understudy's place: \(why)"); Darwin.close(s); return nil }
        return s
    }

    nonisolated private static func prepare(_ s: Int32) {
        var on: Int32 = 1, limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)); setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        _ = fcntl(s, F_SETFD, FD_CLOEXEC)
    }

    private func connect() { if fd < 0, !over, let path, let s = Self.open(path) { use(s) } }
    private func use(_ s: Int32) {
        fd = s; lastID += 1; hello = lastID; send(.hello, lastID)
        Thread.detachNewThread { [weak self] in
            var rest = Data(), part = [UInt8](repeating: 0, count: 16_384)
            while rest.count < 1_000_000 {
                let n = Darwin.read(s, &part, part.count); if n < 0, errno == EINTR { continue }; guard n > 0 else { break }
                rest += part[0..<n]
                while let end = rest.firstIndex(of: 10) { let l = String(decoding: rest[rest.startIndex..<end], as: UTF8.self); rest = Data(rest[(end + 1)...]); DispatchQueue.main.async { MainActor.assumeIsolated { self?.got(l) } } }
            }
            let known = Known()
            DispatchQueue.main.async { known.yes.withLock { $0 = true }; MainActor.assumeIsolated { self?.dropped(s) }; Darwin.close(s) }        // only now may the number be used again
            // Without Understudy nobody could switch the microphone off. If this program hangs, it goes, and the call's own process with it.
            if Voice.isOn { DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if !known.yes.withLock({ $0 }) { _exit(1) } } }
        }
    }

    private final class Known: Sendable { let yes = Mutex(false) }
    private func dropped(_ s: Int32) { guard fd == s else { return }; fd = -1; version = 0; late = []; let a = asked; asked = [:]; a.values.forEach { $0.resume(throwing: Missing()) }; if !over { lost() } }

    private func send(_ order: Understudy.Order, _ id: Int) {
        let d = Understudy.write(order, id)
        if d.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, d.count) }) != d.count { shutdown(fd, SHUT_RDWR) }
    }

    /// Before the microphone goes on: whether it's still the same program at the other end as at the start.
    private var isStillUnderstudy: Bool {
        guard let why = Peer.refusal(fd, privateCopy: Self.isPrivate, starter: Voice.isOn) else { return true }
        NSLog("Talk Back: doesn't listen, because of the program at the other end: \(why)"); shutdown(fd, SHUT_RDWR); return false
    }

    private func got(_ line: String) {
        switch Understudy.read(line) {
        case .news(let n): if case .listen = n, !isStillUnderstudy { return }; news(n)
        case .reply(let id, let r):
            if let e = r.error { NSLog("Talk Back: Understudy says: \(e)") }
            if id == hello { version = r.version ?? 1; counts = r.can.contains(.spent); spent(0); news(.here(version: version, r.jobs, can: r.can, recent: r.recent)); news(.limit(r.limit)); if r.listen, isStillUnderstudy { news(.listen(r.call)) } }
            // The person has been told that it didn't work, so it mustn't run after all.
            if late.remove(id) != nil, let task = r.task { lastID += 1; send(.stop(task), lastID) }
            asked.removeValue(forKey: id)?.resume(returning: r)
        case .refused(let why): NSLog("Talk Back: Understudy: \(why)")
        case .other: break
        }
    }
}

/// The same line as the call's own process sees it: orders go to the app, and what comes back goes to the conversation.
final class DeskRelay: Sendable {
    enum Order: Codable, Sendable { case ask(Int, Understudy.Order), warm }
    enum Word: Codable, Sendable { case on(Bool), reply(Int, Understudy.Reply), missing(Int), news(Understudy.News), memory(Conversation.Memory) }

    private actor Waiting {
        private var lastID = 0, asked: [Int: CheckedContinuation<Understudy.Reply, any Error>] = [:]
        func ask(_ send: (Int) -> Void) async throws -> Understudy.Reply { 
            lastID += 1; let id = lastID
            Task { try? await Task.sleep(for: .seconds(8)); answer(id, .failure(UnderstudyLink.Missing())) }        // the app itself gives up after 5
            return try await withCheckedThrowingContinuation { asked[id] = $0; send(id) }
        }
        func answer(_ id: Int, _ r: Result<Understudy.Reply, any Error>) { asked.removeValue(forKey: id)?.resume(with: r) }
    }
    private let waiting = Waiting(), send: @Sendable (Order) -> Void
    init(send: @escaping @Sendable (Order) -> Void) { self.send = send }

    var desk: TaskDesk { TaskDesk(ask: { [waiting, send] order in try await waiting.ask { send(.ask($0, order)) } }, warm: { [send] in send(.warm) }) }
    func got(_ w: Word, _ conversation: Conversation) async {
        switch w {
        case .on(let on): await conversation.use(on ? desk : nil)
        case .reply(let id, let r): await waiting.answer(id, .success(r))
        case .missing(let id): await waiting.answer(id, .failure(UnderstudyLink.Missing()))
        case .news(.limit(let l)): await conversation.limited(l)
        case .news(let n): await conversation.heard(n)
        case .memory(let m): await conversation.remember(m)
        }
    }
}
