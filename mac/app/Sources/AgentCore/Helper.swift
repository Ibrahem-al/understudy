import Foundation
import os

/// A program that lies inside this app and that only this app starts, such as the voice. It gets one end of an unnamed connection as file 3, so there is
/// no path at which another program could take the place of either side. VOICE.md describes what both check.
package final class Helper: @unchecked Sendable {
    package let pid: pid_t
    /// Our end of the connection. Whoever reads from it closes it.
    let line: Int32
    private let isOver = OSAllocatedUnfairLock(initialState: false)
    package var isRunning: Bool { !isOver.withLock { $0 } }

    /// What a program needs, and nothing that came from wherever this app was started.
    package static func environment(_ all: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        all.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "__CF_USER_TEXT_ENCODING"].contains($0.key) }.merging(["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]) { $1 }
    }

    /// `talks`: what it prints comes out here, for tests. Otherwise it has no open file but the connection.
    package init(_ program: String, _ arguments: [String], environment: [String: String], talks: Bool = false) throws {
        var ends: [Int32] = [-1, -1], attributes: posix_spawnattr_t?, files: posix_spawn_file_actions_t?, all = sigset_t(), none = sigset_t(), on: Int32 = 1, limit = timeval(tv_sec: 10, tv_usec: 0), pid: pid_t = 0
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw Failure("no connection: \(String(cString: strerror(errno)))") }
        for e in ends { _ = fcntl(e, F_SETFD, FD_CLOEXEC); setsockopt(e, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) }
        setsockopt(ends[0], SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        defer { Darwin.close(ends[1]) }
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&files)
        defer { posix_spawnattr_destroy(&attributes); posix_spawn_file_actions_destroy(&files) }
        // A group of its own, so that what it starts can be ended together with it.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setsigmask(&attributes, &none)
        // macOS then goes by its own permissions, and doesn't count it as a part of this app. Without this call it would ask the user for the microphone again, in this app's name.
        guard let disclaim = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim"),
              unsafeBitCast(disclaim, to: (@convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32).self)(&attributes, 1) == 0 else { Darwin.close(ends[0]); throw Failure("this macOS can't start it as a program of its own") }
        if ends[1] == 3 { posix_spawn_file_actions_addinherit_np(&files, 3) } else { posix_spawn_file_actions_adddup2(&files, ends[1], 3) }
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
        for f in Int32(1)...2 { if talks { posix_spawn_file_actions_addinherit_np(&files, f) } else { posix_spawn_file_actions_addopen(&files, f, "/dev/null", O_WRONLY, 0) } }
        var words = ([program] + arguments).map { strdup($0) } + [nil], values = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (words + values).forEach { free($0) } }
        let e = posix_spawn(&pid, program, &files, &attributes, &words, &values)
        guard e == 0 else { Darwin.close(ends[0]); throw Failure("it doesn't start: \(String(cString: strerror(e)))") }
        (self.pid, line) = (pid, ends[0])
        Thread.detachNewThread { [self, pid] in
            var i = siginfo_t()
            while waitid(P_PID, id_t(pid), &i, WEXITED | WNOWAIT) < 0, errno == EINTR {}
            isOver.withLock { waitpid(pid, nil, 0); $0 = true } // from here on the number can belong to another program
        }
    }
    /// At once, with everything it has started.
    package func kill() { isOver.withLock { if !$0 { Self.end(pid); Darwin.kill(-pid, SIGKILL) } } }
    /// Each program is halted before the ones it has started are ended. So it starts no more, and their numbers stay theirs. They can be in groups of their own.
    private static func end(_ p: pid_t) {
        Darwin.kill(p, SIGSTOP)
        for _ in 0..<2 { // the second time for one that was just starting
            var all = [pid_t](repeating: 0, count: 256)
            let n = Int(proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(p), &all, Int32(all.count * MemoryLayout<pid_t>.size))) / MemoryLayout<pid_t>.size
            for c in all.prefix(max(n, 0)) where c > 1 { end(c) }
        }
        Darwin.kill(p, SIGKILL)
    }
}
