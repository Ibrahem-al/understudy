import Foundation
import Security

/// Who is at the other end of a socket.
package enum Peer {
    /// Why this program may not speak for the user, or nil when it is Talk Back, started the ordinary way.
    ///
    /// The signature keeps out everything that isn't Talk Back. The arguments keep out Talk Back's own test modes, which an agent could
    /// start with a recorded voice. Neither stops a program that signs itself with the user's own key, so risky steps still need a yes on screen.
    /// `child`: it has to be the one that was started here, with arguments that were chosen here.
    static func refusal(_ fd: Int32, identifier: String, testModes: Bool = false, child: pid_t? = nil, version: Int32? = nil) -> String? {
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, 0 /* SOL_LOCAL */, 6 /* LOCAL_PEERTOKEN */, &token, &size) == 0, size == socklen_t(MemoryLayout<audit_token_t>.size) else { return "it can't be identified" }
        guard let wanted = Ids.requirement(identifier, team: ownTeam) else { return "\(Home.name) has no signature of its own to compare with" }
        let id = withUnsafeBytes(of: &token) { Data($0) }
        var code: SecCode?, rule: SecRequirement?, fixed: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: id] as CFDictionary, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(wanted as CFString, [], &rule) == errSecSuccess,
              SecCodeCheckValidity(code, [], rule) == errSecSuccess else { return "it isn't Talk Back" }
        guard SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed, SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let d = info as? [CFString: Any],
              let flags = d[kSecCodeInfoFlags] as? UInt32, flags & 0x10000 != 0 else { return "other programs could change it" }
        let rights = d[kSecCodeInfoEntitlementsDict] as? [String: Any] ?? [:]
        guard !["get-task-allow", "cs.allow-dyld-environment-variables", "cs.disable-library-validation"].contains(where: { rights["com.apple.security." + $0] as? Bool == true }) else { return "other programs could change it" }
        let pid = withUnsafeBytes(of: &token) { $0.load(fromByteOffset: 20, as: pid_t.self) }
        if let version, withUnsafeBytes(of: &token, { $0.load(fromByteOffset: 28, as: Int32.self) }) != version { return "it was another program then" }
        if let child { return pid == child ? nil : "it isn't the one that was started" }
        if !testModes, arguments(pid) != 1 || hasTestFolder(pid) { return "it was started in a test mode" }
        return nil
    }

    /// Whether the other end of this connection is Understudy itself, opened as an app by the user or macOS, and the one that started this process. Asked once it
    /// has written something. So the permissions of its helper can't be borrowed by a program that starts that helper on its own.
    package static func isStarter(_ fd: Int32) -> Bool {
        let p = getppid()
        return isStillStarter && refusal(fd, identifier: Ids.app, child: p, version: starterVersion) == nil && arguments(p) == 1 && !hasTestFolder(p)
    }
    /// Whether the process that started this one still runs the same program. macOS counts every program that a process turns into, and keeps the number that the parent had
    /// at that moment. So one that starts this helper and then turns into the real Understudy, while another half of it keeps the line, is found out.
    package static var isStillStarter: Bool { getppid() > 1 && starterVersion != nil && version(getppid(), at: 32) == starterVersion } // p_idversion
    private static let starterVersion = version(getpid(), at: 36) // p_orig_ppidversion
    static func version(_ pid: pid_t, at place: Int) -> Int32? {
        var b = [UInt8](repeating: 0, count: 56) // struct proc_uniqidentifierinfo
        return proc_pidinfo(pid, 17 /* PROC_PIDUNIQIDENTIFIERINFO */, 0, &b, 56) == 56 ? b.withUnsafeBytes { $0.load(fromByteOffset: place, as: Int32.self) } : nil
    }

    /// Whether this program has a signature that stays the same from build to build.
    package static var isSigned: Bool { ownTeam != nil || Ids.certificate != nil }
    private static let ownTeam: String? = {
        var me: SecCode?, fixed: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &fixed) == errSecSuccess, let fixed,
              SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] as? String
    }()

    /// What a program was started with: the number of words, its path, the words and its environment.
    private static func start(_ pid: pid_t) -> [UInt8]? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var b = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &b, &size, nil, 0) == 0, size > 4 else { return nil }
        return Array(b.prefix(size))
    }
    /// How many words that were, its own name included. 0 when that can't be read.
    static func arguments(_ pid: pid_t) -> Int { start(pid).map { Int($0[0]) | Int($0[1]) << 8 | Int($0[2]) << 16 } ?? 0 }
    /// A copy that works in a folder of its own is one for tests. macOS shows this for programs such as Talk Back, though not for its own.
    private static func hasTestFolder(_ pid: pid_t) -> Bool { start(pid).map { hasTestFolder(in: Data($0)) } ?? true }
    static func hasTestFolder(in d: Data) -> Bool { d.range(of: Data([0] + Array("UNDERSTUDY_HOME=".utf8))) != nil }
}

/// A conversation that the user began with the key or a click here. Talk Back has the microphone and the voice; this is what the box and the pill show of it.
package struct Call: Equatable, Sendable {
    package enum State: String, Sendable { case starting, listening, thinking, speaking, ending, off
        /// The microphone is off and stays off until the user presses the key again. The call goes on: it says how their tasks end, and `said` is filled while it does.
        case resting
    }
    package let number: Int
    package var state = State.starting, heard = "", said = ""
    /// Why it can't answer right now, such as no connection, although the call goes on.
    package var problem = ""
    /// Whether Talk Back has said anything about it yet.
    var isAnswered = false
    /// Whether the microphone is on, or may be.
    package var isOpen: Bool { state != .resting }
    package init(number: Int, state: State = .starting, heard: String = "", said: String = "", problem: String = "") { (self.number, self.state, self.heard, self.said, self.problem) = (number, state, heard, said, problem) }
}

/// The way in for tasks the user speaks. Its own socket, only for Talk Back, because what comes in here counts as the user's own.
/// VOICE.md describes the format. There is no way to say yes to a risky step here, on purpose.
@MainActor
package final class VoiceLine {
    /// One connection. Writing happens on its own queue, so a slow reader holds up nothing.
    private final class Link: @unchecked Sendable {
        let fd: Int32
        private let queue = DispatchQueue(label: "voice")
        /// What this Talk Back understands, and whether it has a call on that was begun in its own window. Only on the main thread.
        var version = 1, isTalking = false
        /// It knows a call without the microphone, and that they have begun to type. `isKnown`: it has said hello.
        var rests = false, types = false, micOff = false, quiets = false, isKnown = false
        /// The program at the other end, when it was started from here.
        let helper: Helper?
        private var isClosed = false // only on the queue. After that the number may already belong to another file
        init(_ fd: Int32, _ helper: Helper? = nil) { (self.fd, self.helper) = (fd, helper) }
        func send(_ d: [String: Any]) { guard let line = try? JSONSerialization.data(withJSONObject: d) else { return }; queue.async { [self] in if !isClosed { Wire.write(fd, line + [10]) } } }
        /// The reader then gets the end of the line and closes it.
        func hangUp() { queue.async { [self] in if !isClosed { _ = shutdown(fd, SHUT_RDWR) } } }
        func close() { queue.async { [self] in if !isClosed { isClosed = true; Darwin.close(fd) } } }
    }
    private let desk: Desk, path: String, refusal: @Sendable (Int32) -> String?, warm: () -> Void
    private var listener: Int32 = -1, link: Link?
    /// Spoken tasks whose end Talk Back hasn't been told yet, with what it knows of them, and the questions it knows about.
    private var tasks: [Int] = [], told: [Int: (hasBegun: Bool, doing: String, at: Date)] = [:], aside: [Int: (since: Date, isTold: Bool)] = [:], asked: [Int: Int?] = [:], later: Task<Void, Never>?
    package private(set) var call: Call?
    /// Why the last call didn't work out, for the user to read.
    package private(set) var problem = ""
    package var callChanged: () -> Void = {}
    /// How loud the user is right now, 0 to 1. Comes up to 12 times a second.
    package var levelChanged: (Double) -> Void = { _ in }
    /// Starts the voice that lies inside this app. Nil when there is none.
    package var start: () throws -> Helper? = { nil }
    /// In a test copy, where the voice is started by somebody else and comes in through the socket. False when it can't be used.
    package var wake: () -> Bool = { false }
    private var helper: Helper?, rest: Task<Void, Never>?
    /// The last call the voice was told of, and the last one of which it has said that the microphone is off.
    private var sent = 0, quiet = 0
    /// The call during which they have begun to type.
    private var typedIn = 0
    /// The call whose voice was told to fall silent and hasn't said since that it has.
    private var silenced = 0
    /// How long a task has to wait for a newer one before the voice hears of it.
    var untilAside = 2.0
    private var soon: Task<Void, Never>?
    /// How long the voice stays after a call, and how long it may take to switch the microphone off.
    var stays = 600.0, mayTake = 2.0
    private let checks: @Sendable (Helper) -> String?
    /// Not from 1, or Talk Back could take a call for one from before Understudy was started again.
    private var calls = Int(Date().timeIntervalSince1970), patience: Double
    /// Opens the page of a task that is over, for the user. False: it didn't come up.
    package var show: (Int) async -> Bool = { _ in false }
    /// So long the voice hears nothing while a page comes up. It gives up on an answer after five seconds.
    var untilOpen = 3.0
    /// What the voice's own requests have cost, in dollars, for the limits that the user has set.
    package var spent: (Double) -> Void = { _ in }
    /// The limit that is used up, "day" or "month". Then the voice asks Claude nothing more either.
    package var limit: String? { didSet { if limit != oldValue, let link, link.isKnown { link.send(told(limit)) } } }
    private func told(_ limit: String?) -> [String: Any] { ["event": "limit", "reached": limit ?? NSNull()] }
    /// The user has probably said this, and it isn't certain yet that they have finished. Empty when it was nothing.
    package var maybe: (String) -> Void = { _ in }
    /// Whether anything they say may become a task. The voice looks at the same switch, and could be a moment behind.
    package var takesTasks: () -> Bool = { true }
    /// They have finished a sentence, and it was a task, whenever that one will begin.
    package var taskCame: () -> Void = {}
    /// The page that a task begins with, for those that came with one.
    package private(set) var starts: [Int: Start] = [:]
    /// What works here, for `hello`: "front", "tabs", "media".
    package var can: [String] = []
    var isSilent: () async -> Bool = { await Media.isSilent() }
    /// Opens the page where the user can switch on what a task waits for. Not a yes to anything.
    package var openSwitch: (Int) -> Bool = { _ in false }
    /// A television that is on all evening must not fill the queue.
    static let most = 20

    package convenience init(desk: Desk, warm: @escaping () -> Void) {
        // A private test copy lets Talk Back's own tests in. The real one never does.
        self.init(desk: desk, path: Home.file("voice.sock").path, warm: warm, checks: { Peer.refusal($0.line, identifier: Ids.voice, child: $0.pid) }) { Peer.refusal($0, identifier: Ids.voice, testModes: Home.test != nil) }
    }
    init(desk: Desk, path: String, patience: Double = 6, warm: @escaping () -> Void = {}, checks: @escaping @Sendable (Helper) -> String? = { _ in nil }, refusal: @escaping @Sendable (Int32) -> String?) { (self.desk, self.path, self.patience, self.warm, self.checks, self.refusal) = (desk, path, patience, warm, checks, refusal) }

    // MARK: A call

    /// Starts the voice without a call, checks that both sides accept each other's signature and exchange `hello`, then closes the line.
    /// Never sends `listen` and never opens the microphone. Returns "ok" or why it failed.
    package func probe() async -> String {
        if link?.isKnown == true { return "ok" }
        let h: Helper
        do {
            guard let started = try start() else { return "not installed" }
            h = started
        } catch { return "couldn't start: \(error)" }
        let checks = self.checks
        return await withCheckedContinuation { done in
            Thread.detachNewThread {
                var limit = timeval(tv_sec: 10, tv_usec: 0)
                setsockopt(h.line, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                var buf = [UInt8](repeating: 0, count: 4096), data = Data()
                while data.count < 16_384, !data.contains(10) {
                    let n = Darwin.read(h.line, &buf, buf.count)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { break }
                    data.append(contentsOf: buf[0..<n])
                }
                let result: String
                if let end = data.firstIndex(of: 10) {
                    if let why = checks(h) { result = "refused by app: \(why)" }
                    else if let d = try? JSONSerialization.jsonObject(with: data[..<end]) as? [String: Any], d["do"] as? String == "hello" {
                        let reply: [String: Any] = ["id": d["id"] ?? 1, "version": 5, "name": Home.name, "tasks": [], "can": []]
                        if let line = try? JSONSerialization.data(withJSONObject: reply) { Wire.write(h.line, line + [10]) }
                        result = "ok"
                    } else { result = "unexpected message from voice" }
                } else { result = "the voice closed the line before hello" }
                Darwin.close(h.line)
                for _ in 0..<20 where h.isRunning { usleep(100_000) }
                h.kill()
                done.resume(returning: result)
            }
        }
    }

    /// Switches the microphone on, so this is only for the user's own press of the key or click. Nothing on the agents' connection, no task and no
    /// message from Talk Back leads here.
    package func startCall() {
        // With the microphone off it goes on in the same conversation, under a new number: only that switches it on again.
        guard call?.isOpen != true else { return }
        calls += 1
        (call, problem) = (Call(number: calls), "")
        let n = calls
        rest?.cancel()
        // One that has just ended can't hear it, even if its line hasn't been read to the end yet.
        if let l = link, l.helper?.isRunning == false { l.hangUp(); link = nil }
        if let link, link.version >= 3 { sent = n; link.send(["event": "listen", "call": n]) }
        else if link != nil || !begin() { return over("The voice can’t be used from here yet. You can type.") } // otherwise its hello gets the call
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.patience ?? 0))
            guard let self, let c = call, c.number == n, !c.isAnswered else { return }
            sent = n // it may be stuck before it has said a word, and must not stay like that
            hush(n)
            over("The voice isn’t answering. You can type.")
        }
        callChanged()
    }
    /// Whether the voice is on its way.
    private func begin() -> Bool {
        if helper?.isRunning == true { return true }
        do {
            guard let h = try start() else { return wake() }
            helper = h
            let l = Link(h.line, h)
            Thread.detachNewThread { [weak self] in self?.read(l) }
            return true
        } catch { NSLog("the voice doesn't start: \(error)"); return false }
    }
    /// The microphone has to be off within a moment. A voice that doesn't say so is ended.
    private func hush(_ n: Int) { quieten(n, "hush") }
    private func quieten(_ n: Int, _ event: String) {
        link?.send(["event": event, "call": n])
        guard let h = helper, sent >= n else { return } // it is still starting, and never heard of this call
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.mayTake ?? 0))
            if let self, quiet < n, h.isRunning { NSLog("the voice didn't say that the microphone is off, and was ended"); h.kill() }
        }
    }
    /// The microphone goes off at once.
    package func endCall() {
        guard let c = call else { if !problem.isEmpty { problem = ""; callChanged() }; return }
        hush(c.number)
        over("")
    }
    /// The key cuts speech short. While thinking it switches off the microphone but keeps the wish, as typing does.
    package func silence() -> Bool {
        if let c = call, c.state == .thinking, typedIn != c.number, link?.types == true, link?.rests == true {
            if link?.micOff == true { quieten(c.number, "micOff") } else { typing() }
            return true
        }
        guard let c = call, c.state == .speaking, silenced != c.number, let link, link.quiets else { return false }
        silenced = c.number
        link.send(["event": "quiet", "call": c.number])
        return true
    }
    /// The first letter of something they type: nobody is speaking to it then, and it must not go on listening to the room.
    /// The call goes on, so that what comes of it is said out loud.
    package func typing() {
        guard let c = call, c.isOpen, typedIn != c.number else { return }
        guard let link else { typedIn = c.number; return } // still starting: its hello is answered with it
        guard !link.isKnown || link.types else { return endCall() }
        typedIn = c.number
        if link.isKnown { quieten(c.number, "typing") }
    }
    private func over(_ why: String) {
        (call, problem) = (nil, Words.clean(String(why.prefix(300))))
        // It costs a little memory while it waits, so not for ever.
        rest?.cancel()
        rest = Task { [weak self] in
            while true {
                guard let s = self?.stays else { return }
                do { try await Task.sleep(for: .seconds(s)) } catch { return }
                // It still tells how a spoken task goes, when the user asks.
                if let self, tasks.isEmpty { if helper != nil { link?.hangUp() }; return }
            }
        }
        // What was typed is only read out during a call.
        tasks.removeAll { desk.job($0)?.spoken != true }
        callChanged()
    }
    private func heard(_ d: [String: Any], _ l: Link) throws {
        guard let s = (d["state"] as? String).flatMap(Call.State.init) else { throw Failure("state must be starting, listening, thinking, speaking, resting, ending or off") }
        guard let n = (d["call"] as? NSNumber)?.intValue else { l.isTalking = s != .off; return }
        if [.off, .ending, .resting].contains(s) { quiet = max(quiet, n) }
        if s != .speaking, silenced == n { silenced = 0 }
        guard var c = call, c.number == n else { // one that is over already, and must not have the microphone on
            if s != .off { l.send(["event": "hush", "call": n]) }
            return
        }
        if s == .off { return over(d["problem"] as? String ?? "") }
        // Only the user's key opens it again, and that comes with a new number.
        if !c.isOpen, ![.resting, .ending].contains(s) { quiet = n - 1; hush(n); return over("") }
        // The end of it, because that is what was said last.
        func words(_ k: String) -> String { Words.clean(String((d[k] as? String ?? "").suffix(300))) }
        (c.state, c.heard, c.said, c.problem, c.isAnswered) = (s, words("heard"), words("said"), words("problem"), true)
        if c != call { call = c; callChanged() }
    }
    /// Something the user typed during a call, so that Talk Back knows of it and says how it ends.
    package func typed(_ id: Int) {
        guard let link, link.version >= 3, call != nil || link.isTalking, let j = desk.job(id), j.byUser else { return }
        let isNew = !tasks.contains(id)
        if isNew {
            tasks.append(id)
            told[id] = (j.started != nil, "", Date())
        }
        link.send(["event": "typed", "task": describe(j)])
        if isNew { update() }
    }

    /// All that came with what they have typed last: "go on" can begin a whole chain.
    package func typed(since last: Int) { for j in desk.jobs where j.byUser && j.id > last { typed(j.id) } }

    package func open() throws {
        guard listener < 0 else { return }
        listener = try Wire.listen(path)
        Thread.detachNewThread { [listener, refusal, weak self] in
            while true {
                let fd = accept(listener, nil, nil)
                if fd < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return } // closed
                _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
                var on: Int32 = 1, limit = timeval(tv_sec: 10, tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                if let why = refusal(fd) {
                    NSLog("voice connection refused: \(why)")
                    Wire.write(fd, Data("{\"error\":\"refused: \(why)\"}\n".utf8))
                    Darwin.close(fd)
                    continue
                }
                let l = Link(fd)
                Thread.detachNewThread { self?.read(l) }
            }
        }
    }

    package func close() {
        rest?.cancel()
        link?.hangUp()
        guard listener >= 0 else { return }
        unlink(path)
        shutdown(listener, SHUT_RDWR)
        Darwin.close(listener)
        listener = -1
    }

    nonisolated private func read(_ l: Link) {
        /// From here on it can speak for the user.
        func take() { DispatchQueue.main.async { MainActor.assumeIsolated { if self.link !== l { self.link?.hangUp() }; self.link = l; if self.call?.isAnswered == true { self.over(self.call?.isOpen == true ? "The voice was started again. Press the key to go on." : "") } } } }
        var rest = Data(), chunk = [UInt8](repeating: 0, count: 16384), isKnown = l.helper == nil
        if isKnown { take() }
        while rest.count < 100_000 {
            let n = Darwin.read(l.fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { break }
            // Only once it has written something can one see who it is.
            if !isKnown, let h = l.helper {
                if let why = checks(h) { NSLog("the voice was ended: \(why)"); h.kill(); break }
                isKnown = true
                take()
            }
            rest.append(contentsOf: chunk[0..<n])
            while let end = rest.firstIndex(of: 10) {
                let line = Data(rest[rest.startIndex..<end])
                rest = Data(rest[(end + 1)...])
                DispatchQueue.main.async { MainActor.assumeIsolated { self.got(line, l) } }
            }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated {
            let wasStarting = l.helper != nil && self.helper === l.helper && self.call != nil
            if l.helper != nil, self.helper === l.helper { self.helper = nil }
            if self.link === l { self.link = nil }
            if self.call != nil, self.link == nil, self.call?.isAnswered == true || wasStarting { self.over(self.call?.isOpen == true ? "The voice has stopped. You can type." : "") }
        } }
        l.close()
        // It ends by itself now. If not, it is stuck.
        if let h = l.helper { DispatchQueue.global().asyncAfter(deadline: .now() + 20) { h.kill() } }
    }

    private func got(_ line: Data, _ l: Link) {
        guard l === link else { return }
        let d = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] ?? [:]
        if d["do"] as? String == "level" {
            if let c = call, c.state == .listening, (d["call"] as? NSNumber)?.intValue == c.number, let v = (d["level"] as? NSNumber)?.doubleValue, v.isFinite { levelChanged(min(max(v, 0), 1)) }
            return
        }
        if d["do"] as? String == "playing", can.contains("media") {
            Task {
                let silent = await isSilent()
                guard l === link else { return }
                l.send(["id": d["id"] ?? NSNull(), "playing": !silent && mine.allSatisfy { $0.state.over }])
            }
            return
        }
        var r: [String: Any]
        do { r = try answer(d, l) } catch { r = ["error": "\(error)"] }
        r["id"] = d["id"] ?? NSNull()
        if let t = r.removeValue(forKey: "opens") as? Int { Task { await open(t, r, l) } } else { l.send(r) }
        update()
    }
    /// Says whether the page is really there. When that takes long, that it is on its way, and later only if it didn't come.
    private func open(_ task: Int, _ r: [String: Any], _ l: Link) async {
        let late = Task { try await Task.sleep(for: .seconds(untilOpen)); try Task.checkCancellation(); l.send(r.merging(["ok": true, "pending": true]) { a, _ in a }); return true }
        let isThere = await show(task)
        late.cancel()
        if (try? await late.value) != true { l.send(r.merging(isThere ? ["ok": true] : ["error": "the page didn’t come up"]) { a, _ in a }) } else if !isThere { l.send(["event": "unopened", "task": task]) }
    }

    /// The user's own tasks, also typed ones. Those of agents are none of Talk Back's business.
    private var mine: [Job] { desk.jobs.filter(\.byUser) }
    private func describe(_ j: Job) -> [String: Any] {
        var d: [String: Any] = ["task": j.id, "goal": j.wish, "state": j.state.rawValue, "spoken": j.spoken == true]
        if j.background == true { d["background"] = true }
        if j.later == true, j.started == nil { d["later"] = true }
        if let i = desk.waiting.firstIndex(where: { $0.id == j.id }) { d["line"] = i + 1 }
        if !j.why.isEmpty { d["why"] = j.why }
        if !j.doing.isEmpty { d["doing"] = j.doing }
        if let s = j.started { d["seconds"] = Int((j.ended ?? Date()).timeIntervalSince(s)) }
        if j.state.over { d["answer"] = j.answer; if j.cut == true { d["cut"] = true }; if let p = j.page { d["page"] = p }; if j.opened == true { d["opened"] = true } }
        return d
    }

    private func answer(_ d: [String: Any], _ l: Link) throws -> [String: Any] {
        let id = (d["task"] as? NSNumber)?.intValue
        /// The task that is meant, or all that aren't over.
        func meant() throws -> [Job] {
            guard d["task"] != nil else { return mine.filter { !$0.state.over } }
            guard let j = mine.first(where: { $0.id == id }) else { throw Failure("there is no such task") }
            return [j]
        }
        func words(_ k: String) throws -> String {
            guard let s = (d[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= 2000 else { throw Failure("\(k) is missing or longer than 2000 characters") }
            return s
        }
        /// Subscribes a task to this call once so its end is told aloud.
        func follow(_ id: Int) {
            guard !tasks.contains(id), let j = desk.job(id) else { return }
            tasks.append(id)
            told[id] = (j.started != nil, j.doing, Date())
        }
        /// A chain that goes on belongs to this call as well. It hears of each one when that has begun.
        func begun(_ made: [Job]) { for j in made where !tasks.contains(j.id) { tasks.append(j.id); told[j.id] = (false, "", Date()) } }
        if ["task", "tell", "resume"].contains(d["do"] as? String), !takesTasks() { throw Failure("spoken tasks are switched off") }
        switch d["do"] as? String {
        case "hello":
            asked = [:] // it may be a new Talk Back, which knows of no question yet
            l.version = (d["version"] as? NSNumber)?.intValue ?? 1
            let its = d["can"] as? [String] ?? []
            l.micOff = its.contains("micOff")
            (l.rests, l.types, l.quiets, l.isKnown) = (its.contains("rest"), its.contains("typing"), its.contains("quiet"), true)
            let all = can + (l.rests ? ["rest"] : [])
            var r: [String: Any] = ["version": !all.isEmpty ? 5 : l.helper == nil ? 3 : 4, "name": Home.name, "tasks": mine.filter { !$0.state.over || tasks.contains($0.id) }.map(describe)]
            r["can"] = all + ["spent", "answers"]
            r["limit"] = limit
            // Names it may hear again: the user's own words of the last tasks, and nothing that an agent, a page or an answer has said.
            if l.version >= 5 { r["recent"] = mine.suffix(10).reversed().map { j in String(([j.goal] + (j.added ?? [])).joined(separator: ". ").prefix(300)) } }
            // It was started for this, or was just coming back.
            if l.version >= 3, let c = call, !c.isAnswered {
                // They have begun to type meanwhile. One that can't go on without the microphone isn't asked to listen at all.
                if typedIn == c.number, !l.types { over(""); return r }
                sent = c.number
                (r["listen"], r["call"]) = (true, c.number)
                if typedIn == c.number { Task { [weak self] in if let self, call?.number == c.number { quieten(c.number, "typing") } } } // after this reply
            }
            return r
        case "call": try heard(d, l); return ["ok": true]
        case "warm": if takesTasks() { warm() }; return ["ok": true]
        case "maybe":
            // No task: it isn't in the list, nobody sees it, and it opens nothing.
            let g = (d["goal"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            maybe(g.count <= 2000 && takesTasks() ? g : "")
            return ["ok": true]
        case "spent":
            // One request costs a small part of a cent. What is far from that is a mistake, and mustn't use up a whole day's limit.
            guard let n = (d["dollars"] as? NSNumber)?.doubleValue, n >= 0, n <= 1 else { throw Failure("dollars must be a number from 0 to 1") }
            if n > 0 { spent(n) }
            return ["ok": true]
        case "task":
            taskCame()
            // At once, unless their own words put it off: `after` a task, or `later`. `with`: said in the same breath as that one.
            let g = try words("goal"), after = (d["after"] as? NSNumber).map { [$0.intValue] } ?? (d["after"] as? [NSNumber])?.map(\.intValue) ?? [], with = (d["with"] as? NSNumber)?.intValue
            guard mine.filter({ !$0.state.over }).count < Self.most else { throw Failure("\(Self.most) tasks are in line already") }
            guard d["after"] == nil || !after.isEmpty && after.allSatisfy({ a in mine.contains { $0.id == a } }) else { throw Failure("there is no such task to wait for") }
            let same = with.flatMap { w in mine.contains { $0.id == w } ? w : nil }, later = d["later"] as? Bool ?? false, background = d["background"] as? Bool
            let j: Job
            if d["answers"] != nil {
                // Alone, "the second one" means nothing. So it isn't made a task of its own.
                guard let a = (d["answers"] as? NSNumber).flatMap({ desk.answer($0.intValue, g, spoken: true, after: after.first, also: Array(after.dropFirst()), with: same, later: later, background: background) }) else { throw Failure("there is no such task to answer. Send the whole wish instead") }
                j = a
            } else if Words.isGoOn(g), let id = desk.lastCut, case let isAll = after.isEmpty && same == nil && !later && background == nil && desk.cutOff.contains(id),
                      case let made = isAll ? desk.furtherCutOff(spoken: true) : desk.further(desk.chain(id), spoken: true, after: after.first, also: Array(after.dropFirst()), with: same, later: later, background: background), let first = made.first {
                begun(made)
                told[first.id]?.hasBegun = first.started != nil // this one it hears of right now
                return describe(first).filter { ["task", "state", "line", "why", "background", "later"].contains($0.key) }
            } else { j = desk.add(g, from: "You, by voice", byUser: true, spoken: true, after: after.first, also: Array(after.dropFirst()), with: same, later: later, background: background) }
            tasks.append(j.id)
            starts = starts.filter { s in desk.job(s.key)?.state.over == false }
            starts[j.id] = Start(search: d["search"] as? String, page: d["start_url"] as? String)
            told[j.id] = (j.started != nil, "", Date())
            return describe(j).filter { ["task", "state", "line", "why", "background", "later"].contains($0.key) }
        case "status":
            let some = try d["task"] == nil ? mine.filter { !$0.state.over || ($0.ended?.timeIntervalSinceNow ?? -.infinity) > -600 } : meant()
            return ["tasks": some.map(describe)]
        case "tell":
            guard let id, try !meant().isEmpty else { throw Failure("task is missing") }
            guard desk.tell(id, try words("text"), spoken: true) else { throw Failure("that task is over") }
            // One that they had typed before the call belongs to it from now on, and how it ends is told.
            follow(id)
            return ["ok": true]
        case "open":
            guard let j = try meant().first, id != nil else { throw Failure("task is missing") }
            guard j.state.over, Named.page(of: j) != nil else { throw Failure(j.state.over ? "that task has no page to open" : "that task isn't over yet; use tell") }
            guard desk.turn == nil else { throw Failure("an agent is using the screen right now. The page waits behind the button on the pill") }
            return ["opens": j.id]
        case "settings":
            guard let q = (d["q"] as? NSNumber)?.intValue, let own = desk.questions.first(where: { $0.id == q && $0.kind == .turnOn }), own.job.flatMap(desk.job)?.byUser == true else { throw Failure("that question is gone, or is about something else") }
            guard openSwitch(q) else { throw Failure("the page didn’t come up") }
            return ["ok": true]
        case "pause", "resume":
            if d["do"] as? String == "resume", d["task"] == nil, d["later"] as? Bool == true {
                let started = desk.beginKept()
                started.forEach(follow)
                return ["tasks": started]
            }
            if d["do"] as? String == "resume", let id, case let made = desk.further(desk.chain(id), spoken: true), !made.isEmpty { begun(made); return ["tasks": made.map(\.id)] }
            // What they keep for later begins only when they mean that.
            let some = try meant().filter { !$0.state.over && (d["task"] != nil || !desk.isKept($0.id)) }.map(\.id)
            if d["do"] as? String == "pause" { desk.pause(some) } else {
                let started = some.filter(desk.isPaused)
                desk.resume(some)
                started.forEach(follow)
            }
            return ["tasks": some]
        case "move":
            guard let id, try !meant().isEmpty, let line = (d["line"] as? NSNumber)?.intValue, desk.waiting.contains(where: { $0.id == id }) else { throw Failure("that task isn't waiting in line") }
            // First is now.
            if line <= 1 { let wasPaused = desk.isPaused(id); desk.now(id); if wasPaused { follow(id) }; return ["line": 1] }
            return ["line": desk.move(id, to: line) ?? 1]
        case "stop":
            let all = try meant().filter { !$0.state.over }.map(\.id)
            desk.stop(all)
            return ["stopped": all]
        default: throw Failure("unknown: use hello, warm, call, task, status, tell, open, settings, pause, resume, move or stop. Questions are answered on the screen only")
        }
    }

    /// Tells Talk Back what is new. Called whenever anything at the desk changes. What it can't hear now, it hears when it is back.
    package func update() {
        guard let link else { return }
        // Only the question the pill shows. The others come when it is their turn.
        let shown = desk.question
        for (q, task) in asked where q != shown?.id { asked[q] = nil; link.send(["event": "answered", "q": q].merging(task.map { ["task": $0] } ?? [:]) { a, _ in a }) }
        if let q = shown, asked[q.id] == nil {
            let task = q.job.flatMap(desk.job).flatMap { $0.byUser ? $0.id : nil }
            asked[q.id] = .some(task)
            var kind = [.loginOnce, .signIn, .signInOnce, .safariOnce, .appOnce].contains(q.kind) ? "login" : "\(q.kind)", text = q.text, detail = q.detail
            // One from before knows only "help", and reads the whole text.
            if q.kind == .yourTurn { (kind, text, detail) = link.version >= 5 ? ("signin", q.detail, "") : ("help", "It’s your turn: please sign in to \(q.detail). I’ll go on once you’re in.", "") }
            if q.kind == .prove { (kind, text, detail) = ("help", "It’s your turn: \(q.detail) wants to see that you’re human. I’ll go on once it lets you through.", "") }
            if q.kind == .appOnce { (text, detail) = ("May I work in \(q.detail)?", "") }
            if q.kind == .safariOnce, link.version >= 5 { (text, detail) = ("May I work on \(q.detail) in your Safari\(Session.carried(q.text).map { ", \($0)" } ?? "")?", "") }
            if q.kind == .turnOn, let w = q.needs { (kind, text, detail) = link.version >= 5 ? ("switch", w.name, w.place) : ("help", "One switch is missing: “\(w.name)”. \(w.place)", "") }
            let e: [String: Any] = ["event": "question", "q": q.id, "kind": kind, "who": q.who]
            // What an agent asks is only for the screen: read aloud, it would be an agent talking to the user, or to the model that listens for them.
            link.send(task.map { e.merging(["task": $0, "text": text, "detail": detail]) { a, _ in a } } ?? e)
        }
        for t in tasks {
            guard let j = desk.job(t) else { continue }
            guard j.state.over, j.ended != nil else { news(j, link); continue }
            tasks.removeAll { $0 == t }
            told[t] = nil
            aside[t] = nil
            var e: [String: Any] = ["event": "done", "task": t, "state": j.state.rawValue, "goal": j.wish, "answer": j.answer]
            if let p = j.page { e["page"] = p }
            if j.opened == true { e["opened"] = true }
            if j.background == true { e["background"] = true }
            link.send(e)
        }
    }
    /// That a task has begun, and what it does now, at most every three seconds.
    private func news(_ j: Job, _ link: Link) {
        let was = told[j.id] ?? (false, "", .distantPast), hasBegun = j.started != nil
        if !was.hasBegun, hasBegun { link.send(["event": "started", "task": j.id]) }
        // It has stepped aside for a newer one, or goes on. A moment is nothing to tell.
        if desk.isAside(j.id) {
            let a = aside[j.id] ?? (Date(), false)
            aside[j.id] = a
            if !a.isTold, a.since.timeIntervalSinceNow <= -untilAside { aside[j.id]!.isTold = true; link.send(["event": "paused", "task": j.id]) }
            else if !a.isTold, soon == nil { soon = Task { [weak self] in try? await Task.sleep(for: .seconds(self?.untilAside ?? 0)); self?.soon = nil; self?.update() } }
        } else if let a = aside.removeValue(forKey: j.id), a.isTold { link.send(["event": "started", "task": j.id]) }
        let isDue = was.at.timeIntervalSinceNow < -3, isNew = !j.doing.isEmpty && j.doing != was.doing
        told[j.id] = (hasBegun, isDue && isNew ? j.doing : was.doing, isDue && isNew ? Date() : was.at)
        if isDue, isNew { link.send(["event": "doing", "task": j.id, "text": j.doing]) }
        else if isNew, later == nil { later = Task { [weak self] in try? await Task.sleep(for: .seconds(3)); self?.later = nil; self?.update() } }
    }
}
