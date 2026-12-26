import AppKit

/// The user's own screen, for a task of theirs that they didn't ask to run in the background: the tabs of their Safari, their apps and what is playing.
/// Agents never get one of these.
///
/// The titles and addresses of tabs stay on this Mac. A tab is found by words that the task names, and the model only hears how many there were.
@MainActor
package final class Front {
    package let safari: SafariBridge
    private let media: (Media) async throws -> String, isTheirTurn: (_ site: String, _ isIn: @escaping @MainActor () async -> Bool) async throws -> Bool, proves: (_ site: String, _ isThrough: @escaping @MainActor () async -> Bool) async throws -> Bool
    let sure: (_ question: String, _ detail: String) async throws -> Bool, free: () async throws -> Void
    /// Whether it was tried on this Mac's Safari that a private window can be told by its name. It can't so far, so the model gets no list, and new pages open in a
    /// window of their own.
    private let knowsPrivate: Bool
    private var hasClosed = false
    let apps: Apps
    /// Whether tasks may read and press in the user's own apps.
    let hasApps: Bool
    /// What the user's hand stops for a moment.
    private var passes: [Pass] = []
    /// What they had in front of them when the task began. An app that has come there since may have been put there by the task, or by a page.
    private let startedIn: String?
    /// How often the user has clicked, scrolled or pressed a key in the apps of this task since then.
    private(set) var touches = 0
    /// The programs it works in.
    private var pids: Set<pid_t> = []
    /// They have pressed something while another app was in front. It may have been the click that brought one of these to the front, and that one can have opened something here.
    private var wasElsewhere = false, elsewhereAt = 0.0
    /// Called before the first step in an app.
    package var startsInApps: () -> Void = {}

    private let knobs: Knobs
    private let isAllowed: (@escaping @MainActor () async -> Bool) async throws -> Bool
    /// What the user's other tasks have before them, and which one this is. Without it, it is the only one.
    private let scene: Scene?, id: Int
    /// Whether the user is using the mouse or the keyboard right now.
    private let isBusy: () -> Bool
    /// The time that it has waited for the user's hand and for other tasks.
    private(set) var idle = 0.0
    private func idling<T>(_ f: () async throws -> T) async throws -> T { let t = Awake.now; defer { idle += Awake.now - t }; return try await f() }

    /// `turn` waits until the user has signed in at a site by themselves, or doesn't want to, and `proof` until a page believes that they are human. `sure` asks before what can't be brought back. `free` waits while the user is using the mouse or the keyboard.
    /// `accessibility` waits until macOS lets us read and press in other apps; without it only Safari, sound and opening apps work.
    package init(safari: SafariBridge, knowsPrivate: Bool, apps: Apps = .init(), media: @escaping (Media) async throws -> String = { try await $0.run() }, turn: @escaping (_ site: String, _ isIn: @escaping @MainActor () async -> Bool) async throws -> Bool,
                 sure: @escaping (_ question: String, _ detail: String) async throws -> Bool, isBusy: @escaping () -> Bool = { true }, free: @escaping () async throws -> Void = {}, accessibility: ((@escaping @MainActor () async -> Bool) async throws -> Bool)? = nil,
                 scene: Scene? = nil, id: Int = 0, knobs: Knobs = .real, proof: ((_ site: String, _ isThrough: @escaping @MainActor () async -> Bool) async throws -> Bool)? = nil) {
        (self.knobs, proves) = (knobs, proof ?? turn)
        (self.safari, self.knowsPrivate, self.apps, self.media, isTheirTurn, self.sure, self.free) = (safari, knowsPrivate, apps, media, turn, sure, free)
        (hasApps, isAllowed) = (accessibility != nil, accessibility ?? { _ in false })
        startedIn = accessibility == nil ? nil : apps.inFront()
        (self.scene, self.id, self.isBusy) = (scene, id, isBusy)
        here = scene?.glance(id, look)
    }
    /// The tab they mean with "this": the one in front when they said it, with how many tabs its window had, whatever another task of theirs has put there by the time it is read.
    private var here: Task<(tab: OpenTab, count: Int)?, Never>?
    /// Called when they say something. Only where there can be other tasks.
    package func glance() { here = scene == nil ? nil : look() }
    private func look() -> Task<(tab: OpenTab, count: Int)?, Never>? {
        safari.isInFront ? Task { [safari] in await safari.glance() } : nil
    }

    /// The user signs in by themselves. False when they don't want to.
    func turn(_ site: String, _ isIn: @escaping @MainActor () async -> Bool) async throws -> Bool { try await isTheirTurn(site, isIn) }
    /// The same where a page wants to see that they are human.
    func prove(_ site: String, _ isThrough: @escaping @MainActor () async -> Bool) async throws -> Bool { try await proves(site, isThrough) }
    /// Before something is done on this page. What they do anywhere else is in nobody's way.
    func handsOff(_ w: SafariSurface) async throws {
        guard safari.isInFront, scene == nil || isBusy() else { return }
        if scene != nil, await !w.isShown() { return }
        try await letGo()
    }
    /// Before something comes to the front, wherever the user is typing right now. `isStep`: before a step in an app, which brings nothing there.
    func letGo(isStep: Bool = false) async throws {
        try await idling(free)
        arrived()
        if !isStep { wasElsewhere = false } // what they did a moment ago hasn't brought them here, so if this app comes to the front now, it was us
        passes.forEach { $0.resume() }
    }

    // MARK: Among the other tasks

    /// Brings something to the front while no other task does, or clicks there.
    func alone<T>(_ f: () async throws -> T) async throws -> T {
        guard let d = scene?.desk else { return try await f() }
        // "Show it first" can come in the middle of a step of its own, or a step can begin meanwhile. That one keeps them.
        let had = d.hasHands(id)
        try await idling { try await d.takeHands(id) }
        defer { if !had, !isStepping { d.giveHands(id) } }
        return try await f()
    }
    /// The user's cursor and keyboard, for one step in an app. `isNeeded`: the step can't do without them, so it waits for its turn.
    func hands(isNeeded: Bool) async throws {
        guard let scene else { return passes.forEach { $0.hands(true) } }
        if isNeeded { try await idling { try await scene.desk.takeHands(id) { scene.taken(for: self.id, .click) } } } else if !scene.may(id, .click) || !scene.desk.tryHands(id) { return }
        isStepping = true
        covering = scene.watched(by: id)
        passes.forEach { $0.hands(true) }
    }
    private var covering: Scene.Shown?
    /// From having the hands for a step until the step is over.
    private var isStepping = false
    /// After the step. `w` is the app it was in.
    func handsDone(_ w: AppSurface) {
        passes.forEach { $0.hands(false) }
        isStepping = false
        guard let scene, scene.desk.giveHands(id), w.isInFront else { return }
        if let covering, !covering.isSeen() { scene.covers(covering, id) }
        shows(w)
    }
    private var shownApps: Set<pid_t> = []
    private func shows(_ w: AppSurface) { shownApps.insert(w.pid); scene?.shows(id, isSeen: w.sight(), bring: w.again()) }
    /// Whether the user has had this app before them for this task. Alone, it opens there.
    func wasInFront(_ w: AppSurface) -> Bool { scene == nil || shownApps.contains(w.pid) }
    /// Because the user has pressed a button for it.
    func now(_ f: () async throws -> Void) async throws { try await alone { wasElsewhere = false; try await f() } }
    /// At the end: what this task has done is what the user sees, unless they are looking at something that goes before it.
    func atEnd(_ f: () async throws -> Bool) async throws -> Bool {
        try await alone {
            guard scene?.may(id, .end) != false else { return false }
            try await letGo()
            return try await f()
        }
    }
    private func page(_ u: URL) async throws -> SafariSurface {
        guard let scene else { try await letGo(); return try await SafariSurface(u, bridge: safari, alone: !knowsPrivate) }
        try await idling { try await scene.letFirst(id) }
        return try await alone {
            if scene.may(id, .open) { try await letGo() }
            // They may have asked for something new while it waited.
            let isBehind = !scene.may(id, .open)
            return try await SafariSurface(u, bridge: safari, alone: !knowsPrivate, in: scene.window(for: id, isShown: !isBehind, safari), isBehind: isBehind, scene: scene, task: id)
        }
    }
    /// A page that the user only wants to have before them. It opens like all the others, and it is looked at whether it came. Nothing is read there.
    package func show(_ u: URL) async throws -> (isThere: Bool, way: Scene.Way) {
        let w = try await own(page(u)), way = (w.sight(), w.again())
        defer { w.halt() }
        return try await (atEnd { try await w.wasShown && way.0() ? true : w.comeForward() }, way)
    }
    /// A tab that is open already. When another task of theirs works in it, that one waits until this one is done.
    private func page(_ t: OpenTab) async throws -> SafariSurface {
        var t = t
        if let scene, let other = scene.page(at: t.tab, besides: id) {
            try await idling { try await scene.desk.take(other.key, for: id) }
            if other.isLive, let u = try await other.here() { t = OpenTab(tab: other.tab, address: u.absoluteString, title: t.title, isShown: t.isShown, isPrivate: t.isPrivate) }
            let w = try await SafariSurface(t, bridge: safari, scene: scene, task: id)
            other.lend(to: w)
            return w
        }
        return try await SafariSurface(t, bridge: safari, scene: scene, task: id)
    }
    /// The user has moved the mouse or pressed something. What is being typed or dragged in an app stops there.
    package func touched() { passes.forEach { $0.pause() } }
    /// Not only moved the mouse, so something else may be in front or selected now. What they type in another app changes nothing here, and neither does what they press in
    /// a window of ours, such as Allow: that isn't told here at all.
    package func pressed() {
        if let p = apps.who(), !pids.isEmpty, !pids.contains(p) { return (wasElsewhere, elsewhereAt) = (true, Awake.now) }
        arrived()
        (touches, lastPress) = (touches + 1, Awake.now)
    }
    /// Counts what they pressed elsewhere if it can have brought them here. Called whenever another app comes to the front, too, because this one may be behind again before anybody looks.
    package func arrived() {
        guard wasElsewhere, isHere else { return }
        wasElsewhere = false
        // A step that needs the keyboard has brought it here since, and not they.
        if passes.contains(where: { $0.broughtAt > elsewhereAt }) { return }
        (touches, lastPress) = (touches + 1, Awake.now)
    }
    private var lastPress = -Double.infinity
    /// An app takes a moment to show what they have just opened in it. Read sooner, it would still show what was there before, and that would pass for what is there now.
    /// `isSure`: for a yes, which nobody can take back. Then even a slow app has had the time.
    func redrawn(isSure: Bool = false) async throws {
        arrived()
        let wait = isSure ? slowest : redraw
        guard Awake.now - lastPress < wait else { return }
        // They are told why nothing happens: it goes on as soon as they pause there.
        if isSure, wait - (Awake.now - lastPress) > 1 { scene?.desk.doing(id, "waiting until you pause in the app it works in") }
        try await idling { while Awake.now - lastPress < wait { try await Task.sleep(for: .milliseconds(20)) } }
    }
    /// They have pressed something so lately that a slow app may not have shown it yet.
    var isFresh: Bool { Awake.now - lastPress < slowest }
    var redraw = 0.5
    private var slowest: Double { redraw * 10 }
    /// Whether an app of this task is in front.
    var isHere: Bool { apps.who().map(pids.contains) ?? true }
    /// This task has its app or its tab back, in which another one of theirs has worked meanwhile. The same field may show another note by now.
    package func cameBack() { touches += 1; returns += 1 }
    /// How often that was.
    private(set) var returns = 0
    func may(_ question: String, _ detail: String) async throws -> Bool { try await sure(question, detail) }
    /// The app they mean with "this". Never this one.
    func inFront() -> String? { startedIn }
    /// One that is open, by the name it shows. Some lie in no folder for apps, such as the Finder.
    func running(_ name: String) -> String? { apps.running().first { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }?.bundleURL.flatMap { Rules.real($0.path) } }
    /// Opens a page in a tab of its own, or works in one that is open already. nil for what isn't in Safari.
    package func surface(_ t: Session.Target) async throws -> Surface? {
        switch t {
        case .front(let u): return try await own(page(u))
        case .tab(let o): return try await own(page(o))
        case .mine(let p, let files):
            try await needAccess()
            // Two tasks in one app would type into each other's work.
            if let scene { try await idling { try await scene.desk.take("app " + p, for: id) } }
            // Once more, because something else could have been put there while the user was asked.
            if let no = Rules.theirApp(p) ?? Rules.files(files, for: p) { throw Failure(no) }
            startsInApps()
            scene?.worksInApp(id)
            return try await alone {
                let pass = Pass()
                if scene?.may(id, .open) != false { try await letGo() }
                let isBehind = scene?.may(id, .open) == false, w = try await apps.work(p, files, pass, isBehind)
                passes.append(pass)
                pids.insert(w.pid)
                if !isBehind, w.isInFront { shows(w) }
                return w
            }
        default: return nil
        }
    }
    /// Waits until macOS lets us read and press in other apps.
    func needAccess() async throws { while !apps.isAllowed() { guard try await isAllowed({ [apps] in apps.isAllowed() }) else { throw Failure("“\(Switch.accessibility.name)” isn’t switched on yet") } } }
    /// From now on the tab is this task's.
    private func own(_ w: SafariSurface) async throws -> SafariSurface { try await scene?.desk.take(w.key, for: id); return w }

    /// What the user allowed one task only.
    @MainActor package final class Grant {
        fileprivate var places: Set<String> = []
        /// How often they were really asked.
        package private(set) var asks = 0
        func ask(_ f: () async throws -> Bool) async throws -> Bool { asks += 1; return try await f() }
        nonisolated package init() {}
    }
    /// The user's own tasks may read and work wherever they lead, without a question. Only their mail and messages are asked about, once for the task, unless their
    /// words send it there: `isMeant` knows those. Off limits stays what is off limits.
    package static func login(grant: Grant = Grant(), isMeant: @escaping @MainActor (_ site: String, _ place: String) -> Bool, _ asking: @escaping Desk.Asking) -> Session.Login {
        { site, why, place in
            let isApp = place.isEmpty, at = isApp ? nil : URL(string: "https://" + place)
            if let at, let no = Rules.site(at, askedByUser: true, signedIn: true) { throw Failure(no) }
            if isMeant(site, place) { return true }
            // google.com and mail.google.com are two places.
            let host = at?.host() ?? site, name = isApp || !(at.map(SafariSurface.holdsMessages) ?? Rules.holdsMessages(host)) ? site : Rules.holdsMessages(host) ? host.replacingOccurrences(of: "www.", with: "") : site + " messages"
            if grant.places.contains(name) { return true }
            guard try await grant.ask({ try await asking(isApp ? .appOnce : .safariOnce, why, name) }) else { return false }
            grant.places.insert(name)
            return true
        }
    }

    // MARK: Tabs

    /// Whether these words stand in a text, as whole words: "you tube" finds YouTube, and "co" doesn't find cooking.
    nonisolated static func has(_ text: String, _ words: String) -> Bool {
        func parts(_ s: String) -> [String] { s.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "['’]", with: "", options: .regularExpression).split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let w = parts(words).joined(), all = parts(text)
        guard w.count > 1 else { return false }
        return all.indices.contains { i in
            var run = ""
            for p in all[i...] {
                run += p
                // "recipe" is also for recipes.
                if run == w || w.count > 3 && run == w + "s" || run.count > 3 && w == run + "s" { return true }
                if run.count > w.count { break }
            }
            return false
        }
    }
    private static func matches(_ t: OpenTab, _ words: String) -> Bool {
        let host = URL(string: t.address)?.host() ?? "", name = host.split(separator: ".").dropLast().filter { !["www", "co", "com"].contains($0) }.joined(separator: " ")
        return has(t.title, words) || has(words.contains(".") ? host : name, words)
    }
    /// The words have to be the user's own. A page could ask for a tab, and that one is open or not would be told by the answer.
    private static func check(_ words: String, _ goal: String) throws {
        guard has(goal, words) else { throw Failure("the user hasn't said \(Words.quote(words)). Use their own words for the tab they mean") }
    }
    private func matching(_ words: String, _ goal: String) async throws -> [OpenTab] {
        try Self.check(words, goal)
        let some = try await safari.tabs().filter { !$0.isPrivate && Self.matches($0, words) }
        guard !some.isEmpty else { throw Failure("no open tab has \(Words.quote(words)) in its title or address") }
        return some
    }
    func shown(forClosing: Bool = false) async throws -> OpenTab {
        let all = try await safari.tabs()
        if let (t, count) = await here?.value {
            let row = all.filter { $0.tab.window == t.tab.window }, same = row.filter { $0.address == t.address }
            if let still = same.first(where: { $0.tab == t.tab }) ?? (same.count == 1 ? same[0] : nil) { return still }
            // Another window may have had the same page all along, so nobody looks for it there.
            if forClosing, row.count < count { throw Failure("that tab isn't there any more, so nothing was closed") }
        }
        guard let t = all.first(where: \.isShown) else { throw Failure("Safari has no open tab") }
        return t
    }
    /// Another tab has come to the front because they asked for it, so that is "this" from now on.
    func forgetThis() { here = nil }
    /// Before the user's eyes, and really there. `always`: they have asked to see it, and otherwise it is only what the task works with.
    func bring(_ t: OpenTab, always: Bool = true) async throws {
        here = nil
        try await alone {
            if !always, scene?.may(id, .open) == false { return }
            try await letGo()
            let put = { [safari] in try await safari.bring({ (t.tab, t.address) }) }
            guard try await put() else { throw Failure("the tab didn't come to the front") }
            scene?.shows(id, isSeen: { [safari] in safari.isSeen(t.tab.window) }, bring: { (try? await put()) == true })
        }
    }
    /// The tab the words mean, or the one in front of the user when there are none. Of several the first, from the front.
    func find(_ words: String, goal: String) async throws -> (tab: OpenTab, count: Int) {
        if words.isEmpty { return try await (shown(), 1) }
        let some = try await matching(words, goal)
        return (some.first(where: \.isShown) ?? some[0], some.count)
    }

    package enum Tabs: String, CaseIterable { case show, close, closeOthers = "close_others", closeAll = "close_all", next, previous, list }
    /// `words` name the tabs, as the user says it. Nothing about a tab is in the answer that the user hasn't said themselves.
    package func tabs(_ what: Tabs, _ words: String = "", goal: String) async throws -> Session.Result {
        do {
            switch what {
            case .show:
                guard !words.isEmpty else { throw Failure("say in `name` which tab") }
                let (t, n) = try await find(words, goal: goal)
                try await bring(t)
                return .init(text: "The tab with \(Words.quote(words)) is in front of the user now." + (n > 1 ? " \(n) tabs have that in their title or address, and this is the first of them." : ""))
            case .close:
                // A page could ask for tabs to be closed. So it takes the user's own word for it, and without that their yes. One tab without a name is the one
                // that was in front when they said it, so that goes only once.
                let said = Words.closings(goal)
                guard !words.isEmpty else {
                    let t = try await shown(forClosing: true)
                    // Also in other words, such as "I'm done with this, close it": it is one tab, and it can be opened again. Only where they have named another one it is asked.
                    let isSaid = said.contains(.thisTab) || said.isEmpty && Words.wantsClosed(goal)
                    if !isSaid || hasClosed, try await !sure("Close the tab in front of you?", "closes one tab in Safari") { throw Failure("the user doesn't want that") }
                    hasClosed = true
                    let r = try await close([t])
                    if !r.failed { here = nil }
                    return r
                }
                let some = try await matching(words, goal), n = some.count
                let isNamed = Words.isNamed(words, in: said, tab: true, count: n), isOne = !isNamed && n == 1 && !hasClosed && said.isEmpty && Words.wantsClosed(goal)
                if isOne { hasClosed = true }
                if !isNamed, !isOne, try await !sure("Close \(n == 1 ? "the tab" : "the \(n) tabs") with \(Words.quote(words)) in the title or address?", "closes \(n == 1 ? "it" : "them") in Safari") { throw Failure("the user doesn't want that") }
                return try await close(some, note: " Those with \(Words.quote(words)) in their title or address.")
            case .closeOthers:
                guard Words.mentionsClosing(goal) else { throw Failure("the user hasn't said that tabs should close") }
                // What they have said plainly counts, whatever the model has made of it.
                var plain: (keep: [String], everywhere: Bool)?
                for c in Words.closings(goal) { if case .others(let k, let e) = c { plain = (k, e) } }
                let names = plain?.keep ?? words.components(separatedBy: CharacterSet(charactersIn: ",;")).flatMap { $0.components(separatedBy: " and ") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return try await closeOthers(but: names, everywhere: plain?.everywhere ?? !names.isEmpty, isSaid: plain != nil, goal: goal)
            case .closeAll:
                guard Words.mentionsClosing(goal) else { throw Failure("the user hasn't said that tabs should close") }
                return try await closeAll(isSaid: Words.closings(goal).contains(.allTabs))
            case .next, .previous:
                let all = try await safari.tabs()
                guard let t = all.first(where: \.isShown) else { throw Failure("Safari has no open tab") }
                let row = all.filter { $0.tab.window == t.tab.window }
                guard row.count > 1, let i = row.firstIndex(of: t) else { throw Failure("there is only one tab") }
                let to = row[(i + (what == .next ? 1 : row.count - 1)) % row.count]
                try await bring(to)
                return .init(text: "The \(what.rawValue) tab is in front of the user now.")
            case .list:
                guard knowsPrivate else { throw Failure("a list of the user's tabs can't be read yet. Tabs can be shown and closed by words from their title or address") }
                let some = try await safari.tabs().filter(Self.mayBeTold)
                return .init(text: some.isEmpty ? "No tab is open that can be listed." : "The user's open tabs. Sites that are off limits and private windows are never in this list:\n" + some.map { "- " + Self.told($0) }.joined(separator: "\n"))
            }
        } catch let e as Failure { return .init(text: "Not done: \(e).", failed: true) }
    }
    private static func told(_ closed: Int, of n: Int) -> String {
        if closed == n { return "Closed \(n) \(n == 1 ? "tab" : "tabs")." }
        return n == 1 ? "The tab is still open: Safari asks something about it, or it changed at that moment." : "Closed \(closed) of \(n) tabs. The others are still open: Safari asks something about them, or they changed at that moment."
    }
    /// Closes them, and counts how many really went.
    private func close(_ some: [OpenTab], note: String = "") async throws -> Session.Result {
        let closed = try await count(closing: some)
        return .init(text: Self.told(closed, of: some.count) + note, failed: closed != some.count)
    }
    /// Whatever they have added by now holds what can't be brought back.
    private func stillWanted() throws { if scene?.desk.hasOtherNews(id) == true { throw Withdrawn() } }
    private func count(closing some: [OpenTab]) async throws -> Int {
        guard !some.isEmpty else { return 0 }
        let before = try await safari.tabs()
        try stillWanted()
        let sent = try await safari.closing(some)
        guard !sent.isEmpty else { return 0 }
        struct Key: Hashable { let window: Int, address: String }
        func byKey(_ list: [OpenTab]) -> [Key: Int] { list.reduce(into: [:]) { $0[Key(window: $1.tab.window, address: $1.address), default: 0] += 1 } }
        func byWindow(_ list: [OpenTab]) -> [Int: Int] { list.reduce(into: [:]) { $0[$1.tab.window, default: 0] += 1 } }
        let wanted = byKey(sent), had = byKey(before), hadW = byWindow(before), windows = Set(sent.map(\.tab.window))
        func verified(_ now: [OpenTab]) -> Int {
            let still = byKey(now), nowW = byWindow(now)
            var perWindow: [Int: Int] = [:]
            for (k, w) in wanted { perWindow[k.window, default: 0] += min(w, max((had[k] ?? 0) - (still[k] ?? 0), 0)) }
            return windows.reduce(0) { $0 + min(perWindow[$1] ?? 0, max((hadW[$1] ?? 0) - (nowW[$1] ?? 0), 0)) }
        }
        // Safari takes a moment for it.
        var closed = 0
        for _ in 0..<10 {
            closed = verified(try await safari.tabs())
            if closed >= sent.count { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        return closed
    }
    /// Every tab, also those in private windows, without telling anybody which. `isSaid`: the user has said it plainly, so nobody asks them again.
    private func closeAll(isSaid: Bool) async throws -> Session.Result {
        let all = try await safari.tabs()
        guard !all.isEmpty else { return .init(text: "Safari has no open tabs.") }
        if !isSaid, try await !sure("Close \(all.count == 1 ? "the one tab" : "all \(all.count) tabs") in Safari?", "closes them in every window. Those of private windows can’t be opened again") { return .init(text: "I closed nothing: the user doesn't want that.", failed: true) }
        return try await close(all)
    }
    /// All but the tabs with these names, or but the one in front. When one of the names fits no tab, nothing closes: it may have been heard wrong.
    private func closeOthers(but names: [String], everywhere: Bool, isSaid: Bool, goal: String) async throws -> Session.Result {
        let all = try await safari.tabs(), front = names.isEmpty ? try await shown(forClosing: true) : nil
        for n in names {
            if !isSaid { try Self.check(n, goal) }
            guard all.contains(where: { Self.matches($0, n) }) else { throw Failure("no open tab has \(Words.quote(n)) in its title or address, so nothing was closed") }
        }
        let some = all.filter { t in front.map { t.tab != $0.tab && (everywhere || t.tab.window == $0.tab.window) } ?? !names.contains { Self.matches(t, $0) } }
        let kept = front != nil ? "the one in front of you" : names.map { Words.quote($0) }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        guard !some.isEmpty else { return .init(text: "No other tab is open.") }
        if !isSaid, try await !sure("Close \(some.count == 1 ? "1 tab" : "\(some.count) tabs") and keep \(kept)?", front == nil || everywhere ? "closes \(some.count == 1 ? "it" : "them") in every window. Those of private windows can’t be opened again" : "closes \(some.count == 1 ? "it" : "them") in Safari") { return .init(text: "I closed nothing: the user doesn't want that.", failed: true) }
        return try await close(some, note: " I kept \(kept).")
    }
    /// Never a bank, a password page or a private window. Of mail and messages only the site, because their titles tell what is in them.
    static func mayBeTold(_ t: OpenTab) -> Bool { !t.isPrivate && URL(string: t.address).map { ["http", "https"].contains($0.scheme) && Rules.site($0, askedByUser: true, signedIn: true) == nil } == true }
    static func told(_ t: OpenTab) -> String {
        let u = URL(string: t.address), host = u?.host()?.replacingOccurrences(of: "www.", with: "") ?? "", isPersonal = u.map { Rules.site($0, askedByUser: false, signedIn: true) != nil } ?? true
        return (isPersonal ? "" : Words.quote(Words.unmarked(String(t.title.prefix(90)))) + ", ") + host + (t.isShown ? " (on show in its window)" : "")
    }

    /// What the user has in front of them, for a task that only says “this”: the name of the app, or of the site in Safari. Nothing of what is on it, nothing at all of what is off limits
    /// (banks, passwords, private windows), and no name that is more than a name. Without `knowsPrivate` any window may be a private one, so not even the site.
    package static func place(app: String?, tab: OpenTab?, knowsPrivate: Bool) -> String? {
        if let app, !Rules.isSafari(app) {
            let name = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
            return Rules.theirApp(app) == nil && name.range(of: #"^[\p{L}\p{N}][\p{L}\p{N} .+&-]{0,29}$"#, options: .regularExpression) != nil ? "the app \(name)" : nil
        }
        guard let tab, mayBeTold(tab), let h = URL(string: tab.address)?.host()?.lowercased(), h.range(of: #"^[a-z0-9.-]{1,60}$"#, options: .regularExpression) != nil else { return nil }
        return knowsPrivate ? "a page of \(h.hasPrefix("www.") ? String(h.dropFirst(4)) : h) in Safari" : "a page in Safari"
    }
    func place() async -> String? {
        if let startedIn, !Rules.isSafari(startedIn) { return Self.place(app: startedIn, tab: nil, knowsPrivate: knowsPrivate) }
        var t = await here?.value?.tab
        if t == nil, safari.isInFront { t = await safari.glance()?.tab }
        return Self.place(app: nil, tab: t, knowsPrivate: knowsPrivate)
    }

    /// The answer when a sentence isn't about Safari after all.
    package static let elsewhere = "elsewhere"
    /// Without a model. `started` is called for all but sound, which needs no turn at the screen.
    package func quick(_ q: Words.Quick, goal: String, started: () async throws -> Void) async throws -> (done: Bool, text: String) {
        func begin() async throws {
            try await started()
            if let d = scene?.desk { try await d.gate(id) }
            try stillWanted()
        }
        if case .media(let m) = q { let r = try await play(m, quick: true); return (!r.failed, r.text) }
        if case .knob(let k) = q { let r = knobs.turn(k); return (r.isDone, r.text) }
        if case .safari(let c) = q {
            // "Zoom in" and "print this" may just as well be about the app they have in front of them.
            guard c.isAboutSafari || safari.isInFront else { return (false, Self.elsewhere) }
            // And on a map it is the map that should come closer.
            if [.zoomIn, .zoomOut].contains(c), Self.isMap((try? await shown())?.address ?? "") { return (false, Self.elsewhere) }
            try await begin()
            let r = try await safari(c, goal: goal)
            return (!r.failed, r.failed ? Words.toThem(r.text).replacingOccurrences(of: "Not done: ", with: "It didn’t work: ") : r.text)
        }
        // The one that is in front while they say it, whatever another task puts there before this one gets its turn.
        let one = [.closeTab, .closeOthers].contains(q) ? try await shown(forClosing: true) : nil
        // Tabs move while this waits. Safari closes only those that are still where they are on this list.
        let others = q == .closeOthers ? try await safari.tabs().filter { $0.tab.window == one?.tab.window && $0.tab != one?.tab } : []
        try await begin()
        if case .settings(let p) = q { return try await open(p) ? (true, "Here you are.") : (false, "System Settings didn't open.") }
        if q == .closeAll {
            let all = try await safari.tabs()
            guard !all.isEmpty else { return (true, "Safari has no open tabs.") }
            // Safari may keep one that asks something, and what they want next goes on all the same. The words say how many stayed.
            let n = try await count(closing: all)
            return (n > 0, Self.told(n, of: all.count))
        }
        let r: Session.Result
        if q == .closeOthers {
            guard !others.isEmpty else { return (true, "No other tab is open here.") }
            r = try await close(others)
        } else if let one { r = try await close([one]) }
        else { r = try await tabs(q == .nextTab ? .next : .previous, goal: goal) }
        return (!r.failed, r.text)
    }

    // MARK: Apps and sound

    package func play(_ m: Media, quick: Bool = false) async throws -> Session.Result {
        let t: String
        do { t = try await media(m) }
        catch let e as Media.NotPaused { return .init(text: e.text, failed: true) }
        return !quick && t == Media.nothing ? .init(text: "The play key started nothing. If they mean something that is in front of them, open that with tab \"\" and press play there. Otherwise open what they want to hear or see.", failed: true) : .init(text: t)
    }

    /// How loud it is, how bright, and dark mode. Only when the user has said something about it.
    package func turn(_ what: String, _ to: String, goal: String) -> Session.Result {
        guard let k = Knob(what, to) else { return .init(text: "Not done: give what as volume, mute, brightness or dark_mode, and to as a number from 0 to 100, up, down, on or off.", failed: true) }
        guard k.isMeant(in: goal) else { return .init(text: "Not done: the user hasn't asked for that.", failed: true) }
        let r = knobs.turn(k)
        return .init(text: r.text, failed: !r.isDone)
    }
    /// A page of System Settings comes to the front. Nothing on it is read or pressed.
    package func settings(_ page: String, goal: String) async throws -> Session.Result {
        guard let p = SettingsPage(rawValue: page) ?? SettingsPage(named: page) else { return .init(text: "Not done: there is no such page. There are: \(SettingsPage.allCases.map(\.rawValue).joined(separator: ", ")).", failed: true) }
        guard p.isMeant(in: goal) else { return .init(text: "Not done: the user hasn't asked for that.", failed: true) }
        return try await open(p) ? .init(text: "That page of System Settings is in front of the user now. What is on it is up to them.") : .init(text: "Not done: System Settings didn't open.", failed: true)
    }
    private func open(_ p: SettingsPage) async throws -> Bool {
        try await alone {
            try await letGo()
            guard apps.settings(p.url) else { return false }
            scene?.shows(id, isSeen: { [apps] in apps.inFront().map { $0.hasSuffix("/System Settings.app") } ?? false }, bring: { [apps] in apps.settings(p.url) })
            return true
        }
    }

    /// Apps on the user's own screen. They are only opened, brought to the front and asked to quit; nothing in them is read or pressed.
    package struct Apps {
        var running: () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }
        var open: (String) async throws -> Void = { _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: $0), configuration: .init()) }
        package var settings: (URL) -> Bool = { NSWorkspace.shared.open($0) }
        package var isAllowed: () -> Bool = { Access.isAllowed }
        /// Safari's menu bar and windows. nil when it isn't open.
        var menus: () -> Eyes? = { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first { !$0.isTerminated }.map { OwnEyes($0.processIdentifier) } }
        package var inFront: () -> String? = { NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0.bundleURL }.flatMap { Rules.real($0.path) } }
        /// The program in front, this one too.
        var who: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        /// Opens it with these files, or brings it to the front, and waits for its window. `isBehind`: what the user has in front of them stays there.
        package var work: (String, [String], Pass, _ isBehind: Bool) async throws -> AppSurface = { path, files, pass, isBehind in
            let c = NSWorkspace.OpenConfiguration(), at = URL(fileURLWithPath: path)
            c.activates = !isBehind
            let a = files.isEmpty ? try await NSWorkspace.shared.openApplication(at: at, configuration: c) : try await NSWorkspace.shared.open(files.map { URL(fileURLWithPath: $0) }, withApplicationAt: at, configuration: c)
            // One that was open and shows no window may have none.
            for n in 0..<150 where !a.isTerminated && (n < 30 || (a.launchDate?.timeIntervalSinceNow ?? 0) > -20) { if a.isFinishedLaunching, Hand.hasWindow(a.processIdentifier) { break }; try await Task.sleep(for: .milliseconds(100)) }
            guard !a.isTerminated else { throw Failure("the app has closed again") }
            let p = a.processIdentifier, isWoken = await Task.detached { await Electron.wake(p, path) }.value, w = AppSurface(theirs: p, path: path, pass: pass)
            if isWoken { w.atEnd = { Electron.rest(p) } }
            return w
        }
        package init() {}
        package init(running: @escaping () -> [NSRunningApplication], open: @escaping (String) async throws -> Void) { (self.running, self.open) = (running, open) }
    }
    /// Whether the user's own words name this app, by what people call it. "An error message" isn't about Messages.
    nonisolated static func isNamed(_ app: String, in goal: String) -> Bool {
        let all = Words.parts(goal)
        return Rules.called(app).map { Words.parts($0).joined() }.contains { w in w.count > 1 && all.indices.contains { i in var run = ""; for p in all[i...] { run += p; if run == w { return true }; if run.count > w.count { break } }; return false } }
    }
    package func app(_ what: String, _ name: String, goal: String) async throws -> Session.Result {
        func no(_ s: String) -> Session.Result { .init(text: "Not done: \(s).", failed: true) }
        switch what {
        case "list": return .init(text: "Open apps, the front one first: " + apps.running().filter { a in (a.bundleURL?.path ?? a.localizedName).map { Rules.isSafari($0) || Rules.theirApp($0) == nil } ?? false }.sorted { $0.isActive && !$1.isActive }.compactMap(\.localizedName).joined(separator: ", ") + ".")
        case "show":
            guard !name.contains("/"), let p = Rules.find(name) ?? running(name) else { return no("there is no app \(Words.quote(name)) on this Mac") }
            let title = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
            guard Self.isNamed(title, in: goal) || Rules.app(p, askedByUser: true) == nil else { return no("the user hasn't named \(title)") }
            return try await alone {
                try await letGo()
                do { try await apps.open(p) } catch { return no("\(title) didn't open") }
                scene?.shows(id, isSeen: { [apps] in apps.inFront() == p }, bring: { [apps] in (try? await apps.open(p)) != nil })
                return .init(text: "\(title) is in front of the user now.")
            }
        case "quit":
            guard let a = apps.running().first(where: { $0.localizedName.map { $0.caseInsensitiveCompare(name) == .orderedSame } == true }) ?? apps.running().first(where: { $0.localizedName.map { Self.has($0, name) } == true }), let title = a.localizedName else { return no("\(Words.quote(name)) isn't open") }
            guard Self.isNamed(title, in: goal) else { return no("the user hasn't named \(title)") }
            guard a.bundleIdentifier != "com.apple.finder", a.processIdentifier != getpid() else { return no("\(title) has to stay open") }
            if !Rules.called(title).contains(where: { Words.isNamed($0, in: Words.closings(goal), tab: false) }), try await !sure("Quit \(title)?", "asks it to quit, as from its own menu") { return no("the user doesn't want that") }
            a.terminate()
            for _ in 0..<50 { if a.isTerminated { return .init(text: "\(title) is closed.") }; try await Task.sleep(for: .milliseconds(100)) }
            return no("\(title) is still open. It may be asking the user whether to save")
        default: return no("use list, show or quit")
        }
    }
}

/// Waits for the user where a switch is missing, and then goes on with the same thing.
@MainActor
package final class PatientSafari: SafariBridge {
    private let real: () throws -> SafariBridge, turnOn: (Switch, @escaping @MainActor () async -> Bool) async throws -> Bool
    /// When a switch looked as if it were on and wasn't. That can only be told with Safari open, so without it the next try comes a while later.
    private var wrong: [Switch: Date] = [:]
    var looksAgainAfter = 20.0
    package init(_ real: @escaping () throws -> SafariBridge, turnOn: @escaping (Switch, @escaping @MainActor () async -> Bool) async throws -> Bool) { (self.real, self.turnOn) = (real, turnOn) }

    private func go<T>(probing tab: SafariTab? = nil, _ f: (SafariBridge) async throws -> T) async throws -> T {
        while true {
            do { return try await f(real()) } catch let m as Missing {
                let isOn = { @MainActor [real, wrong, looksAgainAfter] () async -> Bool in
                    guard let b = try? real() else { return false }
                    if m.what == .automation, let w = wrong[m.what], -w.timeIntervalSinceNow < looksAgainAfter { return (try? await b.tabs())?.isEmpty == false }
                    // The tab may have gone meanwhile. Only this one error means that the switch is off.
                    if m.what == .javascript, let tab { do { _ = try await b.run("'1'", in: tab); return true } catch { return !(error is Missing) } }
                    return (try? await b.tabs()) != nil
                }
                guard try await turnOn(m.what, isOn) else { throw Failure("“\(m.what.name)” isn’t switched on yet") }
                wrong[m.what] = Date()
            }
        }
    }
    package func open(_ url: URL, alone: Bool) async throws -> SafariTab { try await go { try await $0.open(url, alone: alone) } }
    package func open(_ url: URL, in window: Int) async throws -> SafariTab { try await go { try await $0.open(url, in: window) } }
    package func glance() async -> (tab: OpenTab, count: Int)? { await (try? real())?.glance() }
    package func tabs() async throws -> [OpenTab] { try await go { try await $0.tabs() } }
    package func at(_ tab: SafariTab) async throws -> (address: String, others: [String])? { try await go { try await $0.at(tab) } }
    package func go(_ url: URL, in tab: SafariTab, from: String) async throws { try await go { try await $0.go(url, in: tab, from: from) } }
    package func show(_ tab: SafariTab, from: String) async throws { try await go { try await $0.show(tab, from: from) } }
    package func run(_ script: String, in tab: SafariTab) async throws -> String? { try await go(probing: tab) { try await $0.run(script, in: tab) } }
    package func close(_ tabs: [OpenTab]) async throws { try await go { try await $0.close(tabs) } }
    package func closing(_ tabs: [OpenTab]) async throws -> [OpenTab] { try await go { try await $0.closing(tabs) } }
    package var isInFront: Bool { (try? real())?.isInFront ?? false }
    package func isSeen(_ window: Int) -> Bool { (try? real())?.isSeen(window) ?? false }
    package func isNear(_ window: Int) -> Bool { (try? real())?.isNear(window) ?? false }
    package var sincePressed: Double { (try? real())?.sincePressed ?? .infinity }
}

/// Asks the user for a switch that is off. After a "not now" nobody asks for the same one again, whoever goes on with the task, until they have said something new.
@MainActor
package final class Switches {
    private let ask: (Switch, @escaping @MainActor () async -> Bool) async throws -> Bool, said: () -> Int
    private var refused: [Switch: Int] = [:]
    /// `said`: how often the user has added something to the task.
    package init(said: @escaping () -> Int, ask: @escaping (Switch, @escaping @MainActor () async -> Bool) async throws -> Bool) { (self.said, self.ask) = (said, ask) }
    package func turnOn(_ w: Switch, _ isOn: @escaping @MainActor () async -> Bool) async throws -> Bool {
        guard refused[w] != said() else { return false }
        let yes = try await ask(w, isOn)
        refused[w] = yes ? nil : said()
        return yes
    }
}

/// Which windows of Safari are private. Its commands for other programs don't say, only the window's name does: "Page, Private Browsing", in the language Safari is in.
package enum PrivateWindow {
    static let names: (whole: Set<String>, patterns: [(before: String, after: String)]) = {
        var whole: Set<String> = ["Private Browsing"], patterns = [("", ", Private Browsing")]
        for r in ["", "/System/Cryptexes/OS"] {
            guard let b = Bundle(path: r + "/System/Library/PrivateFrameworks/Safari.framework") else { continue }
            for l in Bundle.preferredLocalizations(from: b.localizations, forPreferences: Locale.preferredLanguages) {
                guard let u = b.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: l), let d = NSDictionary(contentsOf: u) as? [String: Any] else { continue }
                if let s = d["Private Browsing (window title)"] as? String { whole.insert(s) }
                if let s = d["%@, Private Browsing"] as? String, let at = s.range(of: "%@") { patterns.append((String(s[..<at.lowerBound]), String(s[at.upperBound...]))) }
            }
        }
        return (whole, patterns.filter { !($0.0 + $0.1).isEmpty })
    }()
    package static func isOne(_ name: String) -> Bool { names.whole.contains(name) || names.patterns.contains { name.hasPrefix($0.before) && name.hasSuffix($0.after) } }
}
