import Foundation
import Synchronization
import TalkCore

/// One of this app's own programs, with a pipe for its input and one for its output.
///
/// macOS counts it as a program by itself and not as a part of this app. So it has the microphone permission only if it is signed like this app, and a foreign program that was
/// put in its place has nothing. It is looked for beside the program that really runs, whatever links lead there.
///
/// It hears the user, and what it says counts as the user's words. So it takes its first step only once macOS says that it runs exactly the code that came with this app.
final class Child: Sendable {
    let input: FileHandle, output: FileHandle
    private let pid: pid_t, ended = Mutex(false), watch: any DispatchSourceProcess

    init(_ name: String, _ arguments: [String]) throws {
        typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        guard let folder = App.path(getpid()).map({ URL(fileURLWithPath: $0).deletingLastPathComponent() }),
              let disclaim = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim").map({ unsafeBitCast($0, to: Disclaim.self) }) else { throw TalkError("The call couldn't be started.") }
        let path = folder.appending(path: name).path, to = Pipe(), from = Pipe()
        var a: posix_spawnattr_t?, f: posix_spawn_file_actions_t?, none = sigset_t(), all = sigset_t(), p: pid_t = 0
        posix_spawnattr_init(&a); posix_spawn_file_actions_init(&f); defer { posix_spawnattr_destroy(&a); posix_spawn_file_actions_destroy(&f) }
        // Nothing of this process but the two pipes, and signals as they are for any program.
        sigemptyset(&none); sigfillset(&all); posix_spawnattr_setsigmask(&a, &none); posix_spawnattr_setsigdefault(&a, &all)
        posix_spawnattr_setflags(&a, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_START_SUSPENDED | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        guard disclaim(&a, 1) == 0 else { throw TalkError("The call couldn't be started.") }
        posix_spawn_file_actions_adddup2(&f, to.fileHandleForReading.fileDescriptor, 0); posix_spawn_file_actions_adddup2(&f, from.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_addopen(&f, 2, "/dev/null", O_WRONLY, 0)
        var args = ([path] + arguments).map { strdup($0) } + [nil]; defer { args.forEach { free($0) } }
        guard posix_spawn(&p, path, &f, &a, &args, environ) == 0 else { throw TalkError("A part of the app is missing: \(name).") }
        guard let right = name == "VoiceEngine" ? App.voiceEngine : App.code(getpid()), App.code(p) == right else {
            kill(p, SIGKILL); waitpid(p, nil, 0); NSLog("Talk Back: \(name) isn't the one that came with this app"); throw TalkError("A part of the app isn't the one that came with it: \(name).")
        }
        kill(p, SIGCONT)
        // Writing to a program that died is an error to handle, not a signal that ends the app.
        _ = fcntl(to.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        pid = p; input = to.fileHandleForWriting; output = from.fileHandleForReading
        try? to.fileHandleForReading.close(); try? from.fileHandleForWriting.close()
        watch = DispatchSource.makeProcessSource(identifier: p, eventMask: .exit, queue: .global(qos: .userInitiated))
        watch.setEventHandler { [self] in _ = isRunning }; watch.resume()
    }
    /// Its number stays taken until this has noticed the end, so `stop` can't hit another program.
    var isRunning: Bool {
        ended.withLock { e in
            var s: Int32 = 0; if !e, waitpid(pid, &s, WNOHANG) != 0 { e = true; watch.cancel() }
            return !e
        }
    }
    func stop(_ signal: Int32) { ended.withLock { if !$0 { kill(pid, signal) } } }
}
