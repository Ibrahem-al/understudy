import AppKit
import ApplicationServices
import os

/// The connection to Backstage, which opens apps on an invisible display and sends them clicks and keys there.
///
/// The finished app uses the Backstage the user has installed, because only one at a time can have the invisible display.
/// Tests start a private copy of their own.
package final class Stage: @unchecked Sendable {
    private let process = Process(), home: URL, socketPath: String, isShared: Bool, lock = NSLock(), program: String, trusted: () -> Bool
    /// What we opened, with the moment each started: the number of a program that ended can be given to one of the user's.
    private var opened: [pid_t: Double] = [:]
    private var patience = 3.0

    /// The installed Backstage. Starts it, out of sight, when it isn't running.
    package init(installed app: String, socket: String? = nil, patience: Double = 3, trusted: @escaping () -> Bool = { Access.isAllowed }) throws {
        self.app = app
        home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Backstage")
        (socketPath, isShared, program) = (socket ?? home.path + "/backstage.sock", true, app + "/Contents/MacOS/backstage")
        self.patience = patience
        self.trusted = trusted
        try wake()
    }
    private let app: String
    /// Starts the installed Backstage when it isn't there: at first, and when it has been quit since.
    private func wake() throws {
        if (try? call("status", [:])) == nil {
            guard FileManager.default.fileExists(atPath: app) else { throw Failure("Backstage isn't installed, and without it Mac apps can't be used out of sight") }
            let c = NSWorkspace.OpenConfiguration()
            (c.activates, c.addsToRecentItems) = (false, false)
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c, completionHandler: nil)
            for _ in 0..<50 { usleep(100_000); if (try? call("status", [:])) != nil { break } }
        }
        guard let may = try call("status", [:])["permissions"] as? [String: Any], may["accessibility"] as? Bool == true else { throw Failure("Backstage needs the user's permission first: a click on its menu bar icon shows how") }
    }

    /// A private copy, for tests. `other` is where the installed one listens: only one at a time can have the invisible display.
    package init(app: String, other: String = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Backstage/backstage.sock").path) throws {
        self.app = app
        guard !Wire.answers(other) else { throw Failure("Backstage is already running, and a second one would take its display away; test when it is closed") }
        // An old build is missing fixes, such as the helper that ends its apps, without saying so.
        func changed(_ p: String) -> Date { ((try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date) ?? .distantPast }
        let sources = URL(fileURLWithPath: app).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources").path
        let newest = (FileManager.default.enumerator(atPath: sources)?.compactMap { $0 as? String } ?? []).filter { $0.hasSuffix(".swift") }.map { changed(sources + "/" + $0) }.max() ?? .distantPast
        guard changed(app + "/Contents/MacOS/backstage") >= newest else { throw Failure("the Backstage build is older than its code; run backstage/scripts/build.sh first") }
        home = URL(fileURLWithPath: "/tmp/understudy-\(getpid())")
        (socketPath, isShared, program, trusted) = (home.path + "/backstage.sock", false, app + "/Contents/MacOS/backstage", { Access.isAllowed })
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(#"{"adoptable": ["com.apple.TextEdit", "com.apple.Preview", "com.apple.calculator"], "autoGuard": []}"#.utf8).write(to: home.appendingPathComponent("settings.json"))
        process.executableURL = URL(fileURLWithPath: app + "/Contents/MacOS/backstage")
        process.arguments = ["serve"]
        process.environment = ProcessInfo.processInfo.environment.merging(["BACKSTAGE_HOME": home.path]) { $1 }
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try process.run()
        for _ in 0..<50 { usleep(100_000); if (try? call("status", [:])) != nil { return } }
        throw Failure("Backstage did not start")
    }

    package var pid: pid_t { process.processIdentifier }

    /// Reads an app that is out of sight: ourselves if we may, and otherwise through Backstage.
    func eyes(_ p: pid_t) -> Eyes { trusted() ? OwnEyes(p) : BackstageEyes(self, p) }
    private static let permission = "needs the user's permission first: System Settings › Privacy & Security › Accessibility, then switch on \(Home.name). Its menu can open that page"

    package func call(_ command: String, _ args: [String: Any]) throws -> [String: Any] { try Self.ask(socketPath, command, args) }
    private static func ask(_ socketPath: String, _ command: String, _ args: [String: Any]) throws -> [String: Any] {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(fd) }
        // Opening an app may take a minute. One that hangs for longer would keep its task, and those that wait for it, for ever.
        var on: Int32 = 1, limit = timeval(tv_sec: 90, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        for o in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(fd, SOL_SOCKET, o, &limit, socklen_t(MemoryLayout<timeval>.size)) }
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { b in for (i, c) in socketPath.utf8.prefix(b.count - 1).enumerated() { b[i] = c } }
        guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }) == 0 else { throw Failure("Backstage is not running") }
        Wire.write(fd, try JSONSerialization.data(withJSONObject: ["command": command, "args": args]) + [10])
        var d = Data(), chunk = [UInt8](repeating: 0, count: 65536)
        while d.last != 10 {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN { throw Failure("Backstage doesn't answer") }
            guard n > 0 else { break }
            d.append(contentsOf: chunk[0..<n])
        }
        guard let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Failure("Backstage closed the connection") }
        if let e = r["error"] as? String { throw Failure(e) }
        return r["result"] as? [String: Any] ?? [:]
    }

    /// macOS corrects what is typed: "two  spaces" becomes "Two. Spaces". This turns that off in the copy we open. The user's own settings stay.
    private static let exactText = ["NSAutomaticCapitalizationEnabled", "NSAutomaticPeriodSubstitutionEnabled", "NSAutomaticSpellingCorrectionEnabled", "NSAutomaticTextReplacementEnabled",
                                    "NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled", "NSAutomaticTextCompletionEnabled", "NSAutomaticInlinePredictionEnabled",
                                    "CorrectSpellingAutomatically", "SmartQuotes", "SmartDashes", "TextReplacement"].flatMap { ["-" + $0, "NO"] } // the last four are TextEdit's

    /// macOS ends its own apps when anything but macOS starts them ("Code Signature Invalid", with a crash message on the user's screen).
    /// So macOS starts a new, hidden copy, and Backstage takes that over before it shows a window.
    private func openApples(_ place: URL, files: [String]) throws -> pid_t {
        guard trusted() else { throw Failure("\(place.deletingPathExtension().lastPathComponent) belongs to macOS, and using it \(Self.permission)") }
        let c = NSWorkspace.OpenConfiguration(), done = DispatchSemaphore(value: 0)
        (c.activates, c.hides, c.addsToRecentItems, c.createsNewApplicationInstance, c.promptsUserIfNeeded) = (false, true, false, true, false)
        c.arguments = ["-ApplePersistenceIgnoreState", "YES"] + Self.exactText
        nonisolated(unsafe) var pid: pid_t = 0, problem = "it took too long"
        let finish: @Sendable (NSRunningApplication?, Error?) -> Void = { a, e in
            if let a { pid = a.processIdentifier; self.remember(pid) } else { problem = "\(e.map { $0.localizedDescription } ?? "?")" }
            done.signal()
        }
        if files.isEmpty { NSWorkspace.shared.openApplication(at: place, configuration: c, completionHandler: finish) }
        else { NSWorkspace.shared.open(files.map { URL(fileURLWithPath: $0) }, withApplicationAt: place, configuration: c, completionHandler: finish) }
        guard done.wait(timeout: .now() + 15) == .success, pid != 0 else { throw Failure("\(place.lastPathComponent) did not open: \(problem)") }
        // Without waiting for it to be ready: macOS doesn't always hide it, and then its first window would show on the user's screen.
        do {
            do { _ = try call("adopt", ["pid": Int(pid)]) }
            catch where isShared { throw Failure("\(place.deletingPathExtension().lastPathComponent) belongs to macOS, and the user has to allow such an app once, in Backstage's menu. Say so and finish (\(error))") }
            for _ in 0..<100 {
                let windows = try call("windows", [:])["windows"] as? [[String: Any]] ?? []
                if windows.contains(where: { ($0["pid"] as? NSNumber)?.int32Value == pid && $0["visible"] as? Bool == true }) { return pid }
                usleep(50_000)
            }
            throw Failure("\(place.lastPathComponent) showed no window on the invisible display")
        } catch { end(pid); throw error }
    }

    /// Every Roblox Studio on this Mac joins one server for agents (Studio's MCP), the user's own too. A copy that is kept from that port can't
    /// be mistaken for the user's, and the user's Studio and its settings aren't touched.
    private static let apart = "(version 1)(allow default)(deny network-outbound (remote ip \"localhost:13469\"))"
    /// Only tests change these.
    var find: (String) -> String? = { Rules.find($0).flatMap { Rules.isApp($0) ? $0 : nil } }, studio = "/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudio", shows: (pid_t) -> Bool = Hand.shows, saveTime = 5.0, loadTime = 60.0
    var starter = [(Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath().path, "become"]
    /// The program that has this place open, if it still runs. Studio writes that next to the file.
    fileprivate static func holder(of file: String) -> pid_t? {
        guard let l = try? String(contentsOfFile: file + ".lock", encoding: .utf8).split(separator: "\n"), let p = l.first.flatMap({ pid_t($0) }), started(p) != nil else { return nil }
        var path = [CChar](repeating: 0, count: 4096)
        proc_pidpath(p, &path, 4096)
        return String(cString: path).contains("RobloxStudio") ? p : nil
    }
    /// One of ours that didn't get to quit leaves its mark behind, next to the user's file.
    fileprivate static func unmark(_ file: String?, _ pid: pid_t) {
        guard let file, case let mark = (Rules.real(file) ?? file) + ".lock", started(pid) == nil, let l = try? String(contentsOfFile: mark, encoding: .utf8).split(separator: "\n").first, pid_t(l) == pid else { return }
        try? FileManager.default.removeItem(atPath: mark)
    }
    /// The files our own apps have open, with the start of the program: until that is gone, it may still save. Without a program it is just opening;
    /// two agents can ask for the same file at the same moment.
    private var files: [String: (pid: pid_t, began: Double)] = [:]
    private func claim(_ all: [String]) throws {
        try lock.withLock {
            for f in all { if let p = files[f], p.pid == 0 || Self.started(p.pid) == p.began { throw Failure("\((f as NSString).lastPathComponent) is open in another window here already, and two would overwrite each other's work. Use a copy of the file") } }
            for f in all { files[f] = (0, 0) }
        }
    }
    private func openStudio(_ named: String, onScreen: Bool, goesOn: () -> Bool) throws -> pid_t {
        let file = Rules.real(named) ?? named // Studio's own mark lies next to the file itself, not next to a link to it
        guard Self.holder(of: file) == nil else { throw Failure("this place is open in another Roblox Studio already, and two would overwrite each other's work. Use a copy of the file, or ask the user to close it there") }
        guard !onScreen || trusted() else { throw Failure("using the user's screen \(Self.permission)") }
        guard onScreen || FileManager.default.isExecutableFile(atPath: program) else { throw Failure("Backstage isn't installed, and without it Roblox Studio can't be used out of sight") }
        // Each of these programs turns into the next one, so the number stays.
        let (pid, runs) = try Self.spawn(["/usr/bin/sandbox-exec", "-p", Self.apart] + starter + [onScreen ? "-" : socketPath, studio, "-task", "EditFile", "-localPlaceFile", file])
        remember(pid)
        for _ in 0..<600 {
            guard goesOn() else { end(pid); throw Failure("it was stopped") }
            guard runs() else { throw Failure("Roblox Studio ended while it was starting") }
            let windows = onScreen ? [] : (try? call("windows", [:])["windows"]) as? [[String: Any]] ?? []
            if onScreen ? shows(pid) : windows.contains(where: { ($0["pid"] as? NSNumber)?.int32Value == pid && $0["visible"] as? Bool == true }) { return pid }
            usleep(100_000)
        }
        end(pid)
        throw Failure("Roblox Studio showed no window within a minute")
    }

    /// The last step before Studio, in a process of its own (`understudy become SOCKET PROGRAM …`): it has Backstage take it out of sight, unless
    /// SOCKET is "-", and turns into the program. macOS then sees Studio itself, which may read its folder in Documents. Started any other way,
    /// macOS asks the user in the name of whoever started it, and Studio hangs until they answer. Returns only when that failed.
    package static func become(_ a: [String]) -> Error {
        guard a.count > 1 else { return Failure("become needs a socket and a program") }
        do {
            var path = a[1]
            if a[0] != "-" {
                let plan = try ask(a[0], "attach", ["name": (path as NSString).lastPathComponent, "program": path])
                for (k, v) in plan["environment"] as? [String: String] ?? [:] { setenv(k, v, 1) }
                path = plan["path"] as? String ?? path
            }
            var how = try itself()
            defer { posix_spawnattr_destroy(&how) }
            posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETEXEC))
            var argv = ([path] + a.dropFirst(2)).map { strdup($0) } + [nil], pid: pid_t = 0
            return Failure("\(path) can't be started: \(String(cString: strerror(posix_spawn(&pid, path, nil, &how, &argv, environ))))")
        } catch { return error }
    }
    /// For a program that answers for itself when macOS asks who wants something.
    private static func itself() throws -> posix_spawnattr_t? {
        var how: posix_spawnattr_t?
        posix_spawnattr_init(&how)
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim"),
              unsafeBitCast(f, to: (@convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32).self)(&how, 1) == 0 else { throw Failure("Roblox Studio can't be started on its own on this version of macOS") }
        return how
    }
    /// Starts `line`. The second value says whether it still runs.
    private static func spawn(_ line: [String]) throws -> (pid_t, () -> Bool) {
        var how = try itself(), files: posix_spawn_file_actions_t?, all = sigset_t(), none = sigset_t(), pid: pid_t = 0
        posix_spawn_file_actions_init(&files)
        defer { posix_spawnattr_destroy(&how); posix_spawn_file_actions_destroy(&files) }
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&how, &all)
        posix_spawnattr_setsigmask(&how, &none)
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        for (n, mode) in [(Int32(0), O_RDONLY), (1, O_WRONLY), (2, O_WRONLY)] { posix_spawn_file_actions_addopen(&files, n, "/dev/null", mode, 0) }
        var argv = line.map { strdup($0) } + [nil], env = ProcessInfo.processInfo.environment.map { strdup("\($0)=\($1)") } + [nil]
        defer { (argv + env).forEach { free($0) } }
        let r = posix_spawn(&pid, line[0], &files, &how, &argv, &env)
        guard r == 0 else { throw Failure("Roblox Studio could not be started: \(String(cString: strerror(r)))") }
        let ended = OSAllocatedUnfairLock(initialState: false), child = pid
        Thread.detachNewThread { var s: Int32 = 0; while waitpid(child, &s, 0) == -1, errno == EINTR {}; ended.withLock { $0 = true } }
        return (pid, { !ended.withLock { $0 } })
    }

    package func open(_ target: String, files: [String], environment: [String: String], onScreen: Bool = false, goesOn: () -> Bool = { true }) throws -> pid_t {
        let all = files.map { Rules.real($0) ?? $0 }
        try claim(all)
        do {
            let p = try start(target, files: files, environment: environment, onScreen: onScreen, goesOn: goesOn)
            lock.withLock { for f in all { self.files[f] = (p, opened[p] ?? 0) } }
            return p
        } catch { lock.withLock { for f in all { self.files[f] = nil } }; throw error }
    }
    private func start(_ target: String, files: [String], environment: [String: String], onScreen: Bool, goesOn: () -> Bool) throws -> pid_t {
        if isShared, !onScreen { try wake() }
        if Rules.isStudio(target) {
            guard let f = files.first else { throw Failure("Roblox Studio needs a local place") }
            return try openStudio(f, onScreen: onScreen, goesOn: goesOn)
        }
        guard !onScreen else { throw Failure("only Roblox Studio can be moved to the user's screen") }
        let begun = Date().timeIntervalSince1970
        guard let place = find(target) else { throw Failure("there is no app \"\(target)\"; give its full path") }
        // A path was looked up before it was judged. When it leads elsewhere now, nobody has judged that.
        guard !target.hasPrefix("/") || place == target else { throw Failure("something else is at \(target) now") }
        if place.hasPrefix("/System/") {
            let apples = URL(fileURLWithPath: place), id = Bundle(url: apples)?.bundleIdentifier, ours = Set(lock.withLock { opened.keys.map { $0 } })
            // A second copy would work on the same notes or calendar as the user's.
            if isShared, NSWorkspace.shared.runningApplications.contains(where: { !ours.contains($0.processIdentifier) && ($0.bundleIdentifier == id && id != nil || $0.bundleURL.flatMap { Rules.real($0.path) } == place) }) { throw Failure("the user has \(target) open themselves, so it can't be used out of sight now. Say so and finish") }
            return try openApples(apples, files: files)
        }
        let r = try call("open", ["target": place, "files": files, "environment": environment, "timeout": 20])
        guard let p = (r["pid"] as? NSNumber)?.int32Value else { throw Failure("\(target) did not open") }
        // One that was running before is the user's, and would be ended with the task.
        guard let t = Self.started(p), t > begun - 1 else { throw Failure("\(target) is open already, and that copy belongs to the user") }
        remember(p)
        return p
    }

    /// When a program started, or nil when it is gone.
    private static func started(_ p: pid_t) -> Double? {
        var i = proc_bsdinfo()
        guard proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, i.pbi_status != UInt32(SZOMB) else { return nil }
        return Double(i.pbi_start_tvsec) + Double(i.pbi_start_tvusec) / 1e6
    }
    private func remember(_ p: pid_t) { if let t = Self.started(p) { lock.withLock { opened[p] = t } } }

    /// Asks an app we opened to quit. True when it is gone.
    func leave(_ p: pid_t, extra: Double = 1) -> Bool {
        guard let t = lock.withLock({ opened[p] }), Self.started(p) == t else { return true }
        if (try? call("close", ["pid": Int(p)])) == nil { NSRunningApplication(processIdentifier: p)?.terminate() }
        let end = Date().addingTimeInterval(patience * extra)
        while Date() < end, Self.started(p) == t { usleep(50_000) }
        return Self.started(p) != t
    }

    /// Never leaves an app behind, and never ends one that we didn't open. Through the installed Backstage an app is asked to quit first.
    /// `asks` false: at once, for one that has only just opened and has nothing to save.
    package func end(_ p: pid_t, asks: Bool = true) {
        guard let t = lock.withLock({ opened.removeValue(forKey: p) }), Self.started(p) == t else { return }
        defer { for _ in 0..<40 where !asks && Self.started(p) == t { usleep(50_000) } }
        if isShared, asks {
            if (try? call("close", ["pid": Int(p)])) == nil { NSRunningApplication(processIdentifier: p)?.terminate() }
            let end = Date().addingTimeInterval(patience)
            while Date() < end, Self.started(p) == t { usleep(50_000) }
        }
        if Self.started(p) == t { kill(p, SIGKILL) }
    }
    package func shutDown() {
        patience = min(patience, 0.5)
        for p in lock.withLock({ Array(opened.keys) }) { end(p) }
        guard !isShared else { return } // it isn't ours
        process.terminate()
        process.waitUntilExit()
        try? FileManager.default.removeItem(at: home)
    }
}

/// An app, read through its accessibility tree: hidden, for a turn on the user's screen, or one of the user's own for a task of theirs.
package final class AppSurface: Surface, @unchecked Sendable {
    package let pid: pid_t
    let name: String, path: String
    /// Keeps it out of sight. None for the user's own.
    private let stage: Stage?
    /// The user's own app, open in front of them. It is never ended or saved from here.
    package let isTheirs: Bool
    private let pass: Pass?
    /// What has to be put back in the user's own app at the end.
    var atEnd: @Sendable () -> Void = {}
    private let eyes: Eyes
    private var ids: [Piece: Int] = [:], elements: [Int: Piece] = [:]
    private var origin = CGPoint.zero // of the main window
    private var file: String? // remembered, because a busy app may not answer later
    /// Its buttons can answer that they were pressed and do nothing, so they get a real click.
    private let isStudio: Bool
    private let hand: Hand?, reach: Reach
    /// Whether anything was done since the last save.
    private var changed = false

    /// With a `pass` it opens on the user's screen, for as long as that lasts.
    package init(stage: Stage, target: String, files: [String] = [], environment: [String: String] = [:], pass: Pass? = nil, goesOn wanted: () -> Bool = { true }) throws {
        (self.stage, isTheirs, self.pass) = (stage, false, pass)
        let before = Hand.Before.now
        let n = ((target as NSString).lastPathComponent as NSString).deletingPathExtension
        isStudio = Rules.isStudio(target)
        path = target
        name = isStudio ? "Roblox Studio" : n
        func goesOn() -> Bool { wanted() && !(pass?.isOver ?? false) }
        var p: pid_t, sees: Eyes, tries = 0
        while true {
            p = try stage.open(target, files: files, environment: environment, onScreen: pass != nil, goesOn: goesOn)
            sees = pass == nil ? stage.eyes(p) : OwnEyes(p)
            tries += 1
            guard isStudio, !Self.load(files.first, sees, p, stage, goesOn), pass == nil, tries < 4, goesOn() else { break }
            stage.end(p, asks: false)
            Stage.unmark(files.first, p)
        }
        pid = p
        eyes = sees
        hand = pass.map { Hand(pid: p, pass: $0, before: before) }
        reach = hand ?? stage
        file = isStudio ? files.first : document()
        if let pass { _ = Hand.bringForward(p, for: pass) }
    }

    /// One that is open on the user's screen. `pass` ends with the task, and pauses while the user has the mouse or the keyboard.
    package convenience init(theirs pid: pid_t, path: String, pass: Pass) {
        let hand = Hand(pid: pid, pass: pass, before: .now, isTheirs: true)
        self.init(theirs: pid, path: path, pass: pass, eyes: OwnEyes(pid), hand: hand, reach: hand)
    }
    /// For a trial: a hidden app of ours stands in for one of theirs.
    package convenience init(hidden pid: pid_t, path: String, pass: Pass, stage: Stage) { self.init(theirs: pid, path: path, pass: pass, eyes: BackstageEyes(stage, pid), hand: nil, reach: stage) }
    init(theirs pid: pid_t, path: String, pass: Pass, eyes: Eyes, hand: Hand?, reach: Reach) {
        (stage, isTheirs, self.pid, self.pass, self.eyes, self.hand, self.reach) = (nil, true, pid, pass, eyes, hand, reach)
        isStudio = Rules.isStudio(path)
        self.path = path
        name = isStudio ? "Roblox Studio" : ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        pass.begin()
    }

    /// Studio shows a window long before the place is in it, and doesn't answer in between. A question at the start can keep it from getting there;
    /// then it goes on, and the agent has to look. False when Studio has come up with the note that an old place gets new lighting. Out of sight that
    /// takes no click and no key, and blocks everything else, but it comes in only one of about four starts with the same place.
    private static func load(_ file: String?, _ eyes: Eyes, _ pid: pid_t, _ stage: Stage, _ goesOn: () -> Bool) -> Bool {
        let begun = Date(), end = begun.addingTimeInterval(stage.loadTime), path = file.map { Rules.real($0) ?? $0 } ?? "", name = (path as NSString).lastPathComponent
        // Asked for its windows before it has opened the place, Studio never opens it. Its mark next to the file tells without asking.
        while Date() < min(end, begun.addingTimeInterval(20)), goesOn(), Stage.holder(of: path) != pid { usleep(100_000) }
        if goesOn() { usleep(UInt32(min(stage.loadTime, 1.5) * 1e6)) }
        while Date() < end, goesOn() {
            if let (windows, read) = try? eyes.look(), windows.contains(where: { read($0).title.contains(name) }), commandBar(windows, read) != nil {
                usleep(500_000)
                return (try? eyes.look()).map { now in !now.windows.contains { now.read($0).title == "Lighting Technology Migration" } } ?? true
            }
            usleep(500_000)
        }
        return true
    }
    /// The field next to the button that runs a command. Studio gives it no name.
    private static func commandBar(_ windows: [Piece], _ read: (Piece) -> Node) -> Piece? {
        var left = Array(windows.reversed()), field: Piece?, count = 0
        while count < 700, let p = left.popLast() {
            let n = read(p)
            count += 1
            if n.role == "AXTextArea" { field = p }
            if n.role == "AXButton", n.detail.hasPrefix("Execute command"), field != nil { return field }
            left += n.children.reversed()
        }
        return nil
    }
    /// All at once, because each question to another app takes time. Studio keeps still for moments, such as when a play test starts.
    private func glance() throws -> (windows: [Piece], read: (Piece) -> Node) {
        let end = Date().addingTimeInterval(min(stage?.loadTime ?? 8, 8))
        while true {
            do { return try eyes.look() } catch { guard isStudio, Date() < end, refusal == nil else { throw error } }
            usleep(200_000)
        }
    }

    private func read(_ e: Piece) -> Node { eyes.read(e) }

    private func id(_ e: Piece) -> Int {
        if let i = ids[e] { return i }
        let i = ids.count + 1
        ids[e] = i
        elements[i] = e
        return i
    }

    private static let controls: [String: String] = ["AXButton": "button", "AXCheckBox": "checkbox", "AXRadioButton": "radio", "AXPopUpButton": "select", "AXMenuButton": "menu button", "AXTextField": "field", "AXTextArea": "field", "AXComboBox": "field",
                                                     "AXSlider": "slider", "AXLink": "link", "AXMenuItem": "menu item", "AXDisclosureTriangle": "disclosure", "AXIncrementor": "stepper", "AXRow": "row", "AXWindow": "window"]
    /// So many parts of a window are read, and the window that had more than that.
    static let most = 700
    private var big: Piece?, scrollValues: [Double] = []
    /// How much of a text is shown.
    static let shown = 3000
    private static func cut(_ s: String) -> String { s.count > shown ? s.prefix(shown) + "… (cut here: the first \(shown) of \(s.count) characters)" : s }
    private static let skipped: Set<String> = ["AXScrollBar", "AXSplitter", "AXGrowArea", "AXRuler", "AXMenuBar", "AXValueIndicator", "AXColumn"]
    private static let windowButtons: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"]

    private func texts(_ e: Piece, _ depth: Int = 0, _ look: ((Piece) -> Node)? = nil) -> [String] {
        let n = (look ?? read)(e), v = Self.told(n), own = !v.isEmpty ? v : n.title.isEmpty ? n.detail : n.title
        return (own.isEmpty ? [] : [own]) + (depth < 5 ? n.children.flatMap { texts($0, depth + 1, look) } : [])
    }

    /// The text that is in it. What a field for a password or for card details holds is only shown as dots, as on a web page.
    private static func told(_ n: Node) -> String {
        guard let v = n.value as? String, !v.isEmpty else { return "" }
        return n.subrole == "AXSecureTextField" || fields.contains(n.role) && [n.title, n.detail, n.help].contains(where: Rules.isCard) ? "•••" : v
    }

    /// The user has quit it, or it has quit by itself.
    var hasQuit: Bool { isTheirs && kill(pid, 0) != 0 && errno == ESRCH }

    private func look() throws -> View {
        if hasQuit { throw Quit(name: name) }
        var v = View(), count = 0
        scrollValues = []
        let (windows, read) = try glance(), bar = isStudio ? Self.commandBar(windows, read) : nil
        var list = windows.map { ($0, read($0)) }.sorted { $0.1.frame.width * $0.1.frame.height > $1.1.frame.width * $1.1.frame.height }, others: [(Piece, Node)] = []
        // Of the user's own app only what they have in front of them, with its dialogs and panels. Of its other windows only the names.
        if isTheirs, let f = (eyes.get(nil, kAXFocusedWindowAttribute) ?? eyes.get(nil, kAXMainWindowAttribute) ?? windows.first) as? Piece, let i = list.firstIndex(where: { $0.0 == f }) {
            let front = list.remove(at: i)
            others = list.filter { $0.1.subrole == "AXStandardWindow" }
            list = [front] + list.filter { $0.1.subrole != "AXStandardWindow" }
        }
        origin = list.first?.1.frame.origin ?? .zero
        // A window that holds too much is read the way they see it: without what is scrolled away, and what has the keyboard comes first.
        var isBig = big != nil && big == list.first?.0, isCut = false, way: Set<Piece> = []
        /// The part of a long row of things that begins where the window does. They lie in order, one way or the other, and few of them are looked at to find it.
        func near(_ all: [Piece], _ seen: CGRect) -> [Piece] {
            // Some have no size, such as the day between two messages, or a row that isn't loaded. Then the nearest one that has a size tells.
            func place(_ i: Int) -> CGRect? {
                for d in 0..<10 { for j in d == 0 ? [i] : [i + d, i - d] where all.indices.contains(j) { let f = read(all[j]).frame; if !f.isEmpty { return f } } }
                return nil
            }
            if let first = place(0), let last = place(all.count - 1) {
                let isDown = first.midY <= last.midY
                func isBefore(_ f: CGRect) -> Bool { isDown ? f.maxY <= seen.minY : f.minY >= seen.maxY }
                func isAfter(_ f: CGRect) -> Bool { isDown ? f.minY >= seen.maxY : f.maxY <= seen.minY }
                var from = 0, to = all.count
                while from < to { let mid = (from + to) / 2; if place(mid).map(isBefore) ?? false { from = mid + 1 } else { to = mid } }
                var there: [Piece] = [], isThere = false
                for p in all[max(from - 10, 0)..<min(from + Self.most, all.count)] {
                    let f = read(p).frame
                    if !f.isEmpty { if isAfter(f) { break }; if f.intersects(seen) { isThere = true } }
                    there.append(p)
                }
                if isThere { return there }
            }
            // Only what is in sight may be loaded, and nothing at the ends. So look for one that can be seen, and take those around it.
            func isIn(_ i: Int) -> Bool { let f = read(all[i]).frame; return !f.isEmpty && f.intersects(seen) }
            if let i = (Array(all.indices.suffix(8)) + Array(stride(from: 0, to: all.count, by: max(all.count / 1000, 5)))).first(where: isIn) {
                // They can scroll away in the middle of this.
                let some = (max(i - 200, 0)..<min(i + 200, all.count)).filter(isIn)
                if let a = some.first, let b = some.last { return Array(all[a...b]) }
            }
            // Their places don't tell. Then both ends, because a chat begins at one of them, and no more than there is room for: the newest must not be what is cut off.
            let room = Self.most - count - 10
            guard room > 0 else { return [] }
            func size(_ p: Piece) -> Int { var left = [p], n = 0; while n < room, let q = left.popLast() { let c = read(q); n += 1; if c.role != "AXRow" { left += c.children } }; return n }
            func some(_ rows: [Piece], _ room: Int) -> [Piece] { var n = 0; return Array(rows.prefix { n += size($0); return n <= room }) }
            let last = some(all.reversed(), room * 3 / 4)
            return some(all.dropLast(last.count), room / 4) + last.reversed()
        }
        /// What of these is to be read. A long list says itself which of its rows can be seen.
        func parts(_ e: Piece, _ n: Node, _ all: [Piece], _ seen: CGRect) -> [(Piece, Node)] {
            guard isBig else { return all.prefix(max(Self.most - count, 0) + 1).map { ($0, read($0)) } }
            var some = all
            if all.count > 40, ["AXTable", "AXOutline", "AXList", "AXBrowser"].contains(n.role), let rows = ["AXVisibleRows", "AXVisibleChildren"].lazy.compactMap({ [eyes] in eyes.get(e, $0) as? [Piece] }).first(where: { !$0.isEmpty }) { some = rows + all.filter(way.contains).filter { !rows.contains($0) } }
            if some.count > Self.most { isCut = true; some = way.isEmpty ? near(some, seen) : some.filter(way.contains) + near(some, seen).filter { !way.contains($0) } }
            return (some.filter(way.contains) + some.filter { !way.contains($0) }).prefix(Self.most).compactMap { p in
                let c = read(p)
                return way.contains(p) || c.frame.isEmpty || c.frame.intersects(seen) ? (p, c) : nil
            }
        }
        func walk(_ e: Piece, _ n: Node, _ depth: Int, _ seen: CGRect) {
            if n.role == "AXScrollBar", let num = (n.value as? NSNumber)?.doubleValue, num.isFinite { scrollValues.append(num); return }
            count += 1
            guard count < Self.most else { isCut = true; return }
            guard depth < 40, !Self.skipped.contains(n.role), !Self.windowButtons.contains(n.subrole) else { return }
            let seen = n.role == "AXScrollArea" && !n.frame.isEmpty ? seen.intersection(n.frame) : seen
            let label = e == bar ? "Command bar" : [n.title, n.detail, n.help].first { !$0.isEmpty } ?? "", pad = String(repeating: " ", count: min(depth / 2, 6))
            if n.role == "AXSheet" || n.subrole == "AXDialog" { v.lines.append("\(pad)-- dialog on top --") }
            if n.role != "AXWindow", let kind = Self.controls[n.role] {
                let i = id(e)
                var line = "\(pad)[\(i) \(kind)", inside: [Piece] = n.children, named = !label.isEmpty
                if n.role == "AXRow" { let t = texts(e, 0, read).joined(separator: " | "); line += " \"\(t.prefix(200))\""; named = !t.isEmpty; inside = [] }
                else if !label.isEmpty { line += " \"\(label.prefix(90))\"" }
                switch n.role {
                case "AXCheckBox", "AXRadioButton": line += (n.value as? NSNumber)?.boolValue == true ? " (on)" : " (off)"
                case "AXTextField", "AXTextArea", "AXComboBox", "AXPopUpButton": line += " = \"\(Self.cut(Self.told(n)).replacingOccurrences(of: "\n", with: "\\n"))\""; named = true; if n.role != "AXPopUpButton" { inside = [] }
                case "AXSlider", "AXIncrementor": line += " = \((n.value as? NSNumber)?.stringValue ?? "?")"
                default: break
                }
                if n.selected { line += " (selected)" }
                if !n.enabled { line += " (disabled)" }
                let f = n.frame.offsetBy(dx: -origin.x, dy: -origin.y)
                if !named, f.midX.isFinite, f.midY.isFinite, abs(f.midX) < 1e5, abs(f.midY) < 1e5 { line += " (no label, at \(Int(f.midX)),\(Int(f.midY)))" }
                v.lines.append(line + "]")
                v.items.append(Item(id: i, rect: f, named: named))
                for (c, m) in parts(e, n, inside, seen) { walk(c, m, depth + 1, seen) }
                return
            }
            if n.role == "AXStaticText" || n.role == "AXHeading" { let t = (n.value as? String) ?? label; if !t.isEmpty { v.lines.append(pad + Self.cut(t)) } }
            else if n.role == "AXImage", !label.isEmpty { v.lines.append("\(pad)(picture: \(label.prefix(90)))") }
            for (c, m) in parts(e, n, n.children, seen) { walk(c, m, depth + 1, seen) }
        }
        func walk() {
            for (e, n) in list { v.lines.append("Window \"\(n.title)\""); walk(e, n, 0, isBig && !n.frame.isEmpty ? n.frame : CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)) }
        }
        if !isBig { walk() }
        if isBig || isCut, let first = list.first?.0 {
            (big, isBig, isCut, count, v.lines, v.items, scrollValues) = (first, true, false, 0, [], [], [])
            var up = eyes.get(nil, kAXFocusedUIElementAttribute) as? Piece
            while let p = up, way.count < 40, way.insert(p).inserted { up = eyes.get(p, kAXParentAttribute) as? Piece }
            walk()
            v.lines.append("(This window holds more than can be read at once. \(isCut ? "Only a part of what is on show is listed here" : "Only what is on show is listed here"), so something can be there that this list doesn't have. Scroll, or use the app's own search, to get to the rest.)")
        }
        if list.isEmpty { v.lines.append("(no open window)") }
        if (eyes as? OwnEyes)?.isStuck == true { throw Busy(name: name) }
        if !others.isEmpty { v.lines += ["Its other windows, by name only. Click one to bring it to the front:"] + others.prefix(20).map { "[\(id($0.0)) window \"\($0.1.title.prefix(120))\"]" } }
        return v
    }

    /// One after the other: an agent can ask for several things at once, and they share the numbers of the controls.
    private let queue = DispatchQueue(label: "understudy.app")
    private func off<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result(catching: body)) } }
    }
    /// Set when the window is closed or stopped. An action that is under way ends there.
    private let gone = OSAllocatedUnfairLock(initialState: false)
    /// Why nothing more may be pressed, or nil. Asked again after every wait inside an action.
    private var refusal: String? { hand?.refusal ?? (gone.withLock { $0 } ? "it was stopped" : nil) }

    package func view() async throws -> View { try await off { [self] in Box(try look()) }.value }
    private struct Box: @unchecked Sendable { let value: View; init(_ v: View) { value = v } }

    package func settle() async throws {
        try await off { [self] in
            let end = Date().addingTimeInterval(0.8)
            var last = try look().lines, same = 0
            while Date() < end {
                usleep(30_000)
                let now = try look().lines
                same = now == last ? same + 1 : 0
                if same >= 2 { return }
                last = now
            }
        }
    }

    package func act(_ a: Action) async throws -> String? {
        // A task that was stopped is cancelled, and its windows are closed only after that. Until then nothing more may be pressed either.
        try await withTaskCancellationHandler { try await doIt(a) } onCancel: { halt() }
    }
    private func doIt(_ a: Action) async throws -> String? {
        try await off { [self] in
            let isSave = a.kind == "key" && ["cmd+s", "command+s"].contains((a.text ?? "").lowercased().replacingOccurrences(of: " ", with: ""))
            if let no = refusal { return no }
            if !isSave { changed = true }
            let wrong = try perform(a)
            if isSave, wrong == nil { changed = false }
            return wrong
        }
    }

    package var place: String { name }

    /// The text of the dialog a control is in, such as "notes.txt already exists".
    private func sheet(of e: Piece) -> String {
        var p = e
        for _ in 0..<8 {
            let n = read(p)
            if n.role == "AXSheet" || n.subrole == "AXDialog" { return String(texts(p).joined(separator: " ").prefix(1500)) }
            guard let up = eyes.get(p, kAXParentAttribute) as? Piece else { break }
            p = up
        }
        return ""
    }
    package var link: String? { nil }
    package var isApp: Bool { true }
    package var isTheirApp: Bool { isTheirs }
    func sight() -> @MainActor () -> Bool { { [pid] in NSWorkspace.shared.frontmostApplication?.processIdentifier == pid } }
    package var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    /// Brings it to the front again, also after the task is over.
    func again() -> @MainActor () async -> Bool { { [pid] in await Task.detached { Hand.bringForward(pid) }.value } }

    /// The button that Return presses, in the dialog or window this is in, and that window.
    private func defaultButton(of e: Piece?) -> (name: String, window: Piece)? {
        guard let up = (e.map { eyes.get($0, kAXTopLevelUIElementAttribute) ?? eyes.get($0, kAXWindowAttribute) } ?? eyes.get(nil, kAXFocusedWindowAttribute)) as? Piece, let button = eyes.get(up, kAXDefaultButtonAttribute) as? Piece else { return nil }
        let n = read(button)
        return (n.title.isEmpty ? n.detail : n.title, up)
    }

    /// Whether Return is a part of a step, or can be the next one after a yes for the field.
    private func isReturn(_ a: Action) -> Bool {
        switch a.kind {
        case "set": false // in a field with one line it is only put in
        case "type": a.text?.contains(where: \.isNewline) == true
        case "key": Rules.keys(a.text ?? "").key == "return"
        default: true
        }
    }
    /// Fields with one line, and what else sends a form when Return is pressed on it. The names of fields for numbers, dates and times are those of Chromium and WebKit.
    private static let lines: Set<String> = ["AXTextField", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXIncrementor", "AXDateField", "AXTimeField", "AXDateTimeArea"]
    /// What is in these belongs to one of their rows.
    private static let lists: Set<String> = ["AXList", "AXTable", "AXOutline", "AXBrowser", "AXRow", "AXMenu"]
    /// In a page inside of an app, such as one built with Electron, nothing says which button Return presses. It can be any one of the same form or dialog, and without such a box
    /// one of the next three in its part of the page. Only one that needs a yes counts. A field for a search has none.
    private func mayPress(_ e: Piece, _ n: Node, _ label: String) -> String? {
        guard Self.lines.contains(n.role), n.subrole != "AXSearchField", !Rules.searches(label) else { return nil }
        // Its boxes, the forms and dialogs among them, and otherwise the nearest named part.
        var path = [e], forms: [Int] = [], part: Int?, isPage = false, isDialog = false
        while !isPage, path.count <= 100, let up = eyes.get(path.last!, kAXParentAttribute) as? Piece, case let n = read(up), !["", "AXWindow", "AXApplication"].contains(n.role) {
            path.append(up)
            isPage = n.role == "AXWebArea"
            if n.subrole == "AXLandmarkSearch", !isDialog { return nil }
            isDialog = isDialog || n.subrole.contains("Dialog")
            if n.subrole == "AXLandmarkForm" || n.subrole.contains("Dialog") { forms.append(path.count) } else if n.subrole.hasPrefix("AXLandmark") { part = part ?? path.count }
        }
        // So deep in other boxes that nobody knows what is around it.
        guard isPage else { return path.count > 100 ? "" : nil }
        var count = 0
        func name(_ n: Node) -> String { [n.title, n.detail, n.help].first { !$0.isEmpty } ?? "" }
        func buttons(_ all: some Sequence<Piece>, _ most: Int = .max) -> [String] {
            var left = Array(all.reversed()), names: [String] = []
            while names.count < most, count < 200, let p = left.popLast() {
                let n = read(p)
                count += 1
                if n.role == "AXButton" { if !name(n).isEmpty { names.append(name(n)) } } else if !Self.lists.contains(n.role) { left += n.children.reversed() }
            }
            return names
        }
        guard !forms.isEmpty else {
            var names: [String] = []
            for (inner, outer) in zip(path, path.prefix(part ?? path.count).dropFirst()) {
                let n = read(outer)
                if n.role == "AXRow" || !Self.lists.contains(n.role) { names += buttons(n.children.drop { $0 != inner }.dropFirst(), 3 - names.count) }
            }
            return Rules.risky(names)
        }
        /// As with the others, no more than 200 are read, because a table can have thousands of rows.
        func next(_ p: Piece) -> Node? {
            guard count < 200 else { return nil }
            count += 1
            return read(p)
        }
        /// All buttons in there. Of a list that isn't the field's own, rows that have the same button are things in a list, and what is in them is for those.
        func all(in n: Node) -> [String] {
            if n.role == "AXButton" { return name(n).isEmpty ? [] : [name(n)] }
            guard !Self.skipped.contains(n.role) else { return [] }
            let each = n.children.map { next($0).map(all) ?? [] }
            guard Self.lists.contains(n.role), n.role != "AXRow" else { return each.flatMap { $0 } }
            let again = Rules.repeated(each)
            return each.filter { again.isDisjoint(with: $0) }.flatMap { $0 }
        }
        func inLists(_ n: Node) -> [String] {
            if n.role == "AXButton" || Self.skipped.contains(n.role) { return [] }
            return Self.lists.contains(n.role) ? all(in: n) : n.children.flatMap { next($0).map(inLists) ?? [] }
        }
        for end in forms {
            // Of each box what comes after the field, and what is before it.
            let around = zip(path, path.prefix(end).dropFirst()).map { inner, outer in let n = read(outer); return (n.role, Array(n.children.drop { $0 != inner }.dropFirst()), Array(n.children.prefix { $0 != inner })) }
            count = 0
            let names = around.flatMap { buttons($0.1) } + around.flatMap { buttons($0.2) }
            if let s = Rules.risky(names, inForm: true) { return s }
            // A form can be laid out as a list or a table. That only counts when nothing beside it takes what is in the field, and it is read only when there was an end to the others.
            if count < 200, !names.contains(where: { Rules.takes($0, alone: true) }) {
                count = 0
                for (role, after, before) in around {
                    // In the field's own one the other rows belong to the form as well, but where several have Delete it is for each of them. In another one only what costs money counts.
                    var rows: [[String]] = [], others: [String] = []
                    for p in after + before {
                        guard let n = next(p) else { break }
                        if n.role == "AXRow", role != "AXRow", Self.lists.contains(role) { rows.append(all(in: n)) } else { others += inLists(n) }
                    }
                    // Of what isn't read to its end nobody knows whether it is a list of things.
                    guard count < 200 else { break }
                    let again = Rules.repeated(rows)
                    if let s = Rules.risky(rows.flatMap { $0 }.filter { !again.contains($0) || Rules.risk($0)?.kind != .delete }, inForm: true) { return s }
                    if let s = others.first(where: { Rules.risk($0)?.kind == .pay }) { return s }
                }
            }
            // A form can have its buttons outside, in the dialog it is in.
            guard names.allSatisfy(Rules.isAside) else { return nil }
        }
        return nil
    }

    package func about(_ a: Action) async throws -> Control? {
        try await off { [self] in
            // Return may press a window's button even when nothing in it says that it has the keyboard.
            guard let e = piece(a) else {
                guard ["type", "key"].contains(a.kind), a.id == nil, let d = defaultButton(of: nil) else { return nil }
                return Control(submits: d.name, around: String(texts(d.window).joined(separator: " ").prefix(1500)))
            }
            let n = read(e), label = [n.title, n.detail, n.help].first { !$0.isEmpty } ?? "", box = sheet(of: e)
            let isField = Self.fields.contains(n.role)
            var c = Control(role: Self.controls[n.role] ?? "", name: label, secret: n.subrole == "AXSecureTextField", card: isField && Rules.isCard(label), message: isField && Rules.isMessage(label, app: name),
                           submits: isField || ["type", "key"].contains(a.kind) ? defaultButton(of: e)?.name : nil, around: box, isInDialog: !box.isEmpty)
            if c.submits == nil, isField || ["type", "key"].contains(a.kind), isReturn(a), let s = mayPress(e, n, label) { (c.submits, c.isGuess) = (s, true) }
            c.isOld = !isWhole || old.contains(e)
            return c
        }
    }
    /// What was in the windows when they were last marked, and whether that was all.
    private var old: Set<Piece> = [], isWhole = true
    package func mark() async throws -> View {
        try await off { [self] in
            let (windows, read) = try glance()
            var left = windows
            old = []
            while old.count < 700, let p = left.popLast() { if old.insert(p).inserted { left += read(p).children } }
            isWhole = left.isEmpty && old.count < 700
            return Box(try look())
        }.value
    }
    private static let fields: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    private static let large: Set<String> = ["", "AXWindow", "AXSheet", "AXApplication", "AXTable", "AXOutline", "AXList", "AXBrowser", "AXScrollArea", "AXSplitGroup", "AXWebArea"]
    /// What a step is about: by its number, by its place, or what has the keyboard.
    private func piece(_ a: Action) -> Piece? {
        if let i = a.id, let e = elements[i] { return e }
        if a.id == nil, ["type", "key"].contains(a.kind) { return focused() }
        return a.x.flatMap { x in a.y.flatMap { at(CGPoint(x: origin.x + x, y: origin.y + $0)) } }
    }
    /// The control there. macOS may name the text or the symbol on a button, and that says less.
    private func at(_ p: CGPoint) -> Piece? {
        guard let there = eyes.at(p) else { return nil }
        var e = there
        for _ in 0..<4 {
            let r = read(e).role
            // A row says less than what is in it.
            if Self.controls[r] != nil { return ["AXWindow", "AXRow"].contains(r) ? there : e }
            guard !Self.large.contains(r), let up = eyes.get(e, kAXParentAttribute) as? Piece else { break }
            e = up
        }
        return there
    }
    package func under(_ a: Action) async throws -> (isDrop: Bool, text: String)? {
        guard isTheirs else { return nil }
        if a.kind == "drag", let x = a.toX, let y = a.toY {
            return try await off { [self] in
                guard let e = at(CGPoint(x: origin.x + x, y: origin.y + y)), case let n = read(e) else { return (true, "") }
                let all = [n.title, n.detail, n.help] + (Self.large.contains(n.role) ? [] : texts(e))
                return (true, String(all.enumerated().filter { !$0.element.isEmpty && all.firstIndex(of: $0.element) == $0.offset }.map(\.element).joined(separator: " ").prefix(300)))
            }
        }
        return Rules.isFinder(path) && Rules.opens(a) ? (false, try await row(a)) : nil
    }
    /// The row or box a control belongs to: the smallest one that says more than its buttons do, and then as much as belongs to this control alone.
    package func row(_ a: Action) async throws -> String {
        try await off { [self] in
            let found = piece(a) ?? (a.kind == "menu" ? focused() : nil)
            // With nothing in it that has the keyboard, Return is for the window's own button.
            guard var p = found ?? (a.id == nil && ["type", "key"].contains(a.kind) ? defaultButton(of: nil)?.window : nil) ?? (a.kind == "menu" ? eyes.get(nil, kAXFocusedWindowAttribute) as? Piece : nil) else { return "" }
            let seen = try glance().read
            func node(_ p: Piece) -> Node { let n = seen(p); return n.role.isEmpty ? read(p) : n }
            func words(_ n: Node) -> String { [n.title, n.detail, Self.told(n)].filter { !$0.isEmpty }.joined(separator: " ") }
            let me = p, mine = node(me)
            /// All of its text, whether some of that is outside of controls, and whether there is another control like this one.
            func told(_ p: Piece) -> (text: String, isBare: Bool, hasTwin: Bool) {
                var out: [String] = [], left = [(p, false)], count = 0, isBare = false, hasTwin = false
                while count < 400, let (x, isInside) = left.popLast() {
                    let n = node(x), t = n.subrole == "AXSecureTextField" ? "" : words(n), isControl = isInside || !["", "row", "field"].contains(Self.controls[n.role] ?? "")
                    count += 1
                    if !t.isEmpty { out.append(t); if !isControl { isBare = true } }
                    if x != me, n.role == mine.role, n.title == mine.title, n.detail == mine.detail, n.help == mine.help { hasTwin = true }
                    left += n.children.reversed().map { ($0, isControl) }
                }
                return (Words.timeless(String(out.joined(separator: " ").prefix(3000))), isBare, hasTwin)
            }
            if found == nil || mine.role == "AXRow" { return told(p).text }
            // In a dialog it is the dialog.
            var box: Piece? = p
            for _ in 0..<12 {
                guard let b = box, case let n = node(b), !n.role.isEmpty else { break }
                if n.role == "AXSheet" || n.subrole.contains("Dialog") { let t = told(b).text; if t.count <= 1500 { return t }; break }
                box = eyes.get(b, kAXParentAttribute) as? Piece
            }
            // With a list in front of the keys it is about what is selected there.
            if ["AXTable", "AXOutline", "AXList", "AXBrowser"].contains(mine.role) {
                let rows = eyes.get(p, kAXSelectedRowsAttribute) as? [Piece] ?? [], picked = rows.isEmpty ? eyes.get(p, kAXSelectedChildrenAttribute) as? [Piece] ?? [] : rows
                return picked.prefix(20).map { told($0).text }.joined(separator: " | ")
            }
            let own = told(p).text.count
            var best = "", isKnown = false
            for _ in 0..<10 {
                guard let up = eyes.get(p, kAXParentAttribute) as? Piece, case let role = node(up).role, !["", "AXApplication"].contains(role) else { break }
                let t = told(up)
                // A whole window says too much: anything in it can change.
                if Self.large.contains(role) { if best.isEmpty { best = t.text }; break }
                p = up
                if t.hasTwin { if best.isEmpty { best = t.text }; if best.isEmpty { continue }; break }
                if t.text.count <= own + 1 { continue }
                if isKnown, t.text.count > 400, role != "AXRow" { break }
                (best, isKnown) = (t.text, isKnown || t.isBare)
                if role == "AXRow" { break }
            }
            return best
        }
    }
    package func halt() { gone.withLock { $0 = true }; if isTheirs { pass?.end() } } // also in the middle of a long text or a drag

    private func isIn(_ e: Piece, _ other: Piece) -> Bool {
        var p = e
        for _ in 0..<12 { if p == other { return true }; guard let up = eyes.get(p, kAXParentAttribute) as? Piece else { return false }; p = up }
        return false
    }
    /// The text that something is a part of. In some editors one paragraph of it has the keyboard, and Return goes on to the next. A field with one line in it is on its own.
    private func whole(_ e: Piece) -> Piece {
        guard !Self.lines.contains(read(e).role) else { return e }
        var p = e, out = e
        for _ in 0..<12 { guard let up = eyes.get(p, kAXParentAttribute) as? Piece, up != p else { break }; p = up; if read(up).role == "AXTextArea" { out = up } }
        return out
    }
    /// Why keys must not be sent now, or nil. What takes no keyboard leaves it where it was, such as in a password field. `e` is where they should go.
    private func astray(_ e: Piece?, _ i: Int?, key: String? = nil) -> String? {
        var f = focused()
        for _ in 0..<10 { guard let e, f != e else { break }; usleep(20_000); f = focused() }
        // Studio doesn't say it.
        guard let f else { return e == nil || isStudio ? nil : "the app doesn't say what has the keyboard, so nothing was typed. Click the field first, look, and type without an id" }
        let n = read(f), label = [n.title, n.detail, n.help].first { !$0.isEmpty } ?? ""
        if isTheirs, n.role.isEmpty { return "the app doesn't say in time what has the keyboard, so nothing was typed. Look again" }
        if n.subrole == "AXSecureTextField" || Self.fields.contains(n.role) && Rules.isCard(label), !(key.map(Rules.onlyMoves) ?? false) {
            return "NOT DONE: a field for a password or for card details has the keyboard, and those are off limits"
        }
        guard let e, f != e else { return nil }
        // A shortcut is for the whole window, but Return and delete are for what has the keyboard or is selected.
        if let key, case let k = Rules.keys(key), !k.mods.isDisjoint(with: ["cmd", "ctrl"]), !["return", "delete"].contains(k.key) { return nil }
        let to = read(e), named = i.map { "[\($0)]" } ?? "it"
        // What was judged is the control that was named, and a field or button inside of it may be one that sends or deletes.
        if isIn(f, e) { return Self.fields.contains(to.role) ? nil : "something inside of \(named) has the keyboard, and not \(named) itself, so nothing was typed. Do it without an id, so that it is about what has the keyboard" }
        // A list gets the keys for whatever is selected in it.
        if to.role == "AXRow", isIn(e, f) { return to.selected ? nil : "\(named) isn't selected, so nothing was typed. Click it first" }
        return "\(i.map { "[\($0)]" } ?? "it") doesn't take the keyboard, so nothing was typed. Click the field first, and use its id"
    }

    /// Only what kind of thing it is. The clipboard itself isn't read.
    private static func secret() -> String? { NSPasteboard.general.types?.contains(.init("org.nspasteboard.ConcealedType")) == true ? "NOT DONE: what the user has copied is a password, and those are off limits" : nil }
    private static func isPaste(_ command: String?) -> Bool { command?.lowercased().hasPrefix("paste") == true }
    /// Typed over, what isn't shown would be gone.
    private func isLongSelected() -> String? {
        guard isTheirs, let s = focused().flatMap({ eyes.get($0, kAXSelectedTextAttribute) as? String }), s.count > Self.shown else { return nil }
        return "NOT DONE: \(s.count) characters are selected there, and only the first \(Self.shown) of them are shown to you, so this could delete the rest. Click where the change belongs first"
    }
    private func value(_ e: Piece) -> String? { read(e).value as? String }
    /// What has the keyboard in this app.
    private func focused() -> Piece? { eyes.get(nil, kAXFocusedUIElementAttribute) as? Piece }

    /// Changes a field. In a document only the part that differs is selected and typed over: text put in directly looks right, but TextEdit
    /// doesn't save it.
    private func replace(_ e: Piece, _ role: String, with text: String) throws -> Bool {
        guard role == "AXTextArea", let was = value(e) else { return eyes.set(e, kAXValueAttribute, text) }
        let old = Array(was.utf16), new = Array(text.utf16)
        if old == new { return true }
        var head = 0, tail = 0
        while head < min(old.count, new.count), old[head] == new[head] { head += 1 }
        while tail < min(old.count, new.count) - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        // Never between the two halves of one character, such as an emoji.
        while head > 0, UTF16.isLeadSurrogate(new[head - 1]) { head -= 1 }
        while tail > 0, UTF16.isTrailSurrogate(new[new.count - tail]) { tail -= 1 }
        // The user's cursor only when the field can't be reached without it.
        if !isTheirs || !(eyes.set(e, kAXFocusedAttribute, true) && astray(e, nil) == nil) {
            let f = read(e).frame
            guard !isTheirs || seen(e) != nil else { throw Failure("something lies over the field, or it is scrolled out of sight, so nothing was typed. Look again") }
            try click(CGPoint(x: f.midX - origin.x, y: f.midY - origin.y))
        }
        if let no = refusal ?? astray(e, nil) { throw Failure(no) }
        guard eyes.select(e, CFRange(location: head, length: old.count - head - tail)) else { return false }
        usleep(50_000)
        if let no = refusal { throw Failure(no) }
        let insert = String(decoding: new[head ..< new.count - tail], as: UTF16.self)
        if insert.isEmpty { try send("key", ["key": "delete"], to: e) }
        if !insert.isEmpty { try enter(insert, in: e) { try send("type", ["text": $0], to: e) } }
        for _ in 0..<60 { if value(e) == text { return true }; usleep(25_000) }
        return true // the caller compares, and says what the field shows instead
    }

    /// Tab and Return are keys. In a document they stay in the text. Elsewhere they go on to another field or press something, and then nothing may follow, because it was meant
    /// for this field. Which it is shows at the first of them: an app can take a while to say where the keyboard is, but what has stayed in the text can be read there.
    /// Gives back the parts that the text is in now: in some editors each paragraph is a text of its own.
    @discardableResult private func enter(_ text: String, in field: Piece, _ type: (String) throws -> Void) throws -> [Piece] {
        var e = field, parts = [field], rest = Substring(text), stay: Set<Character> = [], unseen: Set<Character> = []
        func kind(_ c: Character) -> Character? { c == "\t" ? c : c.isNewline ? "\n" : nil }
        func count(_ k: Character) -> Int { value(e)?.reduce(0) { kind($1) == k ? $0 + 1 : $0 } ?? 0 }
        while !isStudio, let i = rest.firstIndex(where: { kind($0).map { !stay.contains($0) } ?? false }), let k = kind(rest[i]), rest.index(after: i) < rest.endIndex {
            if i > rest.startIndex { try type(String(rest[..<i])) }
            let was = count(k), key = k == "\t" ? "a tab" : "Return", after = k == "\n" ? follower(e) : nil
            if let no = refusal { throw Failure(no) }
            try type(String(rest[i]))
            var now: Piece?, isThere = false, isNext = false, away = 0
            for _ in 0..<40 where !isThere && !isNext && away < 10 {
                usleep(20_000)
                if let no = refusal { throw Failure(no) }
                now = focused()
                // A new paragraph can take a moment to be in its place.
                if let now, now != e, !isIn(now, e) { (isNext, away) = (k == "\n" && isNew(now, after: e, not: after), away + 1) } else { isThere = count(k) > was }
            }
            // For a moment many apps don't say it.
            if !isThere, now == nil { throw Failure("after \(key) the app doesn't say any more where the keyboard is, so the text stops there. Look, and enter the rest in steps of its own") }
            // A text can have buttons in it, and the same field can be one for a password now.
            let n = read(now ?? e), label = [n.title, n.detail, n.help].first { !$0.isEmpty } ?? ""
            if let now, now != e, !isNext, !isIn(now, e) || !["", "field"].contains(Self.controls[n.role] ?? "") { throw Failure("\(key) moves on to something else here, so the text stops after it. Look, and enter the rest in steps of its own") }
            if n.subrole == "AXSecureTextField" || Self.fields.contains(n.role) && Rules.isCard(label) { throw Failure("NOT DONE: after \(key) a field for a password or for card details has the keyboard, and those are off limits. The text stops there") }
            // An app that is slow to show it, or never does, isn't waited for at every line.
            if isNext, let now { e = now; parts.append(now) } else if isThere || value(e) == nil || !unseen.insert(k).inserted { stay.insert(k) }
            rest = rest[rest.index(after: i)...]
        }
        if let no = refusal { throw Failure(no) }
        if !rest.isEmpty { try type(String(rest)) }
        return parts
    }
    /// The next field after one, in its part of the page.
    private func follower(_ e: Piece) -> Piece? {
        var p = e, count = 0
        while count < 100, let up = eyes.get(p, kAXParentAttribute) as? Piece, case let n = read(up), !n.role.isEmpty {
            var left = Array(n.children.drop { $0 != p }.dropFirst().reversed())
            while count < 100, let q = left.popLast(), case let m = read(q) { if Self.fields.contains(m.role) { return q }; left += m.children.reversed(); count += 1 }
            if n.subrole.hasPrefix("AXLandmark") || n.subrole.contains("Dialog") { return nil }
            p = up
        }
        return nil
    }
    /// Whether Return has made the next paragraph of an editor: a text right after the first that wasn't there before. In Chromium and WebKit each part of a page that can be edited by
    /// itself is one, and has the keyboard itself.
    private func isNew(_ now: Piece, after e: Piece, not before: Piece?) -> Bool {
        let a = read(e), b = read(now), label = [b.title, b.detail, b.help].first { !$0.isEmpty } ?? ""
        return a.role == "AXTextArea" && b.role == "AXTextArea" && now != before && follower(e) == now && (!Rules.isMessage(label, app: name) || Rules.isMessage(a.title + " " + a.detail + " " + a.help, app: name))
    }
    /// The two ways to write a line break are the same one.
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n") }
    /// What is in a text, or in its paragraphs.
    private func value(_ parts: [Piece]) -> String? { parts.count == 1 ? value(parts[0]) : parts.map { (value($0) ?? "").trimmingCharacters(in: .newlines) }.joined(separator: "\n") }

    /// The window or dialog something is in, as Backstage numbers them. With only the app's number Backstage takes the largest window, and that
    /// is the one behind a dialog. Without `e` it is the one that has the keyboard.
    private func window(of e: Piece?) throws -> (id: Int, frame: CGRect)? {
        func link(_ x: Piece, _ name: String) -> Piece? { eyes.get(x, name) as? Piece }
        guard let here = e ?? focused(), let top = link(here, kAXTopLevelUIElementAttribute) ?? link(here, kAXWindowAttribute) else { return nil }
        let behind = read(top).role == "AXSheet" ? link(top, kAXParentAttribute) : nil
        for n in 0..<20 { // a dialog that is still sliding in is not yet where it says it is
            if n > 0 { usleep(25_000) }
            // The window of a dialog is larger than the dialog, because its shadow belongs to it.
            let f = read(top).frame, back = behind.map { read($0).frame }
            let fits = windows().filter { w in w.frame.insetBy(dx: -4, dy: -4).contains(f) && back.map { abs($0.minX - w.frame.minX) + abs($0.minY - w.frame.minY) + abs($0.width - w.frame.width) + abs($0.height - w.frame.height) > 8 } ?? true }
            if let w = fits.min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) { return w }
        }
        // Then a key would go to the window behind it.
        if behind != nil { throw Failure("the dialog can't be reached with keys or by place; press its buttons by id") }
        return nil
    }
    /// This app's windows and dialogs that Backstage knows, front to back. macOS has more of them: helpers that are never seen, in the same places.
    private func windows() -> [(id: Int, frame: CGRect)] {
        let list = (try? reach.call("windows", [:])["windows"]) as? [[String: Any]] ?? []
        let known = Set(list.filter { ($0["pid"] as? NSNumber)?.int32Value == pid && $0["visible"] as? Bool != false }.compactMap { ($0["window"] as? NSNumber)?.intValue })
        return (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
            guard let n = (w[kCGWindowNumber as String] as? NSNumber)?.intValue, known.contains(n), let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return nil }
            return (n, b)
        }
    }
    /// Keys and text, to the window `e` is in.
    private func send(_ command: String, _ a: [String: Any], to e: Piece?) throws {
        _ = try reach.call(command, a.merging(try window(of: e).map { ["window": $0.id] } ?? ["pid": Int(pid)]) { x, _ in x })
    }

    /// A point that counts from the main window's corner, as a window and a point in it. What is there may be in a dialog, which is a window
    /// of its own.
    private func spot(_ p: CGPoint) throws -> (window: Any, at: CGPoint) {
        // Without a guess in the user's own app: the largest window needn't be the one in front.
        if isTheirs, eyes.at(CGPoint(x: origin.x + p.x, y: origin.y + p.y)).flatMap({ try? window(of: $0) }) == nil { return (try inFront().id, p) }
        if let there = eyes.at(CGPoint(x: origin.x + p.x, y: origin.y + p.y)), let w = try window(of: there) {
            return (w.id, CGPoint(x: origin.x + p.x - w.frame.minX, y: origin.y + p.y - w.frame.minY))
        }
        let windows = try reach.call("windows", [:])["windows"] as? [[String: Any]] ?? []
        guard let w = windows.first(where: { ($0["pid"] as? NSNumber)?.int32Value == pid }) else { throw Failure("no window") }
        return (w["window"]!, p)
    }

    /// The window that places count from.
    private func inFront() throws -> (id: Int, frame: CGRect) {
        guard let w = windows().first(where: { abs($0.frame.minX - origin.x) < 3 && abs($0.frame.minY - origin.y) < 3 }) else { throw Failure("the window in front has moved or closed. Look again") }
        return w
    }
    /// A click where the control is, for the ones that can't be pressed directly.
    private func click(_ p: CGPoint, count: Int = 1, right: Bool = false) throws {
        let s = try spot(p)
        _ = try reach.call("click", ["window": s.window, "x": s.at.x, "y": s.at.y, "count": count, "button": right ? "right" : "left"])
    }

    /// What the menu shows that a right click opened. Apps hang it on themselves, on one of their windows, or on what was clicked.
    private func opened(over e: Piece?) -> [(Piece, String)] {
        let near = [e].compactMap { $0 } + (eyes.get(nil, kAXChildrenAttribute) as? [Piece] ?? []) + (eyes.get(nil, kAXWindowsAttribute) as? [Piece] ?? [])
        for m in near.flatMap({ [$0] + read($0).children }) where read(m).role == "AXMenu" { let i = items(of: m); if !i.isEmpty { return i } }
        return []
    }

    /// A right click, and what to pick from the menu it opens. The menu is never left open, because the user's typing would go to it.
    private func pick(_ text: String?, at p: CGPoint, over e: Piece?) throws -> String? {
        Self.oneMenu.lock()
        defer { Self.oneMenu.unlock() }
        guard hand != nil || Self.quiet() else { return Self.busy }
        if let no = refusal { return no }
        try click(p, right: true)
        var menu: [(Piece, String)] = []
        for _ in 0..<60 where menu.isEmpty { usleep(15_000); menu = opened(over: e) }
        defer {
            if let f = opened(over: e).first { _ = eyes.press(f.0, kAXCancelAction) }
            if menu.isEmpty || !opened(over: e).isEmpty { _ = try? reach.call("key", ["pid": Int(pid), "key": "escape"]) }
        }
        let names = menu.map(\.1).filter { !$0.isEmpty }.joined(separator: ", ")
        guard !menu.isEmpty else { return "no menu could be read there" }
        guard let text else { return "nothing picked yet. The menu has: \(names). Repeat right_click with one of them in text" }
        guard let m = menu.first(where: { $0.1.caseInsensitiveCompare(text) == .orderedSame }) else { return "the menu there has no \"\(text)\". It has: \(names)" }
        if let no = refusal { return no }
        let r = eyes.press(m.0, kAXPressAction)
        return r == .success || r == .cannotComplete ? nil : "\"\(text)\" can't be picked"
    }

    private func perform(_ a: Action) throws -> String? {
        var e: Piece?, n = Node()
        if let i = a.id {
            guard let found = elements[i], case let r = read(found), !r.role.isEmpty else { return "[\(i)] is no longer in the window" }
            guard r.enabled else { return "[\(i)] is disabled" }
            (e, n) = (found, r)
        }
        let center = CGPoint(x: n.frame.midX - origin.x, y: n.frame.midY - origin.y)
        /// A real click goes to whatever lies there, and only this control was judged.
        func covered() -> String? { isTheirs && e != nil && seen(e!) == nil ? "NOT DONE: something lies over [\(a.id!)], or it is scrolled out of sight. Look again. If it does show there, click its place with x and y" : nil }
        switch a.kind {
        case "click":
            guard let e else {
                guard let x = a.x, let y = a.y else { return "click needs an id, or x and y" }
                try click(CGPoint(x: x, y: y))
                return nil
            }
            // An open menu holds the user's keyboard, so it is never left open for the next step.
            if n.role == "AXPopUpButton" || n.role == "AXMenuButton" { return "this opens a menu; use set with [\(a.id!)] and one of: \(try options(of: e).joined(separator: ", "))" }
            if n.role == "AXWindow" {
                let r = eyes.press(e, kAXRaiseAction)
                return r == .success || r == .cannotComplete ? nil : "[\(a.id!)] can't be brought to the front"
            }
            if isStudio { if let no = covered() { return no }; try click(center); return nil }
            if n.role == "AXRow" {
                if !eyes.set(e, kAXSelectedAttribute, true) { if let no = covered() { return no }; try click(center) }
                return nil
            }
            guard eyes.actions(e).contains(kAXPressAction) else { if let no = covered() { return no }; try click(center); return nil }
            let r = eyes.press(e, kAXPressAction)
            return r == .success || r == .cannotComplete ? nil : "[\(a.id!)] can't be pressed" // an opened menu answers only once it closes
        case "double_click":
            guard e != nil else { return "double_click needs an id" }
            if let no = covered() { return no }
            try click(center, count: 2)
            return nil
        case "right_click":
            guard e != nil || a.x != nil && a.y != nil else { return "right_click needs an id, or x and y" }
            if isTheirs, Self.isPaste(a.text), let no = Self.secret() { return no }
            if isTheirs, Self.isPaste(a.text) || a.text?.lowercased().hasPrefix("cut") == true, let no = isLongSelected() { return no }
            if let no = covered() { return no }
            return try pick(a.text, at: e == nil ? CGPoint(x: a.x!, y: a.y!) : center, over: e)
        case "drag":
            guard let x = a.toX, let y = a.toY, e != nil || a.x != nil && a.y != nil else { return "drag needs an id, or x and y, and to_x and to_y" }
            if let no = covered() { return no }
            let from = e == nil ? CGPoint(x: a.x!, y: a.y!) : center, s = try spot(from)
            _ = try reach.call("drag", ["window": s.window, "x": s.at.x, "y": s.at.y, "toX": s.at.x + x - from.x, "toY": s.at.y + y - from.y, "button": a.right ? "right" : "left", "seconds": min(max(a.seconds ?? 0.4, 0.1), 5)])
            return nil
        case "set":
            guard let e, let text = a.text else { return "set needs an id and text" }
            if n.role == "AXPopUpButton" || n.role == "AXMenuButton" { return try choose(text, in: e, n.role, a.id!) }
            if n.role == "AXCheckBox" {
                let on = ["on", "true", "yes", "1", "checked"].contains(text.lowercased())
                if ((n.value as? NSNumber)?.boolValue ?? false) != on { if isStudio { if let no = covered() { return no }; try click(center) } else { _ = eyes.press(e, kAXPressAction) } }
                return nil
            }
            // What isn't shown would be gone.
            if isTheirs, let was = n.value as? String, was.count > Self.shown, was != text { return "NOT DONE: the text in there has \(was.count) characters, and only the first \(Self.shown) are shown to you, so setting it anew would delete the rest. Click where the change belongs and use type and delete" }
            guard try replace(e, n.role, with: text) else { return "[\(a.id!)] can't be set; click it and use type" }
            let now = value(e) ?? ""
            return now == text ? nil : "[\(a.id!)] now shows \"\(now.prefix(200))\""
        case "type", "key":
            guard let text = a.text else { return "\(a.kind) needs text" }
            // Not when it has the keyboard already, because that would drop what is selected in it.
            if let e, focused() != e { _ = eyes.set(e, kAXFocusedAttribute, true) }
            if let no = astray(e, a.id, key: a.kind == "key" ? text : nil) ?? refusal { return no }
            let k = Rules.keys(text)
            if isTheirs, a.kind == "key", k.key == "v", k.mods.contains("cmd"), let no = Self.secret() { return no }
            // Copying and saving leave it as it is.
            if a.kind == "type" || !(Rules.onlyMoves(text) || ["c", "s"].contains(k.key) && k.mods == ["cmd"]), let no = isLongSelected() { return no }
            // An app that never says what has the keyboard is typed into all the same.
            var parts: [Piece] = []
            let target = e, field = focused().map { f in whole(e.flatMap { isIn(f, $0) ? $0 : nil } ?? f) }, press = { [self] in
                guard a.kind == "type" else { return try send("key", ["key": text, "hold": min(max(a.seconds ?? 0.03, 0.03), 10)], to: target) }
                guard let field else { return try send("type", ["text": text], to: target) }
                var hasBegun = false
                parts = try enter(text, in: field) { part in
                    // Done over when it is our turn again, the beginning would be there twice.
                    do { try send("type", ["text": part], to: target) } catch is NeedsHands where hasBegun { throw Failure("something else needed the keyboard in the middle, so the text stops there. Look, and enter the rest") }
                    hasBegun = true
                }
            }
            if a.kind == "type", case let text = Self.plain(text), case let wanted = text.trimmingCharacters(in: .newlines), !wanted.isEmpty, let field, let was = value(field).map(Self.plain) {
                try press()
                // What there is of it so far, when that is the beginning of the text. Then the app is only slow to show it.
                func begun(_ now: String) -> String? {
                    let head = now.commonPrefix(with: was).count, tail = zip(now.dropFirst(head).reversed(), was.dropFirst(head).reversed()).prefix { $0 == $1 }.count
                    let new = String(now.dropFirst(head).dropLast(tail))
                    return !new.isEmpty && text.hasPrefix(new) ? new : nil
                }
                for n in 0..<120 {
                    guard let now = value(parts).map(Self.plain), !now.contains(wanted) else { return nil }
                    if n >= 20, begun(now) == nil { break }
                    usleep(25_000)
                }
                // Some apps correct what is typed.
                guard let now = value(parts).map(Self.plain), now != was, !now.contains(wanted) else { return nil }
                if let new = begun(now) { return "typed, but only the beginning of it shows so far: \"\(new.prefix(200))\". The app may be slow to show the rest, or take no more of it: look before you type any of it again" }
                return "typed, but the app changed the text. From there on it shows \"\(now.dropFirst(now.commonPrefix(with: was).count).prefix(200))\""
            }
            guard a.kind == "key", ["cmd+s", "command+s"].contains(text.lowercased().replacingOccurrences(of: " ", with: "")) else { try press(); return nil }
            guard let file = file ?? document() else { try press(); return "sent, but this window names no file, so the save is not confirmed; look for a message or a changed window" }
            // Many of the user's own apps save by themselves, and then there is nothing left to write.
            if try store(file, press) { return nil }
            if isTheirs { return "sent, but the file on disk didn't change. That is normal when nothing was left to save, and then it counts as done" }
            return "the file on disk did not change: so nothing was saved. Click into the document and try again. If it still does not change, the task has failed"
        case "scroll":
            let way = (a.text ?? "").lowercased()
            let toEnd = way.range(of: #"\b(end|bottom)\b"#, options: .regularExpression) != nil
            let toTop = way.range(of: #"\b(top|start|beginning)\b"#, options: .regularExpression) != nil
            let target: (window: Any, point: CGPoint)
            if isTheirs {
                let w = try inFront()
                target = (w.id, e == nil ? CGPoint(x: w.frame.width / 2, y: w.frame.height / 2) : center)
            } else {
                let w = try reach.call("windows", [:])["windows"] as? [[String: Any]] ?? []
                guard let m = w.first(where: { ($0["pid"] as? NSNumber)?.int32Value == pid }), let ww = m["width"] as? Int, let wh = m["height"] as? Int else { return "no window" }
                target = (m["window"]!, e == nil ? CGPoint(x: ww / 2, y: wh / 2) : center)
            }
            guard toEnd || toTop else {
                _ = try reach.call("scroll", ["window": target.window, "x": target.point.x, "y": target.point.y, "dy": way.contains("up") ? 12 : -12])
                return nil
            }
            let step = toTop ? 36 : -36
            func state() throws -> ([String], [CGRect], [Double]) { let v = try look(); return (v.lines, v.items.map(\.rect), scrollValues) }
            var last = try state(), same = 0
            for _ in 0..<40 {
                if let no = refusal { return no }
                _ = try reach.call("scroll", ["window": target.window, "x": target.point.x, "y": target.point.y, "dy": step])
                usleep(60_000)
                let now = try state()
                if now == last { same += 1; if same >= 2 { return nil } } else { same = 0; last = now }
            }
            return "scrolled \(toTop ? "up" : "down") as far as one step goes, so this may not be the \(toTop ? "top" : "end"). Scroll to the \(toTop ? "top" : "end") again to go on"
        case "menu":
            let last = Menus.parts(a.text ?? "").last
            if Self.isPaste(last), let no = Self.secret() { return no }
            if Self.isPaste(last) || last?.lowercased().hasPrefix("cut") == true, let no = isLongSelected() { return no }
            return try menu(a.text ?? "")
        case "goto": return "this is an app, not a web page"
        default: return "unknown action \"\(a.kind)\""
        }
    }

    /// A window can look saved when it isn't, so the file itself is checked. The first try may come before the window listens.
    private func store(_ file: String, _ press: () throws -> Void) throws -> Bool {
        let before = Self.stamp(file)
        for _ in 0..<2 {
            try press()
            for _ in 0..<(isStudio ? Int((stage?.saveTime ?? 5) * 40) : 30) { if Self.stamp(file) != before { return true }; usleep(25_000) }
        }
        return false
    }

    package func save() async -> String? {
        do { return try await off { [self] () -> String? in
            guard changed else { return nil } // asked only here, after what is still being done
            guard let file = file ?? document() else { return "this window names no file to save to" }
            // Also after a turn has ended: the user was told that it is saved then.
            func key(_ k: String) throws { _ = try reach.call("key", ["pid": Int(pid), "key": k, "ours": true]) }
            if isStudio { try key("shift+f5"); usleep(700_000) } // ends a play test
            guard try store(file, { try key("cmd+s") }) else {
                // With nothing to save, Studio doesn't write. If there is something, it asks when it quits, and then it stays open.
                if isStudio { return nil }
                return "saving failed, because the file on disk didn't change. Look at what keeps it from saving, save with key cmd+s, and then ask again"
            }
            var last = "", same = 0
            for _ in 0..<200 where same < 5 { usleep(100_000); let now = Self.stamp(file); same = now == last ? same + 1 : 0; last = now } // written to the end
            changed = false
            return nil
        } } catch { return "saving failed (\(error)). Save with key cmd+s, and then ask again" }
    }

    /// The file the main window shows.
    private func document() -> String? {
        for w in eyes.get(nil, kAXWindowsAttribute) as? [Piece] ?? [] { if let d = eyes.get(w, kAXDocumentAttribute) as? String, let u = URL(string: d), u.isFileURL { return u.path } }
        return nil
    }

    /// Changes whenever the file is written, also when it is replaced by a new one.
    static func stamp(_ file: String) -> String {
        var s = stat()
        return stat(file, &s) == 0 ? "\(s.st_ino) \(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)" : "none"
    }

    private func items(of e: Piece) -> [(Piece, String)] {
        var found: [(Piece, String)] = []
        func collect(_ x: Piece, _ d: Int) { for c in read(x).children { let n = read(c); if n.role == "AXMenuItem" { found.append((c, n.title)) } else if d < 3 { collect(c, d + 1) } } }
        collect(e, 0)
        return found
    }

    /// While a menu is open, macOS sends the user's typing to it, even from a hidden app. So a menu is opened only when the user has just
    /// not been typing or clicking, and only for the moment it takes to use it.
    /// macOS keeps only one menu open at a time, also between apps, so tasks that run side by side take turns.
    private static let oneMenu = NSLock()
    private func withMenu<T>(_ e: Piece, _ body: ([(Piece, String)]) -> T) throws -> T? {
        let closed = items(of: e)
        if !closed.isEmpty { return body(closed) } // some apps show their items without opening
        // It would open over whatever the user is looking at.
        if isTheirs, hand != nil, pass?.mayTouch != true { throw NeedsHands() }
        Self.oneMenu.lock()
        defer { Self.oneMenu.unlock() }
        guard hand != nil || Self.quiet() else { return nil }
        if let no = refusal { throw Failure(no) }
        _ = eyes.press(e, kAXPressAction)
        var open: [(Piece, String)] = []
        for _ in 0..<200 where open.isEmpty { usleep(3_000); open = items(of: e) }
        defer { if let f = open.first, !items(of: e).isEmpty { _ = eyes.press(f.0, kAXCancelAction) } }
        return body(open)
    }
    /// Waits for a moment in which the user isn't typing or clicking.
    private static func quiet() -> Bool {
        func now() -> Bool { [CGEventType.keyDown, .leftMouseDown, .flagsChanged].allSatisfy { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) > 1.5 } }
        for _ in 0..<200 where !now() { usleep(50_000) }
        return now()
    }
    private static let busy = "the user is typing, and opening this menu would interrupt them; wait a few seconds and try again"

    private func options(of e: Piece) throws -> [String] { try withMenu(e) { $0.map(\.1).filter { !$0.isEmpty } } ?? ["(not read, because the user is typing)"] }

    private func choose(_ text: String, in e: Piece, _ role: String, _ i: Int) throws -> String? {
        let result: String?? = try withMenu(e) { items -> String? in
            guard let m = items.first(where: { $0.1.caseInsensitiveCompare(text) == .orderedSame }) else {
                return "[\(i)] has no option \"\(text)\". Options: \(items.map(\.1).filter { !$0.isEmpty }.joined(separator: ", "))"
            }
            if let no = refusal { return no }
            _ = eyes.press(m.0, kAXPressAction)
            return nil
        }
        guard let result else { return Self.busy }
        if result != nil || role != "AXPopUpButton" { return result }
        for _ in 0..<15 { if value(e)?.caseInsensitiveCompare(text) == .orderedSame { return nil }; usleep(20_000) }
        return "[\(i)] still shows \"\(value(e) ?? "")\""
    }

    /// A command from the app's own menus, by the way there: "File > Export as PDF…". The menus don't open for it on the screen.
    private func menu(_ way: String) throws -> String? {
        guard isTheirs else { return "a hidden copy has no menus; use shortcuts" }
        try hand?.show()
        if let no = refusal { return no }
        return Menus.pick(way, eyes)
    }

    package func spot(_ a: Action) async throws -> CGRect? {
        try await off { [self] in
            guard let i = a.id, let f = seen(i), let main = windows().max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })?.frame, main.contains(CGPoint(x: f.midX, y: f.midY)) else { return nil }
            return f.offsetBy(dx: -main.minX, dy: -main.minY)
        }
    }
    /// Where a control is on the screen, if it or a part of it is what one sees there.
    func seen(_ i: Int) -> CGRect? { elements[i].flatMap(seen) }
    private func seen(_ e: Piece) -> CGRect? {
        guard case let f = read(e).frame, f.width > 0 else { return nil }
        var there = eyes.at(CGPoint(x: f.midX, y: f.midY))
        for _ in 0..<8 { if there == e { return f }; there = there.flatMap { eyes.get($0, kAXParentAttribute) as? Piece } }
        return nil
    }
    package func picture() async throws -> CGImage {
        if isTheirs {
            let at = try await off { [self] in _ = try look(); return origin }, t = Task { [pid] in try await Screen.picture(of: pid, at: at) }
            defer { t.cancel() }
            // Asked by several at once, macOS sometimes never answers.
            guard let i = try await Commands.first(t, within: 5) else { throw Failure("macOS gives no picture right now; use the text") }
            return i
        }
        return try await off { [self] in
            func take(_ of: [String: Any]) throws -> CGImage {
                let path = NSTemporaryDirectory() + "understudy-\(pid)-\(UInt32.random(in: 0 ..< .max)).png"
                defer { try? FileManager.default.removeItem(atPath: path) }
                _ = try reach.call("screenshot", of.merging(["path": path]) { x, _ in x })
                guard let d = FileManager.default.contents(atPath: path), let i = NSBitmapImageRep(data: d)?.cgImage else { throw Failure("no picture") }
                return i
            }
            let all = windows()
            guard let main = all.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return try take(["pid": Int(pid)]) }
            let base = try take(["window": main.id])
            // A dialog is a window of its own, so a picture of the window behind it doesn't show it.
            guard all.count > 1, let c = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return base }
            c.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
            let scale = CGFloat(base.width) / max(main.frame.width, 1)
            for w in all.reversed() where w.id != main.id && w.frame.intersects(main.frame) {
                guard let i = try? take(["window": w.id]) else { continue }
                let f = w.frame.offsetBy(dx: -main.frame.minX, dy: -main.frame.minY)
                c.draw(i, in: CGRect(x: f.minX * scale, y: CGFloat(base.height) - f.maxY * scale, width: f.width * scale, height: f.height * scale))
            }
            return c.makeImage() ?? base
        }
    }

    /// Doesn't wait for an action that is under way.
    package func close() async {
        halt()
        guard let stage else { await Task.detached { [atEnd] in atEnd() }.value; return }
        await Task.detached { [self] in _ = handBack { stage.end(pid); return true }; if isStudio { Stage.unmark(file, pid) } }.value
    }
    /// Ends the app with `body`, which says whether it is gone, and gives the user back what they had in front.
    private func handBack(_ body: () -> Bool) -> Bool {
        let wasInFront = hand?.isInFront ?? false, gone = body()
        if gone, wasInFront { hand?.giveBack() }
        return gone
    }
    package var shot: (window: Int, size: CGSize)? { get async { isTheirs ? nil : hand?.main } }
    package var isOnScreen: Bool { hand != nil }

    package func leave() async -> String? {
        guard let stage else { return nil }
        return try? await off { [self] in
            guard !handBack({ stage.leave(pid, extra: isStudio ? 4 : 1) }) else { return nil }
            let v = try? look()
            return "it didn't quit, and may be asking whether to save. Answer that, then close it again. \(isStudio ? "Studio's question isn't in the text: call look, and click its Save or Don't Save by x and y. " : "")" + (v.map { "It shows:\n" + $0.lines.suffix(30).joined(separator: "\n") } ?? "It can't be read right now.")
        }
    }

    package var hint: String {
        isTheirs ? """
        This is the user's own \(name), in front of them, and they watch. Its menus: use the action menu with the way there, such as "File > New"; with only "File" you get what is in it, and with nothing the names of the menus. What you don't find in the text may be in a menu, or call look for a picture. Don't close or quit anything they haven't asked you to, and leave it as it is when you are done.
        """ : hand != nil ? """
        This window is on the user's screen now, and your actions move their real cursor. Do only what needs it, and give the screen back with release_screen as soon as you are done; the window is then saved and goes out of sight again.
        - Dragging with the right button turns the camera, and clicks in a running game work.
        - Save with key cmd+s when you have changed something worth keeping.
        """ : isStudio ? """
        This is a Roblox Studio of your own, out of the user's sight, signed in as them. It is not connected to Studio's MCP server; what you see there is the user's own Studio, so leave that alone.
        - Run code in the Command bar: set it, then click Run, both in one go. It runs as one line and at once, so don't wait; nothing in the text changes, so look once if you need proof. To set the camera, set workspace.CurrentCamera.CFrame there.
        - The toolbar, the Explorer and the Properties aren't in the text: call look, and use x and y from the picture.
        - Play with the Play button. While playing, hold a key with seconds, such as key w for 0.8. The left and right arrows turn the camera.
        - Right-click things in the Explorer; in the 3D view that is refused, and so is dragging with the right button. The Test menu and the arrow beside Part don't open, and clicks on things in a running game do nothing.
        - For what only works with a real cursor, ask with use_screen and this window's number.
        - If clicks do nothing, a dialog is in the way: call look.
        - Save with key cmd+s before you close it. It is checked with the file: without an error it is saved, and there is no need to look or wait.
        """ : "This is a copy of your own, out of the user's sight. It has no menu bar, so use shortcuts. Save before you close it."
    }
}
