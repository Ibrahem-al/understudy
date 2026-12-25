import AppKit

/// The user's own screen, for a task of theirs that they didn't ask to run in the background: the tabs of their Safari, their apps and what is playing.
/// Agents never get one of these.
///
/// The titles and addresses of tabs stay on this Mac. A tab is found by words that the task names, and the model only hears how many there were.
@MainActor
package final class Front {
    package let safari: SafariBridge
    private let media: (Media) async throws -> String, isTheirTurn: (_ site: String, _ isIn: @escaping @MainActor () async -> Bool) async throws -> Bool, sure: (_ question: String, _ detail: String) async throws -> Bool, free: () async throws -> Void
    /// Whether it was tried on this Mac's Safari that a private window can be told by its name. It can't so far, so the model gets no list, and new pages open in a
    /// window of their own.
    private let knowsPrivate: Bool
    private var hasClosed = false
    private let apps: Apps
    /// Whether tasks may read and press in the user's own apps.
    let hasApps: Bool
    /// What the user's hand stops for a moment.
    private var passes: [Pass] = []
    /// What they had in front of them when the task began. An app that has come there since may have been put there by the task, or by a page.
    private let startedIn: String?
    /// How often the user has clicked, scrolled or pressed a key since then.
    private(set) var touches = 0
    /// Called before the first step in an app.
    package var startsInApps: () -> Void = {}

    private let isAllowed: (@escaping @MainActor () async -> Bool) async throws -> Bool
    /// What the user's other tasks have before them, and which one this is. Without it, it is the only one.
    private let scene: Scene?, id: Int
    /// Whether the user is using the mouse or the keyboard right now.
    private let isBusy: () -> Bool
    /// The time that it has waited for the user's hand and for other tasks.
    private(set) var idle = 0.0
    private func idling<T>(_ f: () async throws -> T) async throws -> T { let t = Date(); defer { idle -= t.timeIntervalSinceNow }; return try await f() }

    /// `turn` waits until the user has signed in at a site by themselves, or doesn't want to. `sure` asks before what can't be brought back. `free` waits while the user is using the mouse or the keyboard.
    /// `accessibility` waits until macOS lets us read and press in other apps; without it only Safari, sound and opening apps work.
    package init(safari: SafariBridge, knowsPrivate: Bool, apps: Apps = .init(), media: @escaping (Media) async throws -> String = { try await $0.run() }, turn: @escaping (_ site: String, _ isIn: @escaping @MainActor () async -> Bool) async throws -> Bool,
                 sure: @escaping (_ question: String, _ detail: String) async throws -> Bool, isBusy: @escaping () -> Bool = { true }, free: @escaping () async throws -> Void = {}, accessibility: ((@escaping @MainActor () async -> Bool) async throws -> Bool)? = nil,
                 scene: Scene? = nil, id: Int = 0) {
        (self.safari, self.knowsPrivate, self.apps, self.media, isTheirTurn, self.sure, self.free) = (safari, knowsPrivate, apps, media, turn, sure, free)
        (hasApps, isAllowed) = (accessibility != nil, accessibility ?? { _ in false })
        startedIn = accessibility == nil ? nil : apps.inFront()
        (self.scene, self.id, self.isBusy) = (scene, id, isBusy)
        glance()
    }
    /// The tab they mean with "this": the one in front when they said it, whatever another task of theirs has put there by the time it is read.
    private var here: Task<OpenTab?, Never>?
    /// Called when they say something. Only where there can be other tasks.
    package func glance() { here = scene != nil && safari.isInFront ? Task { [safari] in await safari.glance() } : nil }

    /// The user signs in by themselves. False when they don't want to.
    func turn(_ site: String, _ isIn: @escaping @MainActor () async -> Bool) async throws -> Bool { try await isTheirTurn(site, isIn) }
    /// Before something is done on this page. What they do anywhere else is in nobody's way.
    func handsOff(_ w: SafariSurface) async throws {
        guard safari.isInFront, scene == nil || isBusy() else { return }
        if scene != nil, await !w.isShown() { return }
        try await letGo()
    }
    /// Before something comes to the front, wherever the user is typing right now.
    func letGo() async throws { try await idling(free); passes.forEach { $0.resume() } }

    // MARK: Among the other tasks

    /// Brings something to the front while no other task does, or clicks there.
    private func alone<T>(_ f: () async throws -> T) async throws -> T {
        guard let d = scene?.desk else { return try await f() }
        try await idling { try await d.takeHands(id) }
        defer { d.giveHands(id) }
        return try await f()
    }
    /// The user's cursor and keyboard, for one step in an app. `isNeeded`: the step can't do without them, so it waits for its turn.
    func hands(isNeeded: Bool) async throws {
        guard let scene else { return passes.forEach { $0.hands(true) } }
        if isNeeded { try await idling { try await scene.desk.takeHands(id) { scene.taken(for: self.id, .click) } } } else if !scene.may(id, .click) || !scene.desk.tryHands(id) { return }
        covering = scene.watched(by: id)
        passes.forEach { $0.hands(true) }
    }
    private var covering: Scene.Shown?
    /// After the step. `w` is the app it was in.
    func handsDone(_ w: AppSurface) {
        passes.forEach { $0.hands(false) }
        guard let scene, scene.desk.giveHands(id), w.isInFront else { return }
        if let covering, !covering.isSeen() { scene.covers(covering, id) }
        shows(w)
    }
    private var shownApps: Set<pid_t> = []
    private func shows(_ w: AppSurface) { shownApps.insert(w.pid); scene?.shows(id, isSeen: w.sight(), bring: w.again()) }
    /// Whether the user has had this app before them for this task. Alone, it opens there.
    func wasInFront(_ w: AppSurface) -> Bool { scene == nil || shownApps.contains(w.pid) }
    /// Because the user has pressed a button for it.
    func now(_ f: () async throws -> Void) async throws { try await alone(f) }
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
    /// A tab that is open already. When another task of theirs works in it, that one waits until this one is done.
    private func page(_ t: OpenTab) async throws -> SafariSurface {
        var t = t
        if let scene, let other = scene.page(at: t.tab, besides: id) {
            try await idling { try await scene.desk.take(other.key, for: id) }
            other.lend()
            if other.isLive, let u = try await other.here() { t = OpenTab(tab: other.tab, address: u.absoluteString, title: t.title, isShown: t.isShown, isPrivate: t.isPrivate) }
        }
        return try await SafariSurface(t, bridge: safari, scene: scene, task: id)
    }
    /// The user has moved the mouse or pressed something. What is being typed or dragged in an app stops there.
    package func touched() { passes.forEach { $0.pause() } }
    /// Not only moved the mouse, so something else may be in front or selected now.
    package func pressed() { touches += 1 }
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
            while !apps.isAllowed() { guard try await isAllowed({ [apps] in apps.isAllowed() }) else { throw Failure("“\(Switch.accessibility.name)” isn’t switched on yet") } }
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
                if !isBehind, w.isInFront { shows(w) }
                return w
            }
        default: return nil
        }
    }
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
    private func shown() async throws -> OpenTab {
        let all = try await safari.tabs()
        if let t = await here?.value {
            let same = all.filter { $0.tab.window == t.tab.window && $0.address == t.address }
            if let still = same.first(where: { $0.tab == t.tab }) ?? (same.count == 1 ? same[0] : nil) { return still }
        }
        guard let t = all.first(where: \.isShown) else { throw Failure("Safari has no open tab") }
        return t
    }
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

    package enum Tabs: String, CaseIterable { case show, close, closeAll = "close_all", next, previous, list }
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
                    let t = try await shown()
                    if !said.contains(.thisTab) || hasClosed, try await !sure("Close the tab in front of you?", "closes one tab in Safari") { throw Failure("the user doesn't want that") }
                    hasClosed = true
                    return .init(text: Self.told(try await close([t]), of: 1))
                }
                let some = try await matching(words, goal), n = some.count
                if !Words.isNamed(words, in: said, tab: true, count: n), try await !sure("Close \(n == 1 ? "the tab" : "the \(n) tabs") with \(Words.quote(words)) in the title or address?", "closes \(n == 1 ? "it" : "them") in Safari") { throw Failure("the user doesn't want that") }
                return .init(text: Self.told(try await close(some), of: n) + " Those with \(Words.quote(words)) in their title or address.")
            case .closeAll:
                guard Words.mentionsClosing(goal) else { throw Failure("the user hasn't said that tabs should close") }
                return try await .init(text: closeAll(isSaid: Words.closings(goal).contains(.allTabs)))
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
    private func close(_ some: [OpenTab]) async throws -> Int {
        let before = try await safari.tabs().count
        try await safari.close(some)
        // Safari takes a moment for it.
        var left = before
        for _ in 0..<10 {
            left = try await safari.tabs().count
            if left <= before - some.count { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        return min(max(before - left, 0), some.count)
    }
    /// Every tab, also those in private windows, without telling anybody which. `isSaid`: the user has said it plainly, so nobody asks them again.
    package func closeAll(isSaid: Bool = true) async throws -> String {
        let all = try await safari.tabs()
        guard !all.isEmpty else { return "Safari has no open tabs." }
        if !isSaid, try await !sure("Close \(all.count == 1 ? "the one tab" : "all \(all.count) tabs") in Safari?", "closes them in every window. Those of private windows can’t be opened again") { return "I closed nothing." }
        return Self.told(try await close(all), of: all.count)
    }
    /// Never a bank, a password page or a private window. Of mail and messages only the site, because their titles tell what is in them.
    static func mayBeTold(_ t: OpenTab) -> Bool { !t.isPrivate && URL(string: t.address).map { ["http", "https"].contains($0.scheme) && Rules.site($0, askedByUser: true, signedIn: true) == nil } == true }
    static func told(_ t: OpenTab) -> String {
        let u = URL(string: t.address), host = u?.host()?.replacingOccurrences(of: "www.", with: "") ?? "", isPersonal = u.map { Rules.site($0, askedByUser: false, signedIn: true) != nil } ?? true
        return (isPersonal ? "" : Words.quote(Words.unmarked(String(t.title.prefix(90)))) + ", ") + host + (t.isShown ? " (on show in its window)" : "")
    }

    /// Without a model. `started` is called for all but sound, which needs no turn at the screen.
    package func quick(_ q: Words.Quick, goal: String, started: () async throws -> Void) async throws -> (done: Bool, text: String) {
        if case .media(let m) = q { return (true, try await media(m)) }
        // The one that is in front while they say it, whatever another task puts there before this one gets its turn.
        let one = q == .closeTab ? try await shown() : nil
        try await started()
        if q == .closeAll { return (true, try await closeAll()) }
        if let one { let n = try await close([one]); return (n == 1, Self.told(n, of: 1)) }
        let r = try await tabs(q == .nextTab ? .next : .previous, goal: goal)
        return (!r.failed, r.text)
    }

    // MARK: Apps and sound

    package func play(_ m: Media) async throws -> Session.Result { .init(text: try await media(m)) }

    /// Apps on the user's own screen. They are only opened, brought to the front and asked to quit; nothing in them is read or pressed.
    package struct Apps {
        var running: () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }
        var open: (String) async throws -> Void = { _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: $0), configuration: .init()) }
        package var isAllowed: () -> Bool = { Access.isAllowed }
        package var inFront: () -> String? = { NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0.bundleURL }.flatMap { Rules.real($0.path) } }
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
        return names(app).map { Words.parts($0).joined() }.contains { w in w.count > 1 && all.indices.contains { i in var run = ""; for p in all[i...] { run += p; if run == w { return true }; if run.count > w.count { break } }; return false } }
    }
    /// What people call an app: its whole name, also without its maker's. "Close the book" isn't about Font Book.
    nonisolated private static func names(_ title: String) -> [String] { [title, title.replacingOccurrences(of: #"^(Google|Microsoft|Adobe|Apple) |(\.us| \(Beta\))$"#, with: "", options: .regularExpression)] }
    package func app(_ what: String, _ name: String, goal: String) async throws -> Session.Result {
        func no(_ s: String) -> Session.Result { .init(text: "Not done: \(s).", failed: true) }
        switch what {
        case "list": return .init(text: "Open apps, the front one first: " + apps.running().filter { a in (a.bundleURL?.path ?? a.localizedName).map { Rules.isSafari($0) || Rules.theirApp($0) == nil } ?? false }.sorted { $0.isActive && !$1.isActive }.compactMap(\.localizedName).joined(separator: ", ") + ".")
        case "show":
            guard !name.contains("/"), let p = Rules.find(name) else { return no("there is no app \(Words.quote(name)) on this Mac") }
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
            if !Self.names(title).contains(where: { Words.isNamed($0, in: Words.closings(goal), tab: false) }), try await !sure("Quit \(title)?", "asks it to quit, as from its own menu") { return no("the user doesn't want that") }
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
    private var refused: Set<Switch> = []
    package init(_ real: @escaping () throws -> SafariBridge, turnOn: @escaping (Switch, @escaping @MainActor () async -> Bool) async throws -> Bool) { (self.real, self.turnOn) = (real, turnOn) }

    private func go<T>(probing tab: SafariTab? = nil, _ f: (SafariBridge) async throws -> T) async throws -> T {
        while true {
            do { return try await f(real()) } catch let m as Missing {
                let isOn = { @MainActor [real] () async -> Bool in
                    guard let b = try? real() else { return false }
                    // The tab may have gone meanwhile. Only this one error means that the switch is off.
                    if m.what == .javascript, let tab { do { _ = try await b.run("'1'", in: tab); return true } catch { return !(error is Missing) } }
                    return (try? await b.tabs()) != nil
                }
                guard !refused.contains(m.what), try await turnOn(m.what, isOn) else { refused.insert(m.what); throw Failure("“\(m.what.name)” isn’t switched on yet") }
            }
        }
    }
    package func open(_ url: URL, alone: Bool) async throws -> SafariTab { try await go { try await $0.open(url, alone: alone) } }
    package func open(_ url: URL, in window: Int) async throws -> SafariTab { try await go { try await $0.open(url, in: window) } }
    package func glance() async -> OpenTab? { await (try? real())?.glance() }
    package func tabs() async throws -> [OpenTab] { try await go { try await $0.tabs() } }
    package func at(_ tab: SafariTab) async throws -> (address: String, others: [String])? { try await go { try await $0.at(tab) } }
    package func go(_ url: URL, in tab: SafariTab, from: String) async throws { try await go { try await $0.go(url, in: tab, from: from) } }
    package func show(_ tab: SafariTab, from: String) async throws { try await go { try await $0.show(tab, from: from) } }
    package func run(_ script: String, in tab: SafariTab) async throws -> String? { try await go(probing: tab) { try await $0.run(script, in: tab) } }
    package func close(_ tabs: [OpenTab]) async throws { try await go { try await $0.close(tabs) } }
    package var isInFront: Bool { (try? real())?.isInFront ?? false }
    package func isSeen(_ window: Int) -> Bool { (try? real())?.isSeen(window) ?? false }
    package var sincePressed: Double { (try? real())?.sincePressed ?? .infinity }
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
