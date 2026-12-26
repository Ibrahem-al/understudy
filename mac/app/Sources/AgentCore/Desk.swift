import Foundation

/// Where an agent does its work.
package enum Place: String, Codable, Sendable { case web, app, studio, screen
    var words: String { switch self { case .web: "a hidden web page"; case .app: "a hidden Mac app"; case .studio: "a hidden Roblox Studio"; case .screen: "your screen and cursor" } }
}

/// One task. The user's own are done by the app's model. An agent's is only its place in line: when its turn comes, the agent does the work itself.
package struct Job: Codable, Identifiable, Sendable {
    package enum State: String, Codable, Sendable { case waiting, working, asking, paused, done, failed, stopped
        package var over: Bool { [.done, .failed, .stopped].contains(self) }
    }
    package let id: Int, from: String
    package fileprivate(set) var goal: String
    package fileprivate(set) var place: Place?
    /// Put in line by an agent's first step here, not by the agent in words of its own.
    package fileprivate(set) var isUnnamed = false
    /// Typed or spoken by the user in this app. Never true for anything that came through the connection for agents.
    package let byUser: Bool
    package var state = State.waiting, answer = "", page: String?
    package var created = Date(), started: Date?, ended: Date?
    package var dollars = 0.0, steps = 0, log: [String] = []
    /// Said aloud, so it could have been anybody in the room.
    package var spoken: Bool?
    /// The task that has to be done first.
    package var after: Int?
    /// The others that have to be done first: "when both are finished".
    package var also: [Int]?
    var firsts: [Int] { [after].compactMap(\.self) + (also ?? []) }
    /// The user has said "later" or "add it to the list": it comes after everything else of theirs. When nothing else of theirs was going on, it waits for their go.
    package var later: Bool?
    /// Which connection an agent's task came from. Only that one can ask about it or stop it.
    package var owner: String?
    /// What the user said about it later, oldest first.
    package var added: [String]?
    /// Its page was opened in the user's own browser, because they wanted to see it.
    package var opened: Bool?
    /// The user said not to open its page (true), or to open it after all (false).
    package var background: Bool?
    /// It ended before it was finished, because of the time, its steps or something with Claude, and could go on.
    package var cut: Bool?
    /// The task that this one goes on with.
    package var follows: Int?
    /// It does so because the user has answered what that one asked, and not because it was cut off.
    package fileprivate(set) var answers: Bool?
    /// The sites and apps it has read, and of these the ones where that was the user's alone. A task that goes on with it begins with them.
    package var seen: [String]?, read: [String]?
    /// What it does right now, and why it waits. In our own words, never a page's.
    package var doing = "", why = ""
    /// Where it sits in the waiting line, saved so a reordered list stays in that order across restarts.
    var order: Int?

    enum CodingKeys: CodingKey { case id, goal, from, byUser, state, answer, page, created, started, ended, dollars, steps, log, spoken, after, also, later, added, owner, opened, background, place, cut, follows, answers, seen, read, order }
    init(id: Int, goal: String, from: String, byUser: Bool) { (self.id, self.goal, self.from, self.byUser) = (id, goal, from, byUser) }
    /// What it is called where it shows: a change is part of what was asked for.
    package var title: String { ([goal] + (added ?? [])).joined(separator: " · ") }
    /// The goal with everything the user added.
    package var wish: String { ([goal] + (added ?? []).map { "Later the user added: \($0)" }).joined(separator: "\n") }
}

/// A task as the list shows it.
package struct TaskLine: Equatable, Identifiable, Sendable {
    package static let kept = "kept for later"
    package let id: Int, title: String, status: String, state: Job.State, byUser: Bool
    package let canGoUp: Bool, canGoDown: Bool
    /// Not begun yet.
    package let isInLine: Bool
    package init(id: Int, title: String, status: String, state: Job.State, byUser: Bool, canGoUp: Bool = false, canGoDown: Bool = false, isInLine: Bool = false) {
        (self.id, self.title, self.status, self.state, self.byUser, self.canGoUp, self.canGoDown, self.isInLine) = (id, title, status, state, byUser, canGoUp, canGoDown, isInLine)
    }
}

/// The user said something new while a question was open, so the question is about an old wish.
package struct Withdrawn: Error {}

/// The user has signed in meanwhile, but not from this question. Whether this task may use the login is still to be asked.
package struct SignedIn: Error {}

/// Something only the user can decide.
package struct Question: Identifiable, Sendable {
    /// `loginOnce`: for this task only. `signIn`: the yes comes from the sign-in window, when the user is done there. `signInOnce`: both.
    /// For the user's own tasks, in front of them: `safariOnce` and `appOnce` ask about mail and messages that they haven't named, on a site and in an app. `yourTurn` waits
    /// until they have signed in, `prove` until a page believes that they are human, and `turnOn` until they have switched something on.
    package enum Kind: Sendable, Equatable { case approve, login, loginOnce, signIn, signInOnce, screen, help, safariOnce, appOnce, yourTurn, prove, turnOn
        package var isSigningIn: Bool { self == .signIn || self == .signInOnce }
    }
    package let id: Int, kind: Kind, who: String, text: String, detail: String
    /// The task that asks. None for an agent that works with its own clicks.
    package var job: Int?
    /// For the screen: the app that is brought there. It has to be saved and opened anew for that.
    package var app: String?
    /// For help: the page where the user can do it.
    package var link: URL?
    /// The connection that asks, for an agent's own work, and since when.
    package var owner = "", at = Date()
    /// For a login: an app that is signed in as the user, and not a site.
    package var isApp = false
    /// An agent's call for the user. It stays when the agent ends the piece of work it came from.
    package var isCall = false
    /// What has to be switched on.
    package var needs: Switch?
    /// The hidden page with the button marked that a yes presses. Never kept in a file.
    package var picture: Data?
}
extension Question {
    /// For pictures of the cards.
    package init(sample kind: Kind, who: String, _ text: String, _ detail: String, needs: Switch?) { self.init(id: 1, kind: kind, who: who, text: text, detail: detail, needs: needs) }
}

/// A turn at the user's own screen.
package struct Turn: Identifiable, Sendable {
    package enum State: String, Sendable { case waiting, granted, ended }
    package let id: Int, who: String, reason: String, minutes: Double
    package var owner = ""
    /// The agent's entry in the line that it belongs to. Ends with it.
    package var job: Int?
    package var state = State.waiting, note = "", until: Date?
    /// Given because the user was away, so it ends when they are back.
    package var whileAway = false
    /// The user moved the mouse or pressed a key.
    package var isPaused = false
}

/// The queue: which tasks run, what the user is asked, and whose turn it is at the screen.
@MainActor
package final class Desk {
    package struct Finish { package var state: Job.State, answer: String, page: String?, isOpen = false, isCut = false, dollars = 0.0, steps = 0, log: [String] = [], seen: [String]?, read: [String]?
        package init(state: Job.State, answer: String, page: String? = nil, isOpen: Bool = false, isCut: Bool = false, dollars: Double = 0, steps: Int = 0, log: [String] = [], seen: [String]? = nil, read: [String]? = nil) { (self.state, self.answer, self.page, self.isOpen, self.isCut, self.dollars, self.steps, self.log, self.seen, self.read) = (state, answer, page, isOpen, isCut, dollars, steps, log, seen, read) }
    }
    package typealias Asking = @MainActor (Question.Kind, _ question: String, _ detail: String) async throws -> Bool
    package typealias Worker = @MainActor (Job, @escaping Asking) async -> Finish

    package var changed: () -> Void = {}
    /// Called at once when a turn at the screen ends, before anybody is told.
    package var turnEnded: (Int) -> Void = { _ in }
    /// Whether an agent is in the middle of something in its turn: a step, a question, or the user's screen.
    package var isAtWork: (_ owner: String) -> Bool = { _ in false }
    /// The user has stopped an agent's work (`byUser`), also work that was still waiting, or its turn is over because it did nothing.
    package var lost: (_ owner: String, _ byUser: Bool, _ hadTurn: Bool) -> Void = { _, _, _ in }
    /// What an entry of an agent's says when the user has stopped it.
    static let stoppedByUser = "Stopped by the user."
    /// Agents whose turn it is, and when they last did something. One that does nothing for so long loses its turn: sooner when others wait.
    private var quiet: [Int: Date] = [:], checking: Task<Void, Never>?
    package var patience = (others: 180.0, alone: 600.0)
    /// Whether the user's own mouse and keys are being listened to, which is surer than how long the Mac has been idle.
    package var isWatched: () -> Bool = { false }
    package private(set) var jobs: [Job] = [], questions: [Question] = [], turns: [Turn] = []
    private let file: URL?, worker: Worker, atOnce: Int
    private let away: () -> Double, locked: () -> Bool
    private var running: [Int: Task<Void, Never>] = [:], answers: [Int: CheckedContinuation<Bool, Error>] = [:], last = 0
    /// Tasks that haven't begun, in the order they will. Those that are paused, and what the user said that a task hasn't read yet.
    private var line: [Int] = [], paused: Set<Int> = [], news: [Int: [String]] = [:]
    /// Logins and files that only one task at a time may use, with the task that has them.
    private var holds: [String: Int] = [:], wants: [Int: String] = [:]
    /// So many may be begun at all, with those that are paused or wait for an answer. Each has windows open, which take memory. The user's own start at once up to here.
    static let begun = 6
    /// Agents' tasks leave room for the user's own, also when all of theirs wait for an answer.
    static let begunByAgents = 3
    /// Whether the window where the user signs in to this site is open.
    package var isSigningIn: (String) -> Bool = { _ in false }
    private var clock: Timer?, pace = 0.0

    /// `away` is the time in seconds since the user last touched the Mac.
    package init(file: URL?, atOnce: Int = 2, away: @escaping () -> Double = { 0 }, locked: @escaping () -> Bool = { false }, worker: @escaping Worker) {
        (self.file, self.atOnce, self.away, self.locked, self.worker) = (file, atOnce, away, locked, worker)
        if let file, let d = try? Data(contentsOf: file), let old = try? JSONDecoder().decode([Job].self, from: d) {
            // What the user has put on their list for later is still there.
            let left = old.filter { $0.byUser && !$0.state.over }.map(\.id)
            jobs = old.map { var j = $0; if !j.state.over { if j.byUser, j.later == true, j.started == nil { j.state = .paused } else { (j.state, j.answer, j.ended, j.cut) = (.stopped, "The app was closed before this was finished.", j.ended ?? j.started ?? j.created, j.byUser ? true : nil) } }; return j }
            last = jobs.map(\.id).max() ?? 0
            line = jobs.filter { !$0.state.over }.sorted {
                switch ($0.order, $1.order) {
                case (let a?, let b?): a < b
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): $0.id < $1.id
                }
            }.map(\.id)
            paused = Set(line)
            cutOff = left.filter { i in job(i).map { $0.cut == true && ($0.ended ?? $0.created).timeIntervalSinceNow > -10_800 } == true }
        }
    }
    /// What they had asked for that was still going when the app was last closed, or crashed, and that they haven't gone on with yet. Nothing goes on by itself.
    package private(set) var cutOff: [Int] = []
    @discardableResult package func furtherCutOff(spoken: Bool = false) -> [Job] {
        let all = cutOff
        cutOff = []
        return further(all, spoken: spoken)
    }

    private func number() -> Int { last += 1; return last }
    package func job(_ id: Int) -> Job? { jobs.first { $0.id == id } }
    package var active: [Job] { jobs.filter { running[$0.id] != nil && !$0.state.over } }
    /// Not begun yet, the next one first.
    package var waiting: [Job] { line.compactMap(job) }
    /// The user is asked one thing at a time, and first what their own tasks need. This order is the only one: the pill, the window and Talk Back all go by it.
    package var question: Question? { asking.first }
    /// Everything that can be answered now, the next one first. About the screen only while nobody has it. A call for help can stay for long, and so can signing in.
    package var asking: [Question] {
        func rank(_ q: Question) -> Int? {
            let own = q.job.flatMap(job)?.byUser == true ? 0 : 10
            return switch q.kind {
            case .approve, .login, .loginOnce, .safariOnce, .appOnce: own
            case .yourTurn, .prove, .turnOn: own + 1
            // They are at it in the window for it, so this one comes after everything else.
            case .signIn, .signInOnce: isSigningIn(q.detail) ? 20 : own + 2
            case .screen: turn == nil && !isUserWatching ? own + 3 : nil
            case .help: own + 4
            }
        }
        return questions.enumerated().compactMap { i, q in rank(q).map { ($0, i, q) } }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
    /// What shows at the notch. While a task of theirs waits for something that takes them a while, the next question that is only a yes or a no stands under it.
    package var shown: [Question] {
        let all = asking
        guard let first = all.first, [.yourTurn, .prove, .turnOn].contains(first.kind), let next = all.dropFirst().first(where: { [.approve, .login, .loginOnce, .safariOnce, .appOnce].contains($0.kind) }) else { return Array(all.prefix(1)) }
        return [first, next]
    }
    package var turn: Turn? { turns.first { $0.state == .granted } }
    package func turn(_ id: Int) -> Turn? { turns.first { $0.id == id } }

    // MARK: Tasks

    /// What the user asks for begins at once, before agents' work, and side by side with what they asked for earlier: where both need the same thing, such as one app,
    /// the earlier one steps aside and goes on by itself afterwards. Only their own words put it off: `after` a task that has to be done first, or `later` than
    /// everything else of theirs. `with` is the task they asked for in the same breath, which goes first where only one can.
    @discardableResult package func add(_ goal: String, from: String, byUser: Bool, spoken: Bool = false, after: Int? = nil, also: [Int] = [], with: Int? = nil, later isLater: Bool = false, background: Bool? = nil, owner: String? = nil, place: Place? = nil, isUnnamed: Bool = false, isPaused: Bool = false, added: [String]? = nil, follows: Int? = nil, answers: Bool = false) -> Job {
        var j = Job(id: number(), goal: goal, from: from, byUser: byUser)
        (j.added, j.follows, j.answers) = (added, follows, answers ? true : nil)
        (j.spoken, j.after, j.also, j.owner) = (spoken ? true : nil, after, also.isEmpty ? nil : also, owner)
        (j.place, j.isUnnamed) = (place, isUnnamed)
        if isPaused { j.state = .paused; paused.insert(j.id) } // it begins when the user lets it
        if byUser {
            // What they said last counts, and that is known when it goes on with something.
            j.background = added != nil ? background : background == true || Words.background(goal) == true ? true : nil
            if isLater { j.later = true; if !jobs.contains(where: { $0.byUser && !$0.state.over && !isKept($0.id) }) { j.state = .paused; paused.insert(j.id) } }
            rank(j.id, behind: with)
        }
        jobs.append(j)
        // The user's own go before those of agents.
        line.insert(j.id, at: !byUser ? line.count : !isLater && after == nil ? 0 : line.firstIndex { job($0)?.byUser == false } ?? line.count)
        next()
        save()
        return job(j.id)!
    }

    /// What the user has typed: goes on with a cut-off task, waits for all open tasks when they said "when that's/both are finished", or begins at once.
    @discardableResult package func typed(_ text: String) -> Job {
        if Words.isGoOn(text), let id = lastCut {
            if let first = (cutOff.contains(id) ? furtherCutOff() : further(chain(id))).first { return first }
        }
        let d = Words.deferred(text)
        var open = d?.after == true ? jobs.filter { $0.byUser && !$0.state.over && !isKept($0.id) } : []
        if d?.after == true, open.isEmpty {
            // It may have ended while they were typing. Without a recent task, keep their words whole.
            let last = jobs.filter { $0.byUser && $0.state.over }.max { ($0.ended ?? $0.created, $0.id) < ($1.ended ?? $1.created, $1.id) }
            guard let last, (last.ended ?? last.created).timeIntervalSinceNow > -60 else { return add(text, from: "You", byUser: true) }
            open = [last]
        }
        return add(d?.goal ?? text, from: "You", byUser: true, after: open.first?.id, also: Array(open.dropFirst().map(\.id)), later: d?.after == false)
    }

    /// The same once more, with everything they had changed about it.
    @discardableResult package func again(_ id: Int) -> Job? {
        guard let j = job(id), j.byUser, j.state.over else { return nil }
        // "The second one" only means something together with what was asked, also when the task was cut off after that and went on.
        let asked = (before(id) + [j]).last { $0.answers == true }?.follows
        return add(j.goal, from: "You", byUser: true, background: j.background, added: j.added, follows: asked, answers: asked != nil)
    }
    /// Goes on with one that ended before it was finished, and with the rest of its chain. The new one is told what was done already.
    @discardableResult package func further(_ id: Int, spoken: Bool = false, after: Int? = nil, also: [Int] = [], with: Int? = nil, later: Bool = false, background: Bool? = nil) -> Job? {
        further(chain(id), spoken: spoken, after: after, also: also, with: with, later: later, background: background).first { $0.follows == id }
    }
    /// This one, and all that has to be done before or after it and can go on as well: the last step never goes on alone.
    package func chain(_ id: Int) -> [Int] {
        guard let j = job(id), j.byUser, j.state.over, j.cut == true else { return [] }
        var all: Set = [id], n = 0
        while all.count > n {
            n = all.count
            for j in jobs where j.cut == true && (!all.isDisjoint(with: j.firsts) || all.contains { job($0)?.firsts.contains(j.id) == true }) { all.insert(j.id) }
        }
        return all.sorted()
    }
    /// Goes on with these, in their order. `after`, `also`, `with` and `later` are for those that wait for none of the others. Returns the new ones.
    @discardableResult package func further(_ all: [Int], spoken: Bool = false, after: Int? = nil, also: [Int] = [], with: Int? = nil, later: Bool = false, background: Bool? = nil) -> [Job] {
        var order: [Int] = [], seen: Set<Int> = [], map: [Int: Int] = [:]
        func visit(_ i: Int) {
            guard all.contains(i), seen.insert(i).inserted else { return }
            job(i)?.firsts.forEach(visit)
            order.append(i)
        }
        all.forEach(visit)
        return order.compactMap(job).filter { $0.byUser && $0.state.over && $0.cut == true }.map { j in
            edit(j.id) { $0.cut = nil }
            let isBehind = j.firsts.contains { map[$0] != nil }
            let firsts = isBehind ? j.firsts.map { map[$0] ?? $0 } : [after].compactMap(\.self) + also + j.firsts.filter { job($0)?.state.over == false }
            let made = add(j.goal, from: j.from, byUser: true, spoken: spoken || j.spoken == true, after: firsts.first, also: Array(firsts.dropFirst()), with: isBehind ? nil : with, later: later && !isBehind, background: background == true ? true : j.background, added: j.added, follows: j.id)
            map[j.id] = made.id
            return made
        }
    }
    /// Whether the user can still go on with this finished task.
    package func canAnswer(_ id: Int) -> Bool {
        guard let j = job(id), j.byUser, [.done, .failed].contains(j.state) else { return false }
        return (j.ended ?? j.created).timeIntervalSinceNow > -600
    }
    /// The user answers what a task of theirs has asked at its end: "which one?", "the second one". A new one goes on with it. It has the same wish, and their answer
    /// as what they have added; what was asked is only told as something that was done (`past`), because it can have text from pages in it.
    @discardableResult package func answer(_ id: Int, _ text: String, spoken: Bool = false, after: Int? = nil, also: [Int] = [], with: Int? = nil, later: Bool = false, background: Bool? = nil) -> Job? {
        guard canAnswer(id), let j = job(id) else { return nil }
        edit(id) { $0.cut = nil }
        // "Don't open anything yet" was said until now.
        let still = ([j.goal] + (j.added ?? [])).last { Words.background($0) != nil }.map(Words.isOnlyYet) == true ? nil : j.background
        return add(j.goal, from: j.from, byUser: true, spoken: spoken || j.spoken == true, after: after, also: also, with: with, later: later, background: background ?? Words.background(text) ?? still, added: (j.added ?? []) + [text], follows: id, answers: true)
    }
    /// "Go on", when the last thing of theirs that ended wasn't finished.
    package var lastCut: Int? {
        guard let j = jobs.filter({ $0.byUser && $0.state.over }).max(by: { ($0.ended ?? $0.created, $0.id) < ($1.ended ?? $1.created, $1.id) }), j.cut == true, (j.ended ?? j.created).timeIntervalSinceNow > -10_800 else { return nil }
        return j.id
    }
    /// The tasks that this one goes on with, the first one first.
    package func before(_ id: Int) -> [Job] {
        guard let o = job(id)?.follows, o < id, let j = job(o) else { return [] }
        return before(o) + [j]
    }
    /// What they have done, the oldest first, and what the user answered to. Never the user's words: pages have a say in an answer.
    package func past(_ id: Int) -> [String] {
        guard let j = job(id), let o = before(id).last else { return [] }
        var all = past(o.id) + o.log
        if let p = o.page { all.append("the last page was \(p)") }
        if j.answers == true { all.append(Self.ended(o.answer)) }
        return all
    }
    package static func ended(_ answer: String) -> String { "it ended with this answer, and the user added something: \(answer.prefix(1500))" }

    /// Gives a task that hasn't begun another place in line, counted from 1. Returns the place it got.
    @discardableResult package func move(_ id: Int, to place: Int) -> Int? {
        guard let i = line.firstIndex(of: id) else { return nil }
        line.remove(at: i)
        let at = min(max(place, 1) - 1, line.count)
        line.insert(id, at: at)
        next()
        save()
        return at + 1
    }
    /// "Do that one first": a task of the user's that hasn't begun is done now, whatever they had said about it before.
    package func now(_ id: Int) {
        guard let i = line.firstIndex(of: id), job(id)?.byUser == true else { return }
        line.remove(at: i)
        line.insert(id, at: 0)
        paused.remove(id)
        edit(id) { ($0.later, $0.after, $0.also, $0.state) = (nil, nil, nil, .waiting) }
        rank(id)
        next()
        save()
    }
    /// Whether it lies on the user's list until they say go.
    package func isKept(_ id: Int) -> Bool { paused.contains(id) && line.contains(id) && job(id)?.later == true }
    /// "Do what's on my list": the first at once, and each of the others when everything before it is done.
    @discardableResult package func beginKept() -> [Int] {
        let all = line.filter(isKept)
        for id in all.dropFirst() { paused.remove(id); edit(id) { $0.state = .waiting } }
        if let first = all.first { now(first) }
        return all
    }

    /// The page of a task of the user's own that is over was opened for them.
    package func wasOpened(_ id: Int) { edit(id) { $0.opened = true }; save(); changed() }

    /// Another task, for `j`. What the user asked for is none of the agents' business, and the other way round it isn't ours to say.
    private func name(_ o: Job, for j: Job) -> String { o.byUser == j.byUser && (j.byUser || o.owner == j.owner) ? Words.quote(o.goal) : "another task" }
    /// Why a task can't begin yet although there is room, or nil.
    private func blocked(_ j: Job) -> String? {
        if let a = j.firsts.lazy.compactMap(job).first(where: { !$0.state.over }) { return "it comes after \(name(a, for: j))" }
        if j.later == true, let i = line.firstIndex(of: j.id) {
            // Everything of theirs that is before it. Not what waits for this one or for a later one, and not what they keep for later themselves.
            func isBehind(_ a: Int) -> Bool { a == j.id || isKept(a) || job(a)?.later == true && running[a] == nil && line.firstIndex(of: a).map { $0 >= i } == true }
            func needs(_ o: Job) -> Bool { var all = o.firsts, n = 0; while let a = all.popLast(), n < 50 { if isBehind(a) { return true }; all += job(a)?.firsts ?? []; n += 1 }; return false }
            if let o = jobs.first(where: { o in o.byUser && !o.state.over && o.id != j.id && !isKept(o.id) && (o.later != true || running[o.id] != nil || line.firstIndex(of: o.id).map { $0 < i } == true) && !needs(o) }) { return "it comes after \(name(o, for: j))" }
        }
        // An agent that waits for the user holds up nobody. How many can do that is limited where they ask.
        let theirs = running.keys.compactMap(job).filter { !$0.byUser }, asking = theirs.filter { $0.state == .asking }.count
        if running.count - asking >= Self.begun { return "\(Self.begun) tasks are open already" }
        guard !j.byUser else { return nil }
        // It has one pair of hands, and its windows belong to one piece of work.
        if let o = j.owner, !o.isEmpty, let before = theirs.first(where: { $0.owner == o }) { return "it comes after \(name(before, for: j))" }
        if j.place == .screen, theirs.contains(where: { $0.place == .screen }) { return "another agent is waiting for the screen or using it" }
        if theirs.count - asking >= Self.begunByAgents { return "\(Self.begunByAgents) agents have work open already" }
        return nil
    }
    private func next() {
        // One whose turn depends on another that didn't work out will never run.
        while let j = waiting.first(where: { $0.firsts.compactMap(job).contains { $0.state.over && $0.state != .done } }) {
            over(j.id, .stopped, "The task before it didn't work.")
            // It can go on together with that one, or alone when it had begun once.
            if j.firsts.compactMap(job).allSatisfy({ !$0.state.over || $0.state == .done || $0.cut == true }) || before(j.id).contains(where: { $0.started != nil }) { edit(j.id) { $0.cut = true }; save() }
        }
        for j in waiting {
            let why = blocked(j), busy = jobs.filter { $0.state == .working }.count
            edit(j.id) { $0.why = why ?? "" }
            // The user's own never wait for a place.
            if why == nil, !paused.contains(j.id), j.byUser || busy < atOnce { start(j.id) }
        }
        changed()
    }
    /// Ends a task that isn't running.
    private func over(_ id: Int, _ s: Job.State, _ answer: String) {
        line.removeAll { $0 == id }
        if job(id)?.byUser == false { running[id] = nil }
        forget(id)
        edit(id) { ($0.state, $0.answer, $0.ended, $0.why, $0.doing) = (s, answer, Date(), "", "") }
        save()
    }
    private func forget(_ id: Int) {
        paused.remove(id)
        (news[id], wants[id], quiet[id], pictures[id]) = (nil, nil, nil, nil)
        (ranks[id], inStep[id], cameBack[id], aside[id]) = (nil, nil, nil, nil)
        fronts.remove(id)
        giveHands(id)
        holds = holds.filter { $0.value != id }
    }

    private func edit(_ id: Int, _ f: (inout Job) -> Void) { if let i = jobs.firstIndex(where: { $0.id == id }) { f(&jobs[i]) } }

    private func start(_ id: Int) {
        line.removeAll { $0 == id }
        edit(id) { ($0.state, $0.started, $0.why) = (.working, Date(), "") }
        guard let j = job(id) else { return }
        // Nothing of ours works on an agent's task. This only keeps its place.
        guard j.byUser else { running[id] = Task {}; quiet[id] = Date(); return checkQuiet() }
        // From this moment on, or an agent could get the screen just before it says so itself.
        if isFront(j) { fronts.insert(id); putTurnAside() }
        running[id] = Task { [weak self] in
            guard let self else { return }
            let f = await worker(j) { [weak self] kind, q, d in
                guard let self else { throw CancellationError() }
                return try await ask(kind, who: Home.name, q, d, for: id)
            }
            finish(id, f)
        }
    }
    /// A question that a task waits for. Its place is free meanwhile.
    package func ask(_ kind: Question.Kind, who: String, _ text: String, _ detail: String, for id: Int?, link: URL? = nil, owner: String = "", isCall: Bool = false, needs: Switch? = nil, until isDone: (@MainActor () async -> Bool)? = nil) async throws -> Bool {
        // It does nothing meanwhile, so another task of the user's needn't wait for it.
        let step = id.flatMap { inStep.removeValue(forKey: $0) }, had = id.map(giveHands) == true
        if let id { edit(id) { if !$0.state.over { $0.state = .asking } } }
        defer { if let id { goOn(id); if let step, running[id] != nil { inStep[id] = step } } }
        let yes = try await ask(kind, who: who, text, detail, job: id, link: link, owner: owner, isCall: isCall, needs: needs, until: isDone)
        if had, let id { try await takeHands(id) }
        return yes
    }

    // MARK: An agent's turn

    /// What this agent has in line and hasn't finished, the one whose turn it is first.
    package func work(of owner: String) -> Job? {
        guard !owner.isEmpty else { return nil }
        let own = jobs.filter { !$0.byUser && $0.owner == owner && !$0.state.over }
        return own.first { running[$0.id] != nil } ?? waiting.first { j in own.contains { $0.id == j.id } }
    }
    /// Also while it waits for an answer.
    package func isPaused(_ id: Int) -> Bool { paused.contains(id) }
    /// Whether this turn must wait: either the user took back the Mac, or its task is paused.
    package func isTurnPaused(_ t: Turn) -> Bool { t.isPaused || t.job.map(paused.contains) == true }
    package func isTurn(_ id: Int) -> Bool { running[id] != nil && job(id).map { !$0.byUser && !$0.state.over } == true }
    /// The agent has done something.
    package func touch(_ id: Int) { if quiet[id] != nil { quiet[id] = Date() } }
    /// It says now what it is about.
    package func name(_ id: Int, _ goal: String, _ place: Place?) { edit(id) { ($0.goal, $0.place, $0.isUnnamed) = (goal, place ?? $0.place, false) }; save(); changed() }
    /// Its work is done, or it has gone.
    package func finish(_ id: Int, _ s: Job.State, _ answer: String) {
        guard let j = job(id), !j.byUser, !j.state.over else { return }
        // Its turn at the screen too, asked for or running.
        for t in turns where t.job == id && t.state != .ended { end(t.id, s == .stopped ? answer : "done") }
        for (i, q) in questions.enumerated().reversed() where q.job == id { if q.isCall, s != .stopped { questions[i].job = nil } else { drop(q.id) } }
        over(id, s, answer)
        next()
    }
    /// Looks for agents that do nothing, only while one has a turn.
    private func checkQuiet() {
        guard checking == nil else { return }
        checking = Task { [weak self] in
            while let s = self?.patience.others, self?.quiet.isEmpty == false { try? await Task.sleep(for: .seconds(min(15, s / 4))); self?.endQuiet() }
            self?.checking = nil
            if self?.quiet.isEmpty == false { self?.checkQuiet() }
        }
    }
    private func endQuiet() {
        for (id, since) in quiet {
            guard let j = job(id) else { quiet[id] = nil; continue }
            if paused.contains(id) || j.state == .asking || isAtWork(j.owner ?? "") { quiet[id] = Date(); continue }
            let isWanted = waiting.contains { !$0.byUser && !paused.contains($0.id) && $0.firsts.compactMap(job).allSatisfy(\.state.over) }, limit = isWanted ? patience.others : patience.alone
            guard since.timeIntervalSinceNow <= -limit else { continue }
            finish(id, .stopped, "Its turn ended because the agent did nothing for \(Self.length(limit / 60)).")
            lost(j.owner ?? "", false, true)
        }
    }

    private func finish(_ id: Int, _ f: Finish) {
        running[id] = nil
        let late = news[id] != nil
        forget(id)
        edit(id) {
            ($0.doing, $0.why) = ("", "")
            if !$0.state.over { ($0.state, $0.answer) = (f.state, f.answer + (late ? " What you added at the end came too late for this." : "")) }
            ($0.page, $0.opened, $0.dollars, $0.steps, $0.log) = (f.page, f.isOpen ? true : nil, f.dollars, f.steps, f.log)
            ($0.seen, $0.read) = (f.seen, f.read)
            if f.isCut, $0.state == .failed { $0.cut = true }
            $0.ended = Date()
        }
        for q in questions where q.job == id { drop(q.id) } // nobody waits for that answer any more
        save()
        next()
        handOut() // an agent may have waited for the screen, and the user's next task goes first
    }

    package func stop(_ id: Int) {
        guard let j = job(id), !j.state.over else { return }
        guard j.byUser else {
            let had = running[id] != nil
            finish(id, .stopped, Self.stoppedByUser)
            lost(j.owner ?? "", true, had)
            return
        }
        guard let r = running[id] else { over(id, .stopped, "Stopped."); return next() }
        edit(id) { ($0.state, $0.answer, $0.ended) = (.stopped, "Stopped.", Date()) }
        r.cancel()
        save()
        changed()
    }

    /// Everything that isn't over: what runs first, then the line in its order.
    package var lines: [TaskLine] {
        let running = jobs.filter { !$0.state.over && !line.contains($0.id) }, all = waiting
        func status(_ j: Job, _ place: Int?) -> String {
            let who = j.byUser ? "" : "\(j.from)\(j.state == .waiting ? j.place.map { ", for \($0.words)" } ?? "" : ""): "
            return who + { switch j.state {
            case .paused: place == nil ? "paused" : j.later == true ? TaskLine.kept : "paused, not begun"
            case .asking: "waiting for your answer"
            case .waiting: j.why.isEmpty ? (place.map { $0 == 0 ? "next in line" : "number \($0 + 1) in line" } ?? "waiting") : "waiting: \(j.why)"
            default: !j.doing.isEmpty ? j.doing : j.byUser ? "starting" : "its turn"
            } }()
        }
        return running.map { TaskLine(id: $0.id, title: $0.title, status: status($0, nil), state: $0.state, byUser: $0.byUser) }
            + all.enumerated().map { i, j in TaskLine(id: j.id, title: j.title, status: status(j, i), state: j.state, byUser: j.byUser, canGoUp: i > 0, canGoDown: i + 1 < all.count, isInLine: true) }
    }

    // MARK: While it runs

    /// What goes with the next question of this task.
    package func picture(_ d: Data?, for id: Int) { pictures[id] = d }
    private var pictures: [Int: Data] = [:]

    /// After a question or a pause.
    private func goOn(_ id: Int) { touch(id); edit(id) { if [.asking, .paused, .waiting].contains($0.state) { $0.state = paused.contains(id) ? .paused : questions.contains { $0.job == id } ? .asking : aside[id] != nil || wants[id] != nil || stalled.contains(id) ? .waiting : .working } } }

    /// It stops before its next click and keeps its windows. One that hasn't begun keeps its place in line.
    package func pause(_ id: Int) { pause([id]) }
    /// All of them before anything else begins, or a place that gets free would start the next one.
    package func pause(_ ids: [Int]) {
        for id in ids where job(id).map({ !$0.state.over }) ?? false {
            paused.insert(id)
            edit(id) { if $0.state != .asking { $0.state = .paused } }
        }
        if let j = turn?.job, ids.contains(j) { turnMoved(true) }
        handOut() // an agent may have waited for one that is paused now
        next()
    }
    package func resume(_ id: Int) { resume([id]) }
    /// Of several of the user's, the first is the one they see first.
    package func resume(_ ids: [Int]) {
        var resumesTurn = false
        for id in ids.reversed() {
            if isKept(id) { now(id); continue }
            guard paused.remove(id) != nil else { continue }
            line.contains(id) ? edit(id) { $0.state = .waiting } : goOn(id)
            if job(id)?.byUser == true { rank(id) }
            if turn?.job == id { resumesTurn = true }
        }
        putTurnAside()
        if resumesTurn, turnAside == nil, turn?.isPaused == false { turnMoved(false) }
        next()
    }

    /// Something the user adds to a task or changes about it. False when it is over. Never counts as an answer: an open question was about the old wish and is taken back.
    /// `spoken`: from then on the whole task counts as spoken.
    @discardableResult package func tell(_ id: Int, _ text: String, spoken: Bool = false) -> Bool {
        guard let j = job(id), !j.state.over else { return false }
        edit(id) { $0.added = ($0.added ?? []) + [text]; if spoken { $0.spoken = true }; $0.background = Words.background(text) ?? $0.background }
        if running[id] != nil { news[id, default: []].append(text) }
        for q in questions where q.job == id { drop(q.id, Withdrawn()) }
        save()
        changed()
        return true
    }
    package func hasNews(_ id: Int) -> Bool { news[id] != nil }
    /// Whether the user has said something that the task hasn't read, other than that they want to see its page.
    package func hasOtherNews(_ id: Int) -> Bool { news[id]?.contains { !Words.onlyShows($0) } == true }
    /// What the user said since the last time.
    package func readNews(_ id: Int) -> [String] { news.removeValue(forKey: id) ?? [] }

    /// Between two steps: waits while the task is paused, and while a newer one of the user's works in its app or its tab. Throws when it was stopped.
    package func gate(_ id: Int) async throws {
        try Task.checkCancellation()
        guard paused.contains(id) || aside[id] != nil else { return }
        // It can't take the hands from here, so nobody leaves them to it.
        reaching.remove(id)
        let step = inStep.removeValue(forKey: id), had = giveHands(id), wasAside = aside[id] != nil
        defer { if let step, running[id] != nil { inStep[id] = step } }
        while true {
            while paused.contains(id) { try await Task.sleep(for: .milliseconds(250)) }
            guard let key = aside[id]?.min() else { break }
            try await win(key, for: id)
        }
        if wasAside { await cameBack[id]?() }
        if had { try await takeHands(id) }
    }

    // MARK: Side by side in front of the user

    /// Whether a task of the user's works in front of them.
    package var isFront: (Job) -> Bool = { _ in false }
    /// Those that do. Meanwhile no agent gets the screen, and the other way round.
    private var fronts: Set<Int> = []
    package var isUserWatching: Bool { fronts.contains { !paused.contains($0) } }
    /// It works in front of the user from here on, or in the background.
    package func inFront(_ id: Int, _ isOn: Bool = true) {
        guard running[id] != nil else { return }
        if isOn { fronts.insert(id); return putTurnAside() }
        guard fronts.remove(id) != nil else { return }
        (aside[id], holds) = (nil, holds.filter { $0.value != id })
        giveHands(id)
        goOn(id)
        handOut()
        changed()
    }
    /// The user's tasks that are at work in front of them right now. One that is paused or waits for an answer isn't.
    package var atWork: [Int] { fronts.filter { id in running[id] != nil && !paused.contains(id) && !questions.contains { $0.job == id } } }

    /// For what only one can use, the newest goes first, and one that they have answered or let go on counts as new.
    private var ranks: [Int: Double] = [:], count = 0.0
    /// What they asked for in one breath is one request and has one number. A newer request has a higher one. It stays when a task is over.
    private var requests: [Int: Int] = [:]
    package func request(_ id: Int) -> Int { requests[id] ?? 0 }
    /// The newest of them.
    var lastRequest: Int { requests.values.max() ?? 0 }
    /// Of two tasks the one that the user wants to see first: the newer request, and in one request what they said first.
    package func isAhead(_ a: Int, of b: Int) -> Bool { request(a) != request(b) ? request(a) > request(b) : a < b }
    private func rank(_ id: Int, behind other: Int? = nil, isRequest: Bool = true) {
        if isRequest, let r = other.flatMap({ requests[$0] }) { requests[id] = r }
        if let r = other.flatMap({ o in job(o)?.state.over == false ? ranks[o] : nil }) { ranks[id] = (ranks.values.filter { $0 <= r && $0 > r - 0.4 }.min() ?? r) - 0.001; return }
        count += 1
        ranks[id] = count
        if isRequest, other == nil || requests[id] == nil { requests[id] = Int(count) }
    }
    /// What a task had, such as an app, and gave to a newer one, until it has it again.
    private var aside: [Int: Set<String>] = [:]
    /// Whether it waits until another one of theirs is done.
    package func isAside(_ id: Int) -> Bool { aside[id] != nil || stalled.contains(id) }
    /// Whether it can't get on because another one has what it needs, or had it taken away by one.
    func waits(_ id: Int) -> Bool { aside[id] != nil || wants[id] != nil }
    package func holder(_ key: String) -> Int? { holds[key] }
    /// The tasks that are in the middle of a step right now. True for one in the user's own app, which has to be finished before anybody else begins there.
    private var inStep: [Int: Bool] = [:]
    package func step(_ id: Int, _ isOn: Bool, inApp: Bool = false) { inStep[id] = isOn && running[id] != nil ? inApp : nil }
    /// Called when a task has back what it gave to a newer one, before its next step.
    package var cameBack: [Int: @MainActor () async -> Void] = [:]

    /// Waits until this task has what only one can work in: an app of the user's, or a tab. The newest of their tasks goes first, and an older one steps aside between
    /// two steps of its own.
    package func take(_ key: String, for id: Int) async throws {
        try await gate(id)
        if holds[key] != id { try await win(key, for: id) }
    }
    private func win(_ key: String, for id: Int) async throws {
        // While it waits it is in nobody's way itself, or two could wait for each other.
        let step = inStep.removeValue(forKey: id)
        wants[id] = key
        defer { wants[id] = nil; if let step, running[id] != nil { inStep[id] = step } }
        func rank(_ i: Int) -> Double { ranks[i] ?? 0 }
        func canUse(_ i: Int) -> Bool { !paused.contains(i) && !questions.contains { $0.job == i } }
        let began = Date()
        var asked: (id: Int, at: Date)?
        while true {
            try Task.checkCancellation()
            var other: Int?
            if paused.contains(id) { other = holds[key] ?? id }
            else if let h = holds[key], h != id, running[h] != nil {
                other = h
                if rank(id) > rank(h) || !canUse(h) {
                    if asked?.id != h { asked = (h, Date()) }
                    if aside[h, default: []].insert(key).inserted, let j = job(h) {
                        let why = "it goes on after \(job(id).map { name($0, for: j) } ?? "another task")"
                        edit(h) { if $0.state == .working { $0.state = .waiting }; $0.why = why }
                        changed()
                    }
                    // What it does in a page of its own hurts nobody, and isn't waited for long.
                    if inStep[h] == nil || inStep[h] == false && asked!.at.timeIntervalSinceNow < -1.5 { holds[key] = nil; continue }
                }
            } else { other = wants.filter { $0.value == key && $0.key != id && canUse($0.key) && rank($0.key) > rank(id) }.keys.max { rank($0) < rank($1) } }
            guard let other else { break }
            if other != id, let j = job(id), let o = job(other), j.state == .working || j.state == .waiting {
                let why = "it \(aside[id] != nil ? "goes on" : "comes") after \(name(o, for: j))"
                if j.state != .waiting || j.why != why { edit(id) { ($0.state, $0.why) = (.waiting, why) }; next() }
            }
            try await Task.sleep(for: .milliseconds(began.timeIntervalSinceNow > -5 ? 50 : 250))
        }
        (holds[key], wants[id]) = (id, nil)
        aside[id]?.remove(key)
        if aside[id]?.isEmpty == true { aside[id] = nil }
        edit(id) { $0.why = "" }
        goOn(id)
        changed()
    }

    /// The task that brings something to the front, or clicks and types there, at this moment. Two at once would land in each other's windows.
    private var hands: Int?
    /// Those that would take them now if they were free, and those that have waited for them for so long that the user should know.
    private var reaching: Set<Int> = [], stalled: Set<Int> = []
    /// `taken` names a task that has to be done before.
    package func takeHands(_ id: Int, unless taken: @MainActor () -> Int? = { nil }) async throws {
        guard hands != id else { return }
        let step = inStep.removeValue(forKey: id), began = Date()
        defer {
            reaching.remove(id)
            if let step, running[id] != nil { inStep[id] = step }
            if stalled.remove(id) != nil { edit(id) { $0.why = "" }; goOn(id); changed() }
        }
        while true {
            try await gate(id)
            let other = taken()
            if other == nil { if reachHands(id) { return } } else { reaching.remove(id) }
            if let other, began.timeIntervalSinceNow < -1, stalled.insert(id).inserted, let j = job(id), let o = job(other) {
                let why = "it goes on after \(name(o, for: j))"
                edit(id) { if $0.state == .working { $0.state = .waiting }; $0.why = why }
                changed()
            }
            try await Task.sleep(for: .milliseconds(other == nil ? 25 : 150))
        }
    }
    /// Only if nobody else has them or was asked for something newer.
    private func reachHands(_ id: Int) -> Bool {
        if let h = hands, h != id, running[h] != nil { reaching.insert(id); return false }
        guard !reaching.contains(where: { $0 != id && ranks[$0] ?? 0 > ranks[id] ?? 0 }) else { reaching.insert(id); return false }
        hands = id
        return true
    }
    /// Has them at once, or not at all.
    package func tryHands(_ id: Int) -> Bool {
        guard !paused.contains(id), aside[id] == nil else { return false }
        defer { reaching.remove(id) }
        return hands == id || reachHands(id)
    }
    func hasHands(_ id: Int) -> Bool { hands == id }
    @discardableResult package func giveHands(_ id: Int) -> Bool { guard hands == id else { return false }; hands = nil; return true }

    /// An agent's turn at the screen that waits while the user's own tasks work in front of them.
    private var turnAside: (id: Int, since: Date, wasPaused: Bool)?
    package var isTurnAside: Bool { turnAside != nil }
    /// The agent with a turn has to stop at once, or may go on.
    package var turnMoved: (_ isAside: Bool) -> Void = { _ in }
    private func putTurnAside() {
        guard turnAside == nil, isUserWatching, let t = turn else { return }
        turnAside = (t.id, Date(), t.isPaused)
        edit { $0.isPaused = true }
        turnMoved(true)
    }
    /// The user's tasks need the screen no more, so the agent whose turn it was goes on. That time wasn't its own.
    private func bringTurnBack() {
        guard let a = turnAside, !isUserWatching else { return }
        turnAside = nil
        guard turn?.id == a.id else { return }
        edit { $0.until = $0.until?.addingTimeInterval(-a.since.timeIntervalSinceNow); if !a.wasPaused { $0.isPaused = false } }
        if !a.wasPaused, turn?.job.map(paused.contains) != true { turnMoved(false) }
    }
    package func doing(_ id: Int, _ what: String) {
        guard let j = job(id), !j.state.over, j.doing != what else { return }
        edit(id) { $0.doing = what }
        changed()
    }

    /// Waits until no other task uses this login or file. `what` is "login" or "file".
    package func hold(_ key: String, _ what: String, for id: Int) async throws {
        // One that is paused doesn't take it either.
        try await gate(id)
        while let other = holds[key], other != id, let o = job(other), running[other] != nil, let j = job(id) {
            // Two that each have what the other wants would wait for ever.
            var h: Int? = other
            while let k = h.flatMap({ wants[$0] }) { h = holds[k]; if h == id { throw Failure("another task is using the same \(what) and is waiting for this one") } }
            wants[id] = key
            // Its place is free while it waits. Said once, so nothing is drawn again and again.
            let why = "\(name(o, for: j)) is using the same \(what)"
            if let j = job(id), j.state == .working || j.state == .waiting && j.why != why { edit(id) { ($0.state, $0.why) = (.waiting, why) }; next() }
            do { try await Task.sleep(for: .milliseconds(250)); try await gate(id) } catch { wants[id] = nil; throw error }
        }
        (wants[id], holds[key]) = (nil, id)
        if job(id)?.state == .waiting { edit(id) { $0.why = "" }; goOn(id); changed() }
    }

    /// Those that wait go first, or they would take the places of those that end.
    package func stop(_ ids: [Int]) { for i in line.reversed().filter(ids.contains) + ids where job(i)?.state.over == false { stop(i) } }

    /// The Stop button: everything ends, also what was still waiting.
    package func stopAll() {
        stop(jobs.filter { !$0.state.over }.map(\.id))
        takeBack("the user stopped it")
        for t in turns where t.state != .ended { end(t.id, "the user stopped it") }
        for q in questions { answer(q.id, false) }
    }

    /// The app closes. Nothing goes on, but in the file it stays as it is now: next time what wasn't finished has "Go on", and what is kept for later is still there.
    package func shutDown() {
        save()
        isClosed = true
        stopAll()
    }
    private var isClosed = false

    /// Nothing of an agent's goes on, and none has the screen.
    package func stopAgents() {
        stop(jobs.filter { !$0.byUser && !$0.state.over }.map(\.id))
        openUntil = nil
        for t in turns where t.state != .ended { end(t.id, "the user has switched this off for agents") }
    }

    /// Waits until it is this task's turn, or it is over.
    package func wait(turn id: Int, seconds: Double) async -> Job? {
        let end = Date().addingTimeInterval(seconds)
        while let j = job(id), !j.state.over, running[id] == nil || paused.contains(id), Date() < end { do { try await Task.sleep(for: .milliseconds(250)) } catch { break } }
        return job(id)
    }
    package func wait(_ id: Int, seconds: Double) async -> Job? {
        let end = Date().addingTimeInterval(seconds)
        while let j = job(id), !j.state.over || running[id] != nil, Date() < end { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { break } }
        return job(id)
    }

    private func save() {
        guard let file, !isClosed else { return }
        // What isn't over stays, however much has come since.
        let needed = Set(jobs.filter { !$0.state.over }.flatMap(\.firsts)) // whether that one worked out is still asked
        let old = Set(jobs.filter(\.state.over).sorted { $0.ended ?? $0.created < $1.ended ?? $1.created }.dropLast(200).map(\.id)).subtracting(needed)
        if !old.isEmpty { jobs.removeAll { old.contains($0.id) } }
        let places = Dictionary(uniqueKeysWithValues: line.enumerated().map { ($1, $0) })
        let out = jobs.filter { !$0.isUnnamed }.map { var j = $0; j.order = places[j.id]; return j }
        try? JSONEncoder().encode(out).write(to: file, options: .atomic)
    }

    // MARK: Questions

    var looksEvery = 1.0

    /// `isDone` is looked at every second: when what the question is about has happened, that is the yes.
    package func ask(_ kind: Question.Kind, who: String, _ text: String, _ detail: String, job: Int? = nil, link: URL? = nil, owner: String = "", isCall: Bool = false, needs: Switch? = nil, until isDone: (@MainActor () async -> Bool)? = nil) async throws -> Bool {
        // An app and a site can have the same name, such as zoom.us.
        let isApp = kind == .login && detail.hasSuffix(Logins.app)
        let picture = job.flatMap { pictures.removeValue(forKey: $0) }
        let q = Question(id: number(), kind: kind, who: who, text: Words.clean(text), detail: Words.clean(isApp ? String(detail.dropLast(Logins.app.count)) : detail), job: job, link: link, owner: owner, isApp: isApp, isCall: isCall, needs: needs, picture: kind == .approve && !isCall ? picture : nil)
        let looking = isDone.map { f in Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.looksEvery ?? 1))
                guard !Task.isCancelled, await f() else { continue }
                self?.answer(q.id, true)
                return
            }
        } }
        defer { looking?.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                if Task.isCancelled { return c.resume(throwing: CancellationError()) }
                answers[q.id] = c
                questions.append(q)
                next() // this task's place is free while the user thinks
            }
        } onCancel: { Task { @MainActor in self.drop(q.id) } }
    }

    private func drop(_ id: Int, _ why: Error = CancellationError()) {
        questions.removeAll { $0.id == id }
        answers.removeValue(forKey: id)?.resume(throwing: why)
        changed()
    }

    /// Whoever asked this is gone or was stopped, so an answer would only be for the next one.
    package func withdraw(owner: String, _ kinds: [Question.Kind] = [.approve, .login, .loginOnce, .signIn, .signInOnce, .help]) {
        for q in questions where !owner.isEmpty && q.owner == owner && kinds.contains(q.kind) { drop(q.id) }
    }

    /// The sign-in window for a site has closed. What the user did there answers only the question that it was opened from, with those that ask
    /// exactly the same. The menu opens it from none.
    package func closedSignIn(_ site: String, saved: Bool, from id: Int?) {
        let q = questions.first { $0.id == id && $0.kind.isSigningIn && $0.detail == site }
        if let q { answer(q.id, saved) }
        if saved { for o in questions where o.kind.isSigningIn && o.detail == site { drop(o.id, SignedIn()) } }
        else if q?.kind == .signIn { for o in questions where o.kind == .signIn && o.detail == site { answer(o.id, false) } }
    }

    package func answer(_ id: Int, _ yes: Bool) {
        guard let q = questions.first(where: { $0.id == id }) else { return }
        func settle(_ q: Question) {
            questions.removeAll { $0.id == q.id }
            // At once, so the pill goes from the question straight back to showing that the task is working.
            if let j = q.job, job(j)?.state == .asking { goOn(j); if job(j)?.byUser == true, running[j] != nil { rank(j, isRequest: false) } }
            answers.removeValue(forKey: q.id)?.resume(returning: yes)
        }
        settle(q)
        // A yes to a login holds for everybody who is waiting for the same one.
        if q.kind == .login || q.kind == .signIn, yes { for o in questions where o.kind == q.kind && o.detail == q.detail && o.isApp == q.isApp { settle(o) } }
        if q.kind == .screen { yes ? grant(id, away: false) : end(id, "the user said no") }
        changed()
    }

    // MARK: The user's screen

    /// Until when the user lets agents have the screen without asking each time.
    package private(set) var openUntil: Date?
    package var isScreenOpen: Bool { openUntil.map { $0 > Date() } ?? false }
    /// Only from the app's own menu.
    package func giveScreen(minutes: Double) {
        openUntil = Date().addingTimeInterval(minutes * 60)
        handOut()
        pacing()
        changed()
    }
    /// Ends whatever uses the screen now, and what was given ahead.
    package func takeBack(_ note: String = "the user took their screen back") {
        openUntil = nil
        if let t = turn { end(t.id, note) } else { pacing(); changed() }
    }
    private func handOut() {
        bringTurnBack()
        guard isScreenOpen, turn == nil, !isUserWatching, !locked(), let t = turns.first(where: { $0.state == .waiting }) else { return }
        questions.removeAll { $0.id == t.id }
        grant(t.id, away: false)
    }

    package func askForScreen(who: String, reason: String, minutes: Double, app: String? = nil, owner: String = "", job: Int? = nil) -> Turn {
        if turns.count > 50 { turns.removeAll { $0.state == .ended } }
        let t = Turn(id: number(), who: who, reason: Words.clean(reason), minutes: min(max(minutes, 0.2), 30), owner: owner, job: job)
        turns.append(t)
        // Its place in the line is free while the user thinks.
        if let job { edit(job) { if !$0.state.over { $0.state = .asking } } }
        questions.append(Question(id: t.id, kind: .screen, who: who, text: t.reason, detail: "for up to \(Self.length(t.minutes))", job: job, app: app))
        handOut()
        pacing()
        next()
        return turn(t.id)!
    }

    static func length(_ m: Double) -> String { m < 1 ? "\(Int((m * 60).rounded())) seconds" : m < 1.5 ? "1 minute" : "\(Int(m.rounded())) minutes" }

    private func grant(_ id: Int, away: Bool) {
        guard let i = turns.firstIndex(where: { $0.id == id && $0.state == .waiting }), turn == nil else { return }
        (turns[i].state, turns[i].whileAway, turns[i].until) = (.granted, away, Date().addingTimeInterval(turns[i].minutes * 60))
        questions.removeAll { $0.id == id }
        if let j = turns[i].job { goOn(j) }
        pacing()
    }

    package func end(_ id: Int, _ note: String) {
        guard let i = turns.firstIndex(where: { $0.id == id }), turns[i].state != .ended else { return }
        (turns[i].state, turns[i].note, turns[i].isPaused) = (.ended, note, false)
        questions.removeAll { $0.id == id }
        if let j = turns[i].job { goOn(j) }
        if turnAside?.id == id { turnAside = nil }
        turnEnded(id)
        handOut()
        pacing()
        changed()
    }

    /// The user touched the Mac during a turn: the agent stops at once, and goes on only when they say so.
    package func pauseTurn() { edit { $0.isPaused = true } }
    package func resumeTurn() { if turnAside != nil { turnAside!.wasPaused = false } else { edit { $0.isPaused = false } } }
    private func edit(_ f: (inout Turn) -> Void) { if let i = turns.firstIndex(where: { $0.state == .granted }) { f(&turns[i]); changed() } }

    /// Runs only while somebody wants or has the screen, or may have it.
    private func pacing() {
        let p = turn.map { $0.whileAway ? 0.25 : 1 } ?? (turns.contains { $0.state == .waiting } || openUntil != nil ? 10 : 0)
        guard p != pace else { return }
        pace = p
        clock?.invalidate()
        clock = p == 0 ? nil : Timer.scheduledTimer(withTimeInterval: p, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        clock?.tolerance = p / 4
    }

    /// Whether agents may use the screen while the user is away.
    package var mayWhileAway: () -> Bool = { true }
    /// Whether something plays, or an app keeps the display awake for them. Somebody who watches a video touches nothing and is there all the same.
    package var isPlaying: () -> Bool = { false }
    package func tick() {
        if let o = openUntil { if o < Date() { openUntil = nil; pacing(); changed() } else if turn == nil, turns.contains(where: { $0.state == .waiting }) { handOut(); changed() } }
        if let t = turn {
            if let u = t.until, u < Date(), turnAside == nil { end(t.id, "the time is up") }
            else if t.whileAway, !isWatched(), away() < 1 { end(t.id, "the user is back") }
            else if t.whileAway, !mayWhileAway() { end(t.id, "the user wants to be asked first") }
            else if locked() { end(t.id, "the Mac was locked") }
        }
        // Away for five minutes: the screen may be used, but never a locked one. Risky steps still wait for the user.
        if turn == nil, mayWhileAway(), !isUserWatching, away() >= 300, !locked(), turns.contains(where: { $0.state == .waiting }), !isPlaying(), let t = turns.first(where: { $0.state == .waiting }) {
            questions.removeAll { $0.id == t.id }
            grant(t.id, away: true)
            changed()
        }
    }
}
