import Foundation

/// The app's name and files in one place.
package enum Home {
    package static let name = "Understudy", bundleID = "dev.understudy.app"
    /// A test copy gets its own folder, so it never touches the real one's tasks or settings.
    package static let test = ProcessInfo.processInfo.environment["UNDERSTUDY_HOME"]
    package static let folder: URL = {
        let u = test.map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }()
    package static func file(_ n: String) -> URL { folder.appendingPathComponent(n) }
    static var socket: String { file("understudy.sock").path }
}

/// One JSON object per line, over a private socket only this user can open.
package enum Wire {
    package typealias Handler = @MainActor (_ command: String, _ args: [String: Any], _ who: String) async throws -> [String: Any]

    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        guard path.utf8.count < 104 else { throw Failure("\(path) is too long for a socket") }
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { b in for (i, c) in path.utf8.enumerated() { b[i] = c } }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    private static func readLine(_ fd: Int32, most: Int) -> Data? {
        var data = Data(), chunk = [UInt8](repeating: 0, count: 65536)
        while data.count < most {
            let n = read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            data.append(contentsOf: chunk[0..<n])
            if chunk[n - 1] == 10 { return data }
        }
        return nil
    }

    private static func send(_ fd: Int32, _ object: [String: Any]) {
        if let d = try? JSONSerialization.data(withJSONObject: object) { write(fd, d + [10]) }
    }
    static func write(_ fd: Int32, _ d: Data) {
        d.withUnsafeBytes { b in
            var sent = 0
            while sent < b.count {
                let n = Darwin.write(fd, b.baseAddress! + sent, b.count - sent)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return }
                sent += n
            }
        }
    }

    /// Sends one request to the running app. Returns nil when it isn't running.
    package static func call(_ command: String, _ args: [String: Any], who: String) throws -> [String: Any]? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure("no socket") }
        defer { Darwin.close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard try withAddress(Home.socket, { connect(fd, $0, $1) }) == 0 else { return nil }
        send(fd, ["command": command, "args": args, "who": who])
        guard let d = readLine(fd, most: 32_000_000), let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Failure("\(Home.name) closed the connection") }
        if let e = r["error"] as? String { throw Failure(e) }
        return r["result"] as? [String: Any] ?? [:]
    }

    nonisolated(unsafe) private static var lock: Int32 = -1

    /// Whether a program listens there. A socket file left behind by one that ended doesn't count.
    static func answers(_ path: String) -> Bool {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(s) }
        return (try? withAddress(path) { connect(s, $0, $1) }) == 0
    }

    /// A new socket at this place that only this user can open.
    static func listen(_ path: String) throws -> Int32 {
        unlink(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(s, F_SETFD, FD_CLOEXEC)
        let old = umask(0o077)
        defer { umask(old) }
        guard try withAddress(path, { bind(s, $0, $1) }) == 0, Darwin.listen(s, 32) == 0 else { Darwin.close(s); throw Failure("can't listen on \(path)") }
        return s
    }

    /// Leaves nothing behind for others to connect to. Only for the copy that serves.
    package static func close() { if serving { unlink(Home.socket); serving = false } }
    nonisolated(unsafe) private static var serving = false

    /// Returns false when another copy is already running.
    package static func serve(_ handler: @escaping Handler) throws -> Bool {
        // Held until this process ends. Checking the socket instead would let two copies that start together both win.
        lock = Darwin.open(Home.file("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { return false }
        signal(SIGPIPE, SIG_IGN)
        let listener = try listen(Home.socket)
        serving = true
        Thread.detachNewThread {
            while true {
                let fd = accept(listener, nil, nil)
                guard fd >= 0 else { if errno != EINTR { usleep(100_000) }; continue }
                _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
                Thread.detachNewThread { answer(fd, handler) }
            }
        }
        return true
    }

    private static func answer(_ fd: Int32, _ handler: @escaping Handler) {
        // A client that stops halfway must not keep a thread here for ever.
        var limit = timeval(tv_sec: 30, tv_usec: 0), uid: uid_t = 0, gid: gid_t = 0
        for o in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(fd, SOL_SOCKET, o, &limit, socklen_t(MemoryLayout<timeval>.size)) }
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(), let d = readLine(fd, most: 1_000_000),
              let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let command = r["command"] as? String else { Darwin.close(fd); return }
        nonisolated(unsafe) let args = r["args"] as? [String: Any] ?? [:]
        let who = String((r["who"] as? String ?? "An agent").prefix(40))
        Task { @MainActor in
            nonisolated(unsafe) var reply: [String: Any]
            do { reply = ["result": try await handler(command, args, who)] }
            catch is CancellationError { reply = ["error": "The user stopped this. Don't start it again unless they ask."] }
            catch { reply = ["error": "\(error)"] }
            // Off the main thread, because a slow reader would hold it up.
            Thread.detachNewThread { send(fd, reply); Darwin.close(fd) }
        }
    }
}
