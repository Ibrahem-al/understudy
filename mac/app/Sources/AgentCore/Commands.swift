import Foundation

package struct Settings: Codable, Equatable {
    package var shortcut = "option+space"
    package var agentsMayUse = true
    /// An agent that waits for the user's screen gets it once they have been away for five minutes.
    package var whileAway = true
    /// Dollars. They stop a task that runs away long before the month's limit is reached.
    package var monthLimit = 150.0, dayLimit = 10.0
    /// Hidden Mac apps, through Backstage. Off by default, because they can disturb the user for a moment.
    package var apps = false
    package var backstage = "/Applications/Backstage.app"
    /// The user's own tasks are done in front of them, in their Safari, unless they say "in the background".
    package var front = true
    /// They also read and press in the user's other open apps.
    package var screen = true
    /// It was tried on this Mac that a private window can be told by its name.
    package var tabs = false
    /// Sites the user signed in to in Understudy's own browser. Then those are used, and not Safari. Off by default.
    package var logins = false
    /// Tasks spoken to Talk Back. Off by default.
    package var voice = false
    /// What the user calls sites of their own: {"example.edu": ["schoolweb"]}. Only read, there is no window for it.
    package var names: [String: [String]] = [:]
    package init() {}

    /// Missing or misspelled settings keep their usual value.
    package init(from d: Decoder) throws {
        self.init()
        let c = try d.container(keyedBy: CodingKeys.self)
        shortcut = (try? c.decode(String.self, forKey: .shortcut)) ?? shortcut
        agentsMayUse = (try? c.decode(Bool.self, forKey: .agentsMayUse)) ?? agentsMayUse
        whileAway = (try? c.decode(Bool.self, forKey: .whileAway)) ?? whileAway
        monthLimit = (try? c.decode(Double.self, forKey: .monthLimit)) ?? monthLimit
        dayLimit = (try? c.decode(Double.self, forKey: .dayLimit)) ?? dayLimit
        apps = (try? c.decode(Bool.self, forKey: .apps)) ?? apps
        backstage = (try? c.decode(String.self, forKey: .backstage)) ?? backstage
        front = (try? c.decode(Bool.self, forKey: .front)) ?? front
        screen = (try? c.decode(Bool.self, forKey: .screen)) ?? screen
        tabs = (try? c.decode(Bool.self, forKey: .tabs)) ?? tabs
        logins = (try? c.decode(Bool.self, forKey: .logins)) ?? logins
        voice = (try? c.decode(Bool.self, forKey: .voice)) ?? voice
        names = (try? c.decode([String: [String]].self, forKey: .names)) ?? names
    }
    package static func load() -> Settings { (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: Home.file("settings.json")))) ?? Settings() }
    package func save() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(self).write(to: Home.file("settings.json"), options: .atomic)
    }
}

/// What other agents can ask for, through the command line or MCP. Nothing here can approve a risky step or change a setting.
@MainActor
package final class Commands {
    /// Windows an agent works in with its own clicks.
    private final class Held {
        let key: String, session: Session, who: String, pass = Pass() // for the user's screen
        var apps: [String] = [] // Mac apps it has open
        var used = Date(), busy = 0, closed = false, asking: Asked?, real: Real?
        init(_ k: String, _ s: Session, _ w: String) { (key, session, who) = (k, s, w) }
        /// Something is being pressed or opened in it, and it isn't just waiting for the user's answer.
        var isPressing: Bool { busy > 0 && asking?.isAnswered != false }
        var isHidden: Bool { real.map { [.asking, .over].contains($0.phase) } ?? true }
    }

    /// A question about a step, which an agent asks again and again until it has the answer.
    private final class Asked {
        let what: String, answer: Task<Session.Result, Error>
        var isAnswered = false, asked = Date()
        init(_ w: String, _ a: Task<Session.Result, Error>) { (what, answer) = (w, a); Task { _ = await a.result; self.isAnswered = true } }
    }

    /// An agent's app on the user's screen, from the question until it is out of sight again.
    private final class Real {
        enum Phase { case asking, opening, there, leaving, over }
        let turn: Int, window: Int
        var phase = Phase.asking, released = false, told = false
        var result = Session.Result(text: "") { didSet { told = false } }
        init(_ t: Int, _ w: Int) { (turn, window) = (t, w) }
    }

    private let desk: Desk, opener: (Bool) -> Session.Opener, login: (String, @escaping Desk.Asking) -> Session.Login, allowed: () -> Bool
    private var held: [String: Held] = [:]
    /// Whether this app may press things on the user's screen itself.
    package var mayPress: () -> Bool = { Access.isAllowed }
    package var changed: () -> Void = {}
    /// Whether the user's hands are on the mouse or keys right now.
    package var isUserBusy: () -> Bool = { false }
    /// Whether the user is in a call. The installer asks, so that it doesn't end one.
    package var isCalling: () -> Bool = { false }
    /// Checks that the bundled voice and this app accept each other, without opening the microphone.
    package var checkVoice: () async -> String = { "not installed" }
    /// An agent that needs the user's cursor while macOS doesn't allow it yet, and what for. Shown until the user has seen it.
    package private(set) var blocked: (who: String, reason: String)?
    package func forgetBlocked() { blocked = nil; changed() }

    package init(desk: Desk, allowed: @escaping () -> Bool, login: @escaping (_ who: String, @escaping Desk.Asking) -> Session.Login = { _, _ in { _, _, _ in false } }, opener: @escaping (_ byUser: Bool) -> Session.Opener) { 
        (self.desk, self.allowed, self.opener, self.login) = (desk, allowed, opener, login)
        // At once: whoever ends a turn, nothing more is pressed.
        desk.isAtWork = { [weak self] o in self?.isAtWork(o) ?? false }
        desk.lost = { [weak self] o, byUser, hadTurn in self?.lost(o, byUser, hadTurn) }
        desk.turnEnded = { [weak self] id in self?.turnEnded(id) }
    }

    /// Agents that used their windows in the last moments, for the pill.
    package var busy: [(session: String, who: String)] { held.filter { k, h in h.isHidden && (h.busy > 0 || h.used.timeIntervalSinceNow > -8) }.map { ($0, $1.who) }.sorted { $0 < $1 } }
    /// What the pill's Stop ends. An app that an agent has open but isn't using stays, because it may hold unsaved work.
    package func stopBusy() { for (k, _) in busy where held[k].map({ $0.apps.isEmpty || $0.isPressing }) == true { stop(session: k) }; calls.keys.forEach(forget) }

    /// Mac apps that agents have open, also while they do nothing in them.
    package var apps: [(session: String, who: String, app: String, isOnScreen: Bool)] { held.flatMap { k, h in h.apps.map { (k, h.who, $0, h.session.isOnScreen) } }.sorted { $0.1 < $1.1 } }
    package func stop(session k: String) { if let h = held.removeValue(forKey: k) { end(h); changed() } }
    package func stopAll() {
        let all = held.values
        held = [:]
        calls.keys.forEach(forget)
        all.forEach(end)
        changed()
    }
    /// The user touched the Mac, or lets the agent go on. Apps that we work in on the screen stop between two events; other agents can only be told.
    package func pause(_ isPaused: Bool) { for h in held.values where h.real.map({ ![.asking, .over].contains($0.phase) }) ?? false { isPaused ? h.pass.pause() : h.pass.resume() } }
    /// An app is just being opened on the user's screen. Nothing is pressed yet, and they may go on working until it is there.
    package var isOpening: Bool { held.values.contains { $0.real?.phase == .opening && $0.real?.turn == desk.turn?.id } }
    private func end(_ h: Held) {
        h.closed = true
        h.pass.end() // at once, before anything else is pressed
        h.asking?.answer.cancel()
        desk.withdraw(owner: h.key, [.login, .loginOnce, .signIn, .signInOnce])
        Task { await h.session.close() }
    }

    private func words(_ a: [String: Any], _ k: String, _ most: Int = 4000) throws -> String {
        guard let s = (a[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { throw Failure("\(k) is missing") }
        guard s.count <= most else { throw Failure("\(k) is too long (\(most) characters at most)") }
        return s
    }
    private func number(_ a: [String: Any], _ k: String) -> Double? { ((a[k] as? NSNumber)?.doubleValue ?? (a[k] as? String).flatMap(Double.init)).flatMap { $0.isFinite && abs($0) < 1e9 ? $0 : nil } }

    private func describe(_ j: Job) -> [String: Any] {
        var d: [String: Any] = ["id": j.id, "state": j.state.rawValue, "goal": j.goal, "turn": desk.isTurn(j.id)]
        // Also for a session from before, which can only pass this on.
        if j.state == .working { d["note"] = "it is your turn. Understudy's own assistant works only for the user, so do it yourself now, with open, act and look, and then end it with finish_task (or stop_task, if you don't have that one)" }
        if !j.answer.isEmpty { d["answer"] = j.answer }
        if j.state == .stopped, j.answer == Desk.stoppedByUser { d["stopped_by_user"] = true }
        if let p = j.page { d["page"] = p }
        if j.state == .asking { d["note"] = "waiting for the user's yes or no" }
        if !j.state.over, desk.isPaused(j.id) { d["note"] = wary.contains(j.id) && j.started == nil ? "the user has stopped your work before, so they have to let this one begin, with Go on in the pill" : "the user has paused it" }
        if j.state == .waiting { let n = desk.waiting.firstIndex { $0.id == j.id } ?? 0; d["note"] = !j.why.isEmpty ? j.why : n == 0 ? "it is next, as soon as there is room" : "\(n) before it" }
        return d
    }
    private func describe(_ t: Turn) -> [String: Any] {
        var d: [String: Any] = ["id": t.id, "state": t.state.rawValue]
        if !t.note.isEmpty { d["note"] = t.note }
        if t.state == .granted, let u = t.until { d["seconds_left"] = max(0, Int(u.timeIntervalSinceNow)) }
        if t.isPaused { (d["state"], d["note"]) = ("paused", "the user is using the Mac themselves; don't touch anything until they let you go on") }
        else if t.job.map(desk.isPaused) == true { (d["state"], d["note"]) = ("paused", "the user has paused it; don't touch anything until they let you go on") }
        return d
    }

    /// The task with this id, if it came from this side. The user's own tasks are nobody else's business.
    private func theirs(_ a: [String: Any]) throws -> Job {
        guard let n = number(a, "id"), let j = desk.job(Int(n)), !j.byUser, j.owner == Self.owner(a) else { throw Failure("there is no such task") }
        return j
    }
    private func turn(_ a: [String: Any]) throws -> Int {
        guard let n = number(a, "id"), let t = desk.turn(Int(n)), t.owner == Self.owner(a) else { throw Failure("there is no such turn") }
        return t.id
    }
    /// Which connection this is. Agents tell theirs apart with it, so that they don't get into each other's work. All of them run as the same
    /// user, so it is no secret from a program that goes looking for it.
    private static func owner(_ a: [String: Any]) -> String { (a["session"] as? String).map { String($0.prefix(100)) } ?? "" }

    /// The name an agent gives itself, made safe to show. It can't pass for the user or for this app.
    nonisolated static func name(_ s: String) -> String {
        // Only plain letters: others can look the same.
        let n = String(s.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || " .-_()".unicodeScalars.contains($0)) }.map(Character.init)).trimmingCharacters(in: .whitespaces).prefix(24)
        let l = n.lowercased().filter(\.isLetter)
        return l.isEmpty || s.unicodeScalars.contains { !$0.isASCII && $0.properties.isAlphabetic } || [Home.name.lowercased(), "macos", "apple", "system", "talkback", "backstage", "theuser", "yourmac", "byvoice", "finder", "keychain", "security", "privacy", "password", "icloud", "siri"].contains { l.contains($0) } || (["you", "user", "mac", "me", NSUserName().lowercased()] + NSFullUserName().lowercased().split(separator: " ").map(String.init)).contains(l) ? "An agent" : String(n)
    }

    package func run(_ command: String, _ a: [String: Any], _ name: String) async throws -> [String: Any] {
        if command == "ping" {
            var r: [String: Any] = ["accessibility": Access.isAllowed, "busy": desk.jobs.filter { !$0.state.over }.count + held.count + calls.values.filter { $0.ended == nil }.count + (desk.turn == nil ? 0 : 1) + (isCalling() ? 1 : 0)]
            if a["voice"] as? Bool == true { r["voice"] = await checkVoice() }
            return r
        }
        let who = Self.name(name)
        guard allowed() else { throw Failure("The user has switched this off for agents.") }
        let wait = min(max(number(a, "wait") ?? 45, 0), 600)
        switch command {
        case "queue", "do": // the second one is from sessions that still know a tool for handing work over
            let goal = Words.clean(String(try words(a, "goal").prefix(300))), place = (a["where"] as? String).flatMap(Place.init), owner = Self.owner(a)
            guard desk.waiting.filter({ !$0.byUser }).count < 50 else { throw Failure("50 tasks are waiting already") }
            guard desk.waiting.filter({ !$0.byUser && $0.owner == owner }).count < 10 else { throw Failure("You have ten pieces of work in line already") }
            try sayStopped(owner)
            var j: Job
            // What it has begun without saying what it is about.
            if let now = desk.work(of: owner), now.isUnnamed { desk.name(now.id, goal, place); j = desk.job(now.id) ?? now } else { j = add(goal, who, owner, place) }
            j = await desk.wait(turn: j.id, seconds: wait) ?? j
            desk.touch(j.id)
            return describe(j)
        case "status":
            guard a["id"] != nil else { return ["tasks": desk.jobs.filter { !$0.byUser && $0.owner == Self.owner(a) }.suffix(20).map(describe)] }
            let j = try theirs(a), now = await desk.wait(turn: j.id, seconds: number(a, "wait") == nil ? 0 : wait) ?? j
            desk.touch(j.id)
            if now.state.over { told(Self.owner(a)) }
            return describe(now)
        case "wait":
            // For a command that waits in the background, which may be started by another of the agent's shells. So it says nothing but whether it is its turn.
            guard let n = number(a, "id"), let j = desk.job(Int(n)), !j.byUser else { throw Failure("there is no such task") }
            let now = await desk.wait(turn: j.id, seconds: wait) ?? j
            return describe(now).filter { ["id", "state", "turn", "stopped_by_user"].contains($0.key) }
        case "finish":
            let owner = Self.owner(a)
            guard let j = a["id"] == nil ? desk.work(of: owner) ?? desk.jobs.last(where: { !$0.byUser && !owner.isEmpty && $0.owner == owner }) : try theirs(a) else { throw Failure("you have no work in line") }
            if let no = try await tidy(owner, j, who, wait) { return no }
            guard desk.job(j.id)?.state.over == false else { told(owner); return describe(desk.job(j.id) ?? j) }
            let result = Words.clean(String((a["result"] as? String ?? "").prefix(1000)))
            desk.finish(j.id, a["failed"] as? Bool == true ? .failed : .done, result.isEmpty ? "Finished." : result)
            return describe(desk.job(j.id) ?? j)
        case "stop":
            let j = try theirs(a)
            if let no = try await tidy(Self.owner(a), j, who, wait) { return no }
            told(Self.owner(a))
            desk.finish(j.id, .stopped, "Ended by the agent.")
            return describe(desk.job(j.id) ?? j)
        case "screen":
            let reason = try words(a, "reason", 200), owner = Self.owner(a), isApp = a["window"] != nil
            if isApp { try movable(a, who, reason) }
            // One without a session can't be told apart from others, so it has no place in the line.
            if !owner.isEmpty, let no = try await waitForTurn(owner, who, "Work on your screen", .screen, wait) { return no }
            if isApp { return try await real(a, who, wait) }
            let t = desk.askForScreen(who: who, reason: reason, minutes: number(a, "minutes") ?? 2, owner: owner, job: now(owner)?.id)
            lapse(t.id, owner)
            return describe(await granted(t, wait))
        case "screen_status":
            let n = try turn(a)
            if let r = real(n) { return await describe(r, number(a, "wait") == nil ? 0 : wait) { ![.asking, .opening].contains($0) } }
            return describe(await granted(desk.turn(n)!, number(a, "wait") == nil ? 0 : wait))
        case "release_screen":
            let n = try turn(a)
            if let r = real(n) { r.released = true; return await describe(r, wait) { $0 == .over } }
            desk.end(n, "done")
            return ["state": "ended"]
        case "need": return try await need(a, who, wait)
        case "open", "act", "look", "ask_user", "close":
            do { return try await exact(command, a, who, wait) } catch is CancellationError { told(Self.owner(a)); throw CancellationError() }
        default: throw Failure("there is no command \"\(command)\"")
        }
    }

    // MARK: Its turn

    /// Those whose work the user has stopped and who haven't heard of it yet, and those who have. What these put in line next waits for the user.
    private var stopped: Set<String> = [], warned: Set<String> = []
    /// Entries that wait for the user for this reason.
    private var wary: Set<Int> = []
    private static let isStopped = "The user has stopped your work here. Don't start it again unless they ask"
    /// It is told of it now, in some other way.
    private func told(_ owner: String) { if stopped.remove(owner) != nil { warned.insert(owner) } }
    private func sayStopped(_ owner: String) throws { if stopped.contains(owner) { told(owner); throw Failure(Self.isStopped) } }
    private func add(_ goal: String, _ who: String, _ owner: String, _ place: Place?, isUnnamed: Bool = false) -> Job {
        // Also those it puts in line after that, as long as the user hasn't let the first one begin.
        let isWary = warned.remove(owner) != nil || wary.contains { id in desk.job(id).map { $0.owner == owner && $0.state == .paused && $0.started == nil } == true }, j = desk.add(goal, from: who, byUser: false, owner: owner, place: place, isUnnamed: isUnnamed, isPaused: isWary)
        wary = wary.filter { desk.job($0)?.state == .paused }
        if isWary { wary.insert(j.id) }
        return j
    }
    /// The entry this agent works on right now.
    private func now(_ owner: String) -> Job? { desk.work(of: owner).flatMap { desk.isTurn($0.id) ? $0 : nil } }
    /// Closes what an agent has open when it ends this piece of work, unless another one of its own has the turn. What it has to answer first, or nil.
    private func tidy(_ owner: String, _ j: Job, _ who: String, _ wait: Double) async throws -> [String: Any]? {
        guard held[owner] != nil, now(owner).map({ $0.id == j.id || $0.isUnnamed }) ?? true else { return nil }
        if j.isUnnamed { desk.name(j.id, j.goal, j.place) } // so that closing its window doesn't end it without the result
        let r = try await exact("close", ["session": owner], who, wait)
        guard r["failed"] as? Bool == true else { return nil }
        return ["id": j.id, "state": desk.job(j.id)?.state.rawValue ?? "", "failed": true, "text": "Not finished yet. \(r["text"] ?? "") Answer that, and then finish again."]
    }
    /// At once: whoever ends a turn at the screen, nothing more is pressed.
    private func turnEnded(_ id: Int) {
        for h in held.values where h.real?.turn == id { h.pass.end() }
        // It said nothing about its work but this.
        if let t = desk.turn(id), let j = t.job.flatMap(desk.job), j.isUnnamed, held[t.owner] == nil { desk.finish(j.id, .done, "Finished.") }
    }
    private func isAtWork(_ owner: String) -> Bool {
        if let h = held[owner], h.busy > 0 || h.asking?.isAnswered == false || h.real.map({ $0.phase != .over }) == true { return true }
        return calls[owner].map { $0.ended == nil } == true || desk.turns.contains { $0.owner == owner && $0.state != .ended }
    }
    /// An app that it has open but isn't doing anything in stays, because of unsaved work. The menu can close it.
    private func lost(_ owner: String, _ byUser: Bool, _ hadTurn: Bool) {
        // One that hadn't begun has nothing to do with the work that goes on. The agent hears of it when it asks for that one.
        if byUser { if hadTurn || now(owner) == nil { stopped.insert(owner) } else { warned.insert(owner) } }
        guard hadTurn else { return }
        if byUser { forget(owner) }
        for t in desk.turns where t.owner == owner && t.state != .ended { desk.end(t.id, byUser ? "the user stopped it" : "the agent did nothing") }
        if let h = held[owner], h.apps.isEmpty || byUser && h.isPressing { stop(session: owner) }
    }
    /// Lets an agent go on only in its turn. One that has said nothing about its work is put in line with what it does first. What to answer instead, or nil.
    private func waitForTurn(_ key: String, _ who: String, _ what: String, _ place: Place, _ wait: Double) async throws -> [String: Any]? {
        try sayStopped(key)
        let j = desk.work(of: key) ?? add(what, who, key, place, isUnnamed: true)
        guard let now = await desk.wait(turn: j.id, seconds: wait) else { throw Failure("there is no such task") }
        try sayStopped(key)
        guard !now.state.over else { throw Failure("Your work is off the list: \(now.answer) Put it in line again if it isn't done") }
        guard desk.isTurn(j.id), !desk.isPaused(j.id) else {
            let why = desk.isPaused(j.id) ? "Nothing was done, because \(describe(now)["note"] ?? "") (number \(j.id))." : "It isn't your turn yet, so nothing was done. Your work is in line as number \(j.id)\(describe(now)["note"].map { ": \($0)" } ?? "")."
            return ["text": why, "waiting": true, "id": j.id, "failed": true]
        }
        desk.touch(j.id)
        return nil
    }
    private static func subject(_ address: String) -> (String, Place) {
        switch Session.target(address) {
        case .page(let u), .account(let u): return ("Work on \(Words.clean(u.host() ?? "a web page"))", .web)
        case .app(let n, _), .onScreen(let n, _, _): let s = ((Words.clean(n) as NSString).lastPathComponent as NSString).deletingPathExtension; return ("Work in \(s.prefix(60))", Rules.isStudio(n) ? .studio : .app)
        case .front, .tab, .mine, nil: return ("Work in a hidden window", .web)
        }
    }

    // MARK: What only the user can do

    /// An agent's call for the user, one at a time for each agent. It is about the agent's own work, so a yes counts for nothing in here.
    private final class Call { let what: String, link: String, answer: Task<Bool, Error>; var ended: Date?, asked = Date()
        init(_ w: String, _ l: String, _ t: Task<Bool, Error>) { (what, link, answer) = (w, l, t) }
    }
    private var calls: [String: Call] = [:], refused: [String: Date] = [:]

    private func need(_ a: [String: Any], _ who: String, _ wait: Double) async throws -> [String: Any] {
        let key = try words(a, "session", 100), text = try words(a, "text", 400), isStep = a["kind"] as? String == "allow", what = "\(isStep) \(text)", address = a["link"] as? String ?? ""
        if let c = calls[key] {
            let isSame = c.what == what && (address.isEmpty || address == c.link)
            // An answer counts only for what was on the pill.
            if let e = c.ended, !isSame || e.timeIntervalSinceNow < -600 { calls[key] = nil }
            else if !isSame { throw Failure("The user hasn't answered your last call yet. Call again with exactly the same text to keep waiting for that one") }
        }
        if calls[key] == nil {
            // Somebody who has just said no doesn't want to be asked again at once.
            guard (refused[key]?.timeIntervalSinceNow ?? -.infinity) < -300 else { throw Failure("The user said not now, less than five minutes ago. Go on without it, or tell them in your conversation") }
            guard calls.values.filter({ $0.ended == nil }).count < 6 else { throw Failure("Six agents are waiting for the user already. Try again later") }
            var link: URL?
            if !address.isEmpty {
                guard let u = URL(string: address), u.scheme == "https", u.user() == nil, let h = u.host(), h.contains(".") else { throw Failure("link must be a full https address") }
                link = u
            }
            let c = Call(what, address, Task { [desk, link, job = now(key)?.id] in try await desk.ask(isStep ? .approve : .help, who: who, text, isStep ? "tells \(who) to go ahead. It uses tools of its own, so \(Home.name) can’t check what it does" : "", for: job, link: isStep ? nil : link, owner: key, isCall: true) })
            calls[key] = c
            lapse(key) { [weak self] in self?.calls[key] === c && c.ended == nil ? c.asked : nil } _: { c.answer.cancel() }
            Task { _ = await c.answer.result; c.ended = Date() }
        }
        let c = calls[key]!
        c.asked = .distantFuture
        defer { c.asked = Date() }
        do {
            guard let yes = try await Self.first(c.answer, within: wait) else { return ["state": "waiting"] }
            if calls[key] === c { calls[key] = nil; if !yes { refused[key] = Date() } }
            return ["state": yes ? "yes" : "no"]
        } catch { if calls[key] === c { calls[key] = nil }; if error is CancellationError { try sayStopped(key) }; throw error is CancellationError ? Failure("The call was taken back") : error }
    }
    private func forget(_ key: String) { calls.removeValue(forKey: key)?.answer.cancel() }
    /// A command waits by asking again and again. One that has stopped doing that was ended, and nobody is left to hear the answer. Tools of an agent say
    /// when they go, and may come back for an answer much later, so their questions stay. `since` is when it last asked, or nil when there is an answer.
    private func lapse(_ key: String, since: @escaping () -> Date?, _ end: @escaping () -> Void) {
        guard key.hasPrefix("cli-") else { return }
        Task { [patience] in
            while let d = since() { if d.timeIntervalSinceNow < -patience { return end() }; try? await Task.sleep(for: .seconds(patience / 4)) }
        }
    }
    /// Seconds after which a command's question lapses.
    var patience = 300.0

    /// When somebody last waited for an answer about the screen.
    private var asked: [Int: Date] = [:]
    private func lapse(_ turn: Int, _ owner: String) {
        lapse(owner) { [weak self] in self.flatMap { $0.desk.turn(turn)?.state == .waiting ? $0.asked[turn] ?? Date() : nil } } _: { [weak self] in self?.desk.end(turn, "nobody waits for it any more") }
    }
    private func hasAsked(_ turn: Int) { asked[turn] = desk.turn(turn)?.state == .waiting ? Date() : nil }

    private func granted(_ t: Turn, _ seconds: Double) async -> Turn {
        asked[t.id] = .distantFuture
        defer { hasAsked(t.id) }
        let end = Date().addingTimeInterval(seconds)
        while desk.turn(t.id)?.state == .waiting, Date() < end { try? await Task.sleep(for: .milliseconds(100)) }
        if let now = desk.turn(t.id) { return now }
        var gone = t // cleared away meanwhile
        (gone.state, gone.note) = (.ended, "it is over")
        return gone
    }

    // MARK: An app on the user's screen

    private func real(_ turn: Int) -> Real? { held.values.compactMap(\.real).first { $0.turn == turn } }

    /// The window to bring there. Throws when that can't be, before anybody waits or is asked for it.
    @discardableResult private func movable(_ a: [String: Any], _ who: String, _ reason: String) throws -> (Held, (window: Int, app: String)) {
        guard let h = held[try words(a, "session", 100)], let m = h.session.movable(number(a, "window").map { Int($0) }) else { throw Failure("Only a Roblox Studio that you have open here can be moved to the user's screen. For anything else ask without a window, and work there with your own tools") }
        guard mayPress() else { blocked = (who, Words.clean(reason)); changed(); throw Failure("Using the real cursor needs the user's permission first: System Settings › Privacy & Security › \(Access.pageName), then switch on \(Home.name). They have been told. Go on with what works without it, and ask again later") }
        guard h.real.map({ $0.phase == .over }) ?? true else { throw Failure("You have asked already; see screen_status with id \(h.real!.turn)") }
        return (h, m)
    }
    /// Asks for the user's screen for an app that an agent has open out of sight, and brings it there after a yes.
    private func real(_ a: [String: Any], _ who: String, _ wait: Double) async throws -> [String: Any] {
        let reason = try words(a, "reason", 200), (h, m) = try movable(a, who, reason)
        let minutes = min(max(number(a, "minutes") ?? 2, 0.2), 29)
        blocked = nil
        // A minute more, for opening it there and closing it again.
        let t = desk.askForScreen(who: who, reason: reason, minutes: minutes + 1, app: m.app, owner: Self.owner(a), job: now(h.key)?.id), r = Real(t.id, m.window)
        h.real = r
        lapse(t.id, h.key)
        Task { [weak self] in await self?.carry(r, h, minutes * 60) }
        return await describe(r, wait) { ![.asking, .opening].contains($0) }
    }

    private func carry(_ r: Real, _ h: Held, _ seconds: Double) async {
        defer { h.pass.end(); r.phase = .over; h.used = Date(); changed() }
        func lasts() -> Bool { !h.closed && !r.released && desk.turn(r.turn)?.state == .granted }
        // Also when it was given in the very moment in which a task of the user's took the screen.
        while !h.closed, !r.released, desk.turn(r.turn)?.state == .waiting || lasts() && desk.isTurnAside { try? await Task.sleep(for: .milliseconds(200)) }
        guard lasts() else { return desk.end(r.turn, "not needed any more") }
        func move(_ p: Pass?, left: () -> Void = {}) async {
            // A question about the window where it was means nothing any more.
            h.asking?.answer.cancel()
            h.asking = nil
            do { r.result = try await h.session.move(r.window, to: p, left: left) } catch { r.result = .init(text: error is CancellationError ? "It was stopped." : "\(error)", failed: true) }
        }
        r.phase = .opening
        h.pass.begin()
        if let t = desk.turn(r.turn), desk.isTurnPaused(t) { h.pass.pause() }
        // It is still there when it couldn't be saved after the turn before.
        if h.session.isOnScreen(r.window) { r.result = .init(text: "Window \(r.window) is still on the user's screen.") } else { await move(h.pass) }
        guard h.session.isOnScreen(r.window) else { return desk.end(r.turn, "the window could not be brought to the screen") }
        r.phase = .there
        // They are in the middle of something, so the agent waits until they let it go on.
        if isUserBusy(), desk.turn(r.turn)?.whileAway == false { h.pass.pause(); desk.pauseTurn() }
        changed()
        // Ends early enough to save and close it within the time the user agreed to.
        let end = min(Date().addingTimeInterval(seconds), (desk.turn(r.turn)?.until ?? Date()).addingTimeInterval(-10))
        while lasts(), Date() < end, h.session.isOnScreen(r.window) { try? await Task.sleep(for: .milliseconds(100)) }
        h.pass.end()
        r.phase = .leaving
        if !h.closed, h.session.isOnScreen(r.window) { await move(nil) { desk.end(r.turn, "done") } }
        desk.end(r.turn, "done")
    }

    private func describe(_ r: Real, _ seconds: Double, until enough: (Real.Phase) -> Bool) async -> [String: Any] {
        asked[r.turn] = .distantFuture
        defer { hasAsked(r.turn) }
        let end = Date().addingTimeInterval(seconds)
        while !enough(r.phase), Date() < end { try? await Task.sleep(for: .milliseconds(100)) }
        var d: [String: Any] = desk.turn(r.turn).map(describe) ?? ["id": r.turn, "state": "ended"]
        if r.phase == .opening || r.phase == .leaving { (d["state"], d["seconds_left"]) = ("moving", nil) }
        if r.result.failed { d["failed"] = true }
        if !r.told, enough(r.phase) { (d["text"], r.told) = (r.result.text, true) }
        return d
    }

    // MARK: Exact clicks

    private func exact(_ command: String, _ a: [String: Any], _ who: String, _ wait: Double) async throws -> [String: Any] {
        let key = try words(a, "session", 100), window = number(a, "window").map { Int($0) }
        sweep()
        if a["gone"] != nil {
            forget(key)
            desk.withdraw(owner: key)
            // Nobody is left to use the screen, or to give it back.
            stopped.remove(key)
            warned.remove(key)
            for j in desk.jobs where !j.byUser && j.owner == key && !j.state.over { desk.finish(j.id, .stopped, "The agent has gone.") }
            for t in desk.turns where t.owner == key && t.state != .ended { if let r = real(t.id) { r.released = true } else { desk.end(t.id, "the agent is gone") } }
            if held[key] == nil { return ["text": "Closed."] }
        }
        if command != "close" {
            guard command == "open" || held[key] != nil || stopped.contains(key) else { throw Failure("No window is open. Use open first.") }
            // Before its turn, or one that can't use it would keep it.
            if command == "open", held[key] == nil, held.count >= 4 { throw Failure(Self.isFull) }
            let (what, place) = Self.subject(command == "open" ? a["address"] as? String ?? "" : held[key]?.apps.first ?? "")
            if let no = try await waitForTurn(key, who, what, place, wait) { return no }
        }
        if held[key] == nil {
            guard command == "open" else { throw Failure("No window is open. Use open first.") }
            guard held.count < 4 else {
                if let j = now(key), j.isUnnamed { desk.finish(j.id, .stopped, "There was no room for its window.") }
                throw Failure(Self.isFull)
            }
            var mine: Held?
            let s = Session(askedByUser: false, check: { [desk] in
                if mine?.closed ?? true { throw CancellationError() }
                if let j = desk.work(of: key), desk.isTurn(j.id) { try await desk.gate(j.id) }
                if mine?.closed ?? true { throw CancellationError() }
            }, opener: opener(false), ask: { [desk] q, d in try await desk.ask(.approve, who: who, q, d, for: desk.work(of: key)?.id, owner: key) }, login: login(who) { [desk] k, q, d in
                // Reading the logins takes a moment, in which the agent may have gone or been stopped.
                if mine?.closed ?? true { throw CancellationError() }
                return try await desk.ask(k, who: who, q, d, for: desk.work(of: key)?.id, owner: key)
            })
            s.pictured = { [desk] d in if let j = desk.work(of: key) { desk.picture(d, for: j.id) } }
            mine = Held(key, s, who)
            held[key] = mine
        }
        let h = held[key]!, s = h.session
        // An answer that the agent didn't come back for must not hold up what it does next. After a yes that is the step itself. A no it has to hear
        // first, or the user would soon be asked the same again.
        if h.asking?.isAnswered == true, ["open", "act"].contains(command), let no = await uncollected(h) { return no }
        h.busy += 1
        changed()
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "an agent uses the hidden browser")
        defer {
            ProcessInfo.processInfo.endActivity(awake)
            h.busy -= 1
            h.used = Date()
            if let j = desk.work(of: key), desk.isTurn(j.id) { desk.touch(j.id) }
            // One that opened nothing would keep a place.
            if s.isEmpty, h.busy == 0, h.asking == nil, held[key] === h { (h.closed, held[key]) = (true, nil) }
            if held[key] == nil, let j = desk.work(of: key), desk.isTurn(j.id), j.isUnnamed { desk.finish(j.id, .done, "Finished.") }
            changed()
            Task { [weak self] in try? await Task.sleep(for: .seconds(9)); self?.changed() } // then the pill goes away
            let rest = Self.rest(h) + 1
            Task { [weak self] in try? await Task.sleep(for: .seconds(rest)); self?.sweep() }
        }
        let r: Session.Result
        switch command {
        case "open": r = try await s.open(try words(a, "address", 2000), files: (a["files"] as? [String] ?? []).map { ($0 as NSString).expandingTildeInPath }, keep: a["keep"] as? Bool ?? false, account: a["account"] as? Bool ?? false, why: a["why"] as? String ?? "")
        case "act":
            guard h.asking == nil else { throw Failure("The user hasn't answered your question yet. Call ask_user with the same question to keep waiting.") }
            r = try await s.act((a["actions"] as? [[String: Any]] ?? []).map(Action.init), window: window)
        case "look": r = try await s.look(window: window)
        case "ask_user":
            let q = try words(a, "question", 500), id = number(a, "id").map { Int($0) }, step = a["action"] as? [String: Any]
            let what = "\(window ?? 0) \(id ?? 0) \(step.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }.map { String(decoding: $0, as: UTF8.self) } ?? "") \(q)"
            if h.asking?.isAnswered == true, h.asking?.what != what, let no = await uncollected(h) { return no }
            if let old = h.asking, old.what != what { throw Failure("The user hasn't answered your last question yet. Call ask_user with exactly the same question and step to keep waiting.") }
            if h.asking == nil {
                h.asking = Asked(what, Task { try await s.askUser(q, id: id, action: step.map(Action.init), window: window) })
                let q = h.asking!
                lapse(key) { [weak h] in h?.asking === q && !q.isAnswered ? q.asked : nil } _: { q.answer.cancel() }
            }
            let mine = h.asking!, t = mine.answer
            mine.asked = .distantFuture
            defer { mine.asked = Date() }
            do {
                guard let answer = try await Self.first(t, within: wait) else { return ["text": "The user hasn't answered yet. Call ask_user again with the same question to keep waiting.", "waiting": true] }
                r = answer
            } catch { if h.asking?.answer == t { h.asking = nil }; if error is CancellationError { try sayStopped(key) }; throw error is CancellationError ? Failure("The question was taken back. Ask again if it is still needed") : error }
            h.asking = nil
        default:
            // An agent that is gone can't answer whether to save.
            if let window { r = try await s.close(window) } else if a["gone"] == nil, let q = await s.leave() { r = .init(text: q, failed: true) } else { r = .init(text: "Closed.") }
            if window == nil && !r.failed || s.isEmpty { held[key] = nil; end(h); await s.close() }
        }
        h.apps = await s.apps()
        // Only the place: what a page or an agent says about it has no business in the user's list.
        if held[key] != nil, let j = desk.work(of: key), desk.isTurn(j.id) { let p = await s.place(); if !p.isEmpty { desk.doing(j.id, "working in \(Words.clean(String(p.prefix(60))))") } }
        var d: [String: Any] = ["text": r.text]
        if r.failed { d["failed"] = true }
        if let y = r.yes { d["state"] = y ? "yes" : "no" }
        if let p = r.picture { d["picture"] = p.base64EncodedString() }
        if let s = r.shot { d["shot"] = ["window": s.window, "width": Int(s.size.width), "height": Int(s.size.height)] }
        return d
    }

    private static let isFull = "Four agents have windows open already. Try again later."

    /// Clears away an answer that nobody came back for. What to tell the agent instead of doing anything, if it was a no.
    private func uncollected(_ h: Held) async -> [String: Any]? {
        let answer = try? await h.asking?.answer.value
        h.asking = nil
        guard let answer, answer.yes == false else { return nil }
        return ["text": "Nothing was done now, because the user has answered your question meanwhile. " + answer.text, "failed": true, "state": "no"]
    }

    private final class Slot<T: Sendable> { var result: Result<T, Error>? }
    /// The task's result, or nil when it takes longer than this. The task goes on either way.
    static func first<T: Sendable>(_ t: Task<T, Error>, within seconds: Double) async throws -> T? {
        let slot = Slot<T>(), end = Date().addingTimeInterval(seconds)
        Task { @MainActor in slot.result = await t.result }
        repeat { try await Task.sleep(for: .milliseconds(50)) } while slot.result == nil && Date() < end
        return try slot.result?.get()
    }

    /// An app may hold unsaved work while the agent does something else, such as writing code. A page has nothing to lose.
    private static func rest(_ h: Held) -> Double { h.apps.isEmpty ? 600 : 10_800 }
    /// Pages nobody used for ten minutes are closed, so a forgotten one takes no memory. Apps after three hours.
    private func sweep() {
        for (k, h) in held where h.busy == 0 && (h.asking?.isAnswered ?? true) && (h.real.map { $0.phase == .over } ?? true) && desk.work(of: k).map({ desk.isPaused($0.id) && $0.started != nil }) != true && h.used.timeIntervalSinceNow < -Self.rest(h) { held[k] = nil; end(h) }
    }
}
