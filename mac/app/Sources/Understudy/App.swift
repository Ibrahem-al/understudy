import AgentCore
import AppKit
import os
import ServiceManagement

/// Everything behind the app: the queue, the browser and the connection for agents. Also runs without a menu or pill, for tests.
@MainActor
final class Engine {
    var settings = Settings.load() { didSet {
        guard settings != oldValue else { return }
        settings.save()
        if settings.monthLimit != oldValue.monthLimit || settings.dayLimit != oldValue.dayLimit { Task { [purse, s = settings] in await purse.limit(month: s.monthLimit, day: s.dayLimit) } }
    } }
    let purse: Purse
    private(set) var desk: Desk!, commands: Commands!
    private var claude: Claude?, stage: Task<Stage, Error>?, helper: SafariHelper?, resting: Task<Void, Never>?
    private(set) var voice: VoiceLine?
    /// Whether the user is at the Mac while an agent has their screen.
    let watch = Watch()
    private var began: Date?, watched: Int?, touchedAt: Date?
    /// The same while tasks of the user's own work in apps of theirs, and what each of these stops for a moment.
    private let theirHand = Watch()
    private var inApps: [Int: Front] = [:]
    /// What the user's tasks have put before them.
    private(set) lazy var scene = Scene(desk: desk)
    private var minesAt = Date.distantPast
    let logins = Logins(file: Home.file("logins.json"))
    private(set) lazy var signIns = SignIns { [unowned self] in desk }

    init() {
        Meant.add(settings.names)
        purse = Purse(file: Home.file("spending.json"), month: settings.monthLimit, day: settings.dayLimit)
        desk = Desk(file: Home.file("tasks.json"), away: { Hand.away() },
                    locked: { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }) { [weak self] j, ask in
            await self?.work(j, ask) ?? .init(state: .stopped, answer: "")
        }
        watch.touched = { [weak self] in self?.touched() }
        watch.ended = { [weak self] in self?.takeBack() }
        commands = Commands(desk: desk, allowed: { [weak self] in self?.settings.agentsMayUse ?? false }, login: { [weak self] _, asking in self?.login(false, asking) ?? { _, _, _ in false } }) { [weak self] byUser in { t in
            guard let self else { throw CancellationError() }
            return try await self.surface(t, byUser)
        } }
        commands.isUserBusy = { Hand.away() < 2 }
        commands.isCalling = { [weak self] in self?.voice?.call != nil }
        commands.checkVoice = { [weak self] in
            guard let self else { return "not running" }
            if let v = voice { return await v.probe() }
            let probe = VoiceLine(desk: desk) {}
            probe.start = { [weak self] in try self?.startVoice() }
            return await probe.probe()
        }
        desk.isWatched = { [watch] in watch.isOn }
        desk.mayWhileAway = { [weak self] in self?.settings.whileAway ?? false }
        desk.isPlaying = Playing.isOn
        desk.isFront = { [weak self] in self?.isInFront($0) == true }
        theirHand.touched = { [weak self] in self?.minesAt = Date(); self?.inApps.values.forEach { $0.touched() } }
        theirHand.isOurs = { [weak self] e, isKey in Press.isInOurWindow(e, isKey) || isKey && [self?.settings.shortcut, Hotkey.takeBack].contains { $0.map { Hotkey.isIt($0, e) } == true } }
        theirHand.pressed = { [weak self] in self?.inApps.values.forEach { $0.pressed() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.inApps.values.forEach { $0.arrived() } } }
        // Esc twice ends everything that is at work in front of them.
        theirHand.ended = { [weak self] in if let self { desk.stop(desk.jobs.filter { !$0.state.over && self.isInFront($0) && $0.started != nil }.map(\.id)) } }
        // A task of the user's goes before an agent's turn at the screen, which goes on afterwards.
        desk.turnMoved = { [weak self] isAside in isAside ? self?.commands.pause(true) : self?.goOn() }
        desk.isSigningIn = { [weak self] in self?.settings.logins == true && self?.signIns.isOpen($0) == true }
    }

    /// The user's mouse and keys stop an agent that has their screen, at once, also when they are only on the way to the pill.
    private func touched() {
        guard let t = desk.turn, !t.isPaused else { return }
        guard !t.whileAway else { return desk.end(t.id, "the user is back") }
        // While its app is still opening, nothing is pressed, and the user may work on. In the first moment it is the hand that pressed Allow.
        guard !commands.isOpening, let began, began.timeIntervalSinceNow < -1.5 else { return }
        touchedAt = Date()
        commands.pause(true)
        desk.pauseTurn()
    }
    /// The way to the pill has paused the turn. A yes to what this agent asks there lets it go on, unless the user had it paused before.
    func answered(_ q: Question) {
        guard let t = desk.turn, t.isPaused, q.kind == .approve || q.kind == .login, !q.owner.isEmpty, q.owner == t.owner, let touchedAt, touchedAt > q.at else { return }
        goOn()
    }
    /// Nothing more is pressed from here on, also not until the agent has heard of it.
    func takeBack() { commands.pause(true); desk.takeBack() }
    func goOn() {
        guard !desk.isTurnAside else { return desk.resumeTurn() } // once the user's own task is done
        began = Date()
        commands.pause(false)
        desk.resumeTurn()
        if let j = desk.turn?.job, desk.isPaused(j) { desk.resume(j) }
    }
    /// Listens only while somebody has the screen. Called when anything at the desk changes.
    func watchScreen() {
        guard desk.turn?.id != watched else { return }
        (watched, began) = (desk.turn?.id, Date())
        watched == nil ? watch.stop() : watch.start()
    }

    /// Opens the way in for spoken tasks. Only for the copy that also serves the agents.
    func listen() {
        guard settings.voice, voice == nil else { return }
        voice = VoiceLine(desk: desk) { [weak self, purse] in self?.getReady(); Task { await purse.tell() } }
        Task { [purse] in await purse.tell { [weak self] l in DispatchQueue.main.async { MainActor.assumeIsolated { self?.voice?.limit = l } } } }
        voice?.wake = { Home.test != nil } // a test starts its own
        voice?.start = { [weak self] in try self?.startVoice() }
        voice?.show = { [weak self] in await self?.visit($0) == true }
        voice?.spent = { [purse] n in Task { await purse.add(n) } }
        voice?.takesTasks = { Self.talksWithClaude }
        voice?.maybe = { [weak self] in self?.expect($0) }
        voice?.taskCame = { [weak self] in self?.ahead.taskBegan() }
        voice?.can = settings.front ? ["front", "tabs", "media", "maybe", "start"] + Knobs.real.names + (settings.screen ? ["apps"] : []) : []
        voice?.openSwitch = { [weak self] in self?.openSwitch($0) ?? false }
        // A test copy also lets a voice in that a test has started.
        if Home.test != nil { do { try voice?.open() } catch { NSLog("the voice can't connect: \(error)") } }
    }

    /// The voice, which lies inside this app. Nil when it isn't there, or is of another time than this app.
    static let voiceApp: Bundle? = {
        let u = Home.test.flatMap { _ in ProcessInfo.processInfo.environment["VOICE_APP"] }.map { URL(fileURLWithPath: $0) } ?? Bundle.main.bundleURL.appending(path: "Contents/Helpers/Voice.app")
        return Bundle(url: u).flatMap { ($0.object(forInfoDictionaryKey: "UnderstudyVoice") as? NSNumber)?.intValue ?? 0 >= 4 ? $0 : nil }
    }()
    /// Without a window. It switches the microphone on only when it is told to, and that is only for the user's own finger.
    private func startVoice() throws -> Helper? {
        guard let p = Self.voiceApp?.executablePath else { return nil }
        return try Helper(p, ["--voice"], environment: Home.test == nil ? Helper.environment() : ProcessInfo.processInfo.environment, talks: Home.test != nil)
    }
    var canTalk: Bool { settings.voice && voice != nil && Self.voiceApp != nil }
    /// What the voice reads at the start of each call. It has settings of its own, from the time when it was an app of its own.
    static let voiceSettings = UserDefaults(suiteName: Home.test == nil ? Ids.voice : Home.file("voice").path)
    /// "Use Claude when you talk". Off, only this Mac answers, and nothing they say becomes a task.
    static var talksWithClaude: Bool { voiceSettings?.object(forKey: "askHaiku") as? Bool ?? true }

    /// Agents: asks for each site's login once, and remembers a yes until the user takes it back. The user's own tasks go by what the user said (`isMeant`).
    private func login(_ byUser: Bool, grant: Accounts.Grant? = nil, isMeant: (@MainActor (String, String) -> Bool)? = nil, _ asking: @escaping Desk.Asking) -> Session.Login {
        let own = signIns.accounts.login(byUser: byUser, spoken: { byUser }, grant: grant, isMeant: isMeant, asking)
        return { [weak self] site, why, place in
            guard let self else { return false }
            // An app is on no host. Its name alone doesn't tell: there is an app zoom.us and a site.
            let isApp = place.isEmpty, name = isApp ? site + Logins.app : site
            if settings.logins, !isApp { return try await own(site, why, place) }
            guard !isApp || settings.apps else { throw Failure("Mac apps can't be used yet, only web pages") }
            guard isApp else { throw Failure("no login of the user can be used here yet. If the task needs one, say so and finish: they have to do that part themselves") }
            if logins.allows(name) { return true }
            if !byUser, logins.wasRefused(name) { return false }
            guard try await asking(.login, why, name) else { logins.refuse(name); return false }
            logins.allow(name)
            return true
        }
    }

    private func surface(_ t: Session.Target, _ byUser: Bool, _ grant: Accounts.Grant? = nil) async throws -> Surface {
        switch t {
        case .page(let u): return Home.test == nil ? WebSurface(u, askedByUser: byUser) : WebSurface(u, askedByUser: byUser, downloads: Home.file("Downloads"))
        case .account(let u):
            if settings.logins {
                let pass = try await signIns.accounts.pass(for: Logins.site(u.host() ?? ""), grant)
                return Home.test == nil ? WebSurface(u, askedByUser: byUser, login: pass) : WebSurface(u, askedByUser: byUser, login: pass, downloads: Home.file("Downloads"))
            }
            throw Failure("this login is not allowed")
        case .front, .tab, .mine: throw Failure("only the user's own tasks work on their screen")
        case .app(let name, let files), .onScreen(let name, let files, _):
            guard settings.apps else { throw Failure("Mac apps can't be used yet, only web pages") }
            // Looked up before it was judged. What wasn't there then may be anything by now.
            guard name.hasPrefix("/") else { throw Failure("there is no app \"\(name)\"; give its full path") }
            // Once more, because an agent could have put another app in this place while the user was asked.
            if let no = Rules.app(name, askedByUser: byUser) ?? Rules.files(files, for: name) { throw Failure(no) }
            if !byUser, let n = Rules.account(app: name), !logins.allows(n + Logins.app) { throw Failure("the user hasn't allowed \(n)") }
            let s = try await backstage()
            var pass: Pass?
            if case .onScreen(_, _, let p) = t { pass = p }
            let stopped = OSAllocatedUnfairLock(initialState: false)
            let work = Task.detached { [pass] in
                if pass == nil, Rules.isStudio(name) { for f in files { try Copies.keep(f, in: Home.file("Copies")) } }
                return try AppSurface(stage: s, target: name, files: files, pass: pass) { !stopped.withLock { $0 } }
            }
            return try await withTaskCancellationHandler { try await work.value } onCancel: { stopped.withLock { $0 = true } }
        }
    }

    /// One for all, also when two ask at the same moment: it knows which apps are ours, and ends them.
    private func backstage() async throws -> Stage {
        let b = settings.backstage
        // A test copy can use a Backstage that is running already, by its socket.
        let t = stage ?? Task.detached { try Home.test == nil ? Stage(installed: b) : b.hasSuffix(".sock") ? Stage(installed: ProcessInfo.processInfo.environment["BACKSTAGE_APP"] ?? Settings().backstage, socket: b) : Stage(app: b) }
        stage = t
        do { let s = try await t.value; ready = s; return s } catch { if stage == t { stage = nil }; throw error }
    }
    private var ready: Stage?

    func forgetKey() { (claude, keyWorks, keyProblem) = (nil, nil, "") }
    /// Nil: not looked at yet, or it couldn't be found out, and why.
    var keyWorks: Bool?, keyProblem = ""
    /// The key is read from the Keychain once, when the first task comes.
    func connect() async throws -> Claude {
        if let claude { return claude }
        let p = purse, c = try await Task.detached { try Claude(purse: p) }.value
        claude = c
        return c
    }

    // MARK: In front of the user

    private lazy var pretend = PretendSafari()
    private func safari() throws -> SafariBridge {
        if Home.test != nil { return pretend } // a private copy never touches the user's own
        resting?.cancel()
        let h = helper ?? SafariHelper()
        helper = h
        return h
    }
    /// The user has opened the box or begun to speak, so a task is about to come. What takes a moment before the first step is done meanwhile.
    func getReady() {
        Task { try? await connect().warm() }
        guard settings.front, Home.test == nil else { return }
        (try? safari() as? SafariHelper)?.start()
        rest()
        Task.detached { Rules.readApps() }
    }
    /// It isn't needed all day.
    private func rest() {
        resting?.cancel()
        resting = Task { [weak self] in
            // Another task may still be at work in there.
            repeat { do { try await Task.sleep(for: .seconds(120)) } catch { return } } while self.map { me in me.desk.active.contains(where: me.isInFront) } == true
            self?.helper?.stop()
            self?.helper = nil
        }
    }
    /// A test copy only writes down what would have been seen or heard.
    private func wouldDo(_ s: String) { try? (((try? String(contentsOf: Home.file("shown.txt"), encoding: .utf8)) ?? "") + s + "\n").write(to: Home.file("shown.txt"), atomically: true, encoding: .utf8) }

    /// Whether Safari tells which windows are private. Pretended pages do.
    private var knowsPrivate: Bool { settings.tabs || Home.test != nil }
    /// The user's own screen, for this task of theirs.
    private func front(_ j: Job) -> Front {
        let d = desk!, isTest = Home.test != nil
        let switches = Switches(said: { d.job(j.id)?.added?.count ?? 0 }) { w, isOn in
            d.doing(j.id, "waiting until “\(w.name)” is switched on")
            return try await d.ask(.turnOn, who: Home.name, w.reason, w.place, for: j.id, needs: w, until: isOn)
        }, turnOn = switches.turnOn
        var apps = Front.Apps()
        if isTest {
            apps = .init(running: { [] }, open: { [weak self] in self?.wouldDo("app \($0)") })
            apps.settings = { [weak self] in self?.wouldDo("settings \($0)"); return true }
        }
        let f = Front(safari: PatientSafari({ [weak self] in guard let self else { throw CancellationError() }; return try safari() }, turnOn: turnOn), knowsPrivate: knowsPrivate, apps: apps, media: { [weak self] m in
            if isTest { self?.wouldDo("media \(m.rawValue)"); return m == .pause ? "Paused." : "Playing." }
            while true {
                do { return try await m.run() } catch let w as Missing { guard try await turnOn(w.what, { Access.isAllowed }) else { throw Failure("“\(w.what.name)” isn’t switched on yet") } }
            }
        }, turn: { site, isIn in
            d.doing(j.id, "waiting for you to sign in")
            return try await d.ask(.yourTurn, who: Home.name, "I’ll go on once you’re in.", site, for: j.id, until: isIn)
        }, sure: { try await d.ask(.approve, who: Home.name, $0, $1, for: j.id) }, isBusy: { [weak self] in self?.isHandBusy ?? false }, free: { [weak self] in
            guard let self else { throw CancellationError() }
            var began: Date?
            while isHandBusy {
                if began == nil { began = Date() }
                if let began, began.timeIntervalSinceNow < -1 { d.doing(j.id, "waiting until you let go of the mouse and keyboard") }
                try await d.gate(j.id)
                try await Task.sleep(for: .milliseconds(100))
            }
        }, accessibility: settings.screen && !isTest ? { try await turnOn(.accessibility, $0) } : nil, scene: scene, id: j.id, knobs: isTest ? .pretend { [weak self] in self?.wouldDo($0) } : .real, proof: { site, isThrough in
            d.doing(j.id, "waiting for you")
            return try await d.ask(.prove, who: Home.name, "I’ll go on once it lets you through.", site, for: j.id, until: isThrough)
        })
        // Only for a task that works in an app, because there our clicks and keys and theirs could get between each other.
        f.startsInApps = { [weak self, weak f] in self?.inApps[j.id] = f; self?.theirHand.start() }
        return f
    }
    /// Our own clicks and keys count for macOS like theirs, so while we make some, the watch tells them apart.
    /// The key that has sent a task isn't one that they are busy with.
    private var isHandBusy: Bool {
        let recent = min(0.8, -sentAt.timeIntervalSinceNow - 0.1)
        return (theirHand.isOn ? -minesAt.timeIntervalSinceNow < recent : Hand.pressed() < recent) || Hand.isBusy
    }
    private var sentAt = Date.distantPast
    /// What the user has typed begins at once, unless they have put it off themselves.
    func typed(_ text: String) {
        sentAt = Date()
        let last = desk.jobs.last?.id ?? 0
        desk.typed(text) // also without a voice
        voice?.typed(since: last)
    }
    /// Sends a typed edit to its task, going on with that same task if it just ended, or starting a new one.
    func typed(_ text: String, for task: Int) {
        sentAt = Date()
        if desk.tell(task, text) { voice?.typed(task); return }
        let j = desk.answer(task, text) ?? desk.add(text, from: "You", byUser: true)
        voice?.typed(j.id)
    }
    /// What else they have asked for lately, so that a name which was heard wrong is still understood.
    private func earlier(than j: Job) -> [String] { !j.byUser ? [] : earlier(than: j.created, desk.jobs.filter { [same = Set(desk.before(j.id).map(\.id))] in $0.id < j.id && !same.contains($0.id) }) }
    private func earlier(than t: Date, _ jobs: [Job]) -> [String] { jobs.filter { $0.byUser && $0.created.timeIntervalSince(t) > -10_800 }.suffix(5).map(\.wish) }
    private let ahead = Ahead()
    /// The voice expects this task. The model begins to think about it, and nothing else happens.
    private func expect(_ goal: String) {
        // Without words, or where no model is needed, there is nothing to think about.
        guard settings.front, !goal.isEmpty, Words.quick(goal) == nil, Named.find(goal, before: desk.jobs) == nil else { return ahead.drop() }
        let hasApps = settings.screen && Home.test == nil, frame = Agent.frame(apps: hasApps), app = hasApps ? Front.Apps().inFront() : nil
        ahead.begin(goal, earlier: earlier(than: Date(), desk.jobs), place: { [weak self] in
            guard let self, let s = try? safari() else { return nil }
            defer { if Home.test == nil { rest() } } // perhaps no task comes
            return Front.place(app: app, tab: s.isInFront ? await s.glance()?.tab : nil, knowsPrivate: knowsPrivate)
        }) { [weak self] opening in
            guard let c = try await self?.connect() else { throw CancellationError() }
            return try await c.send(Agent.usual, system: frame.system, tools: frame.tools, messages: [["role": "user", "content": opening]], isPatient: false)
        }
    }
    /// Whether this task is done in front of the user.
    func isInFront(_ j: Job) -> Bool { settings.front && j.byUser && j.background != true }

    /// Those that ended behind what the user is looking at, with the way to bring their page or app to the front. They have a button for it.
    private var behind: [Int: Scene.Way] = [:]
    /// The same for those that are still at work.
    private var working: [Int: @MainActor () async -> Void] = [:]

    private static func isSafari(_ q: Words.Quick) -> Bool { if case .safari = q { true } else { false } }
    /// What needs no model: "pause", "close all tabs". nil when that did nothing and more is needed: "play this video" on a page where nothing has played yet.
    private func quick(_ q: Words.Quick, _ j: Job) async -> Desk.Finish? {
        let f = front(j)
        defer { desk.giveHands(j.id); rest(); scene.left(j.id) }
        do {
            let r = try await f.quick(q, goal: j.goal) {
                self.desk.inFront(j.id)
                try await self.desk.takeHands(j.id)
                self.desk.doing(j.id, [.closeAll, .closeOthers, .closeTab].contains(q) ? "closing tabs" : [.nextTab, .previousTab].contains(q) ? "switching to a tab" : Self.isSafari(q) ? "using Safari’s menus" : "opening System Settings")
            }
            if [Media.nothing, Front.elsewhere].contains(r.text) { return nil }
            _ = await scene.ended(j.id)
            return .init(state: r.done ? .done : .failed, answer: r.text, log: ["done without a model"])
        } catch is CancellationError { return .init(state: .stopped, answer: "Stopped.") } catch is Withdrawn { return nil } catch { return .init(state: .failed, answer: "It didn't work: \(error).") }
    }

    /// "Open YouTube", "open Blender": nothing but a name, so no model has to look at it. nil when that isn't for here or didn't work, and then the model does it.
    private func open(_ n: Named, _ j: Job) async -> Desk.Finish? {
        let isFront = isInFront(j)
        guard j.background != true, isFront || n.isPage else { return nil }
        desk.inFront(j.id, isFront)
        defer { if isFront { rest(); scene.left(j.id) } }
        switch n {
        case .page(let u):
            let name = u.host().map { $0.replacingOccurrences(of: "www.", with: "") + (u.port.map { ":\($0)" } ?? "") } ?? "The page"
            desk.doing(j.id, "opening \(name)")
            var isOpen = await show(u, for: j)
            if Task.isCancelled { return .init(state: .stopped, answer: "Stopped.") }
            if isFront, await scene.ended(j.id) { isOpen = false }
            return .init(state: isOpen || !isFront || behind[j.id] != nil ? .done : .failed, answer: isOpen ? "\(name) is open in your browser." : isFront && behind[j.id] == nil ? "The page didn’t open." : "It’s ready behind “Open page”.", page: u.absoluteString, isOpen: isOpen, log: ["show \"\(u.absoluteString)\"", "done without a model"])
        case .app(let name):
            desk.doing(j.id, "opening an app")
            do {
                guard try await !front(j).app("show", name, goal: j.goal).failed else { return nil }
                _ = await scene.ended(j.id)
                return .init(state: .done, answer: "It’s open.", log: ["app show \"\(name)\"", "done without a model"])
            } catch is CancellationError { return .init(state: .stopped, answer: "Stopped.") } catch { return nil }
        }
    }

    private func work(_ j: Job, _ ask: @escaping Desk.Asking) async -> Desk.Finish {
        // Without this, macOS slows down an app that has no window in front.
        guard j.byUser else { return .init(state: .failed, answer: "Agents do their work themselves.") } // the models here work only for the user
        // Also "pause", "open X", a typed one and one in the background, which never ask for what was begun.
        ahead.taskBegan()
        var tried = desk.past(j.id)
        let told = tried.count
        func isOver(_ f: Desk.Finish) -> Bool {
            guard f.state != .stopped, desk.hasOtherNews(j.id) else { return true }
            tried = ["\"\(j.goal.prefix(100))\": \(f.answer)"]
            return false
        }
        // "Skip it" is about what is playing only when something is.
        var plain = settings.front && j.added == nil && j.follows == nil ? Words.quick(j.goal) : nil
        if plain != nil, Words.saysNoPlayer(j.goal), Home.test == nil, await Media.isSilent() { plain = nil }
        if let q = plain {
            if let f = await quick(q, j) { if isOver(f) { return f } } else if case .media = q { tried = [desk.hasOtherNews(j.id) ? "nothing was done yet" : "the play key alone started nothing"] }
        } else if j.added == nil, j.follows == nil, let n = Named.find(j.goal, before: desk.jobs.filter { $0.id < j.id }), let f = await open(n, j), isOver(f) { return f }
        let grant = Accounts.Grant(), mine = Front.Grant(), old = desk.before(j.id), known = Session.Known(read: Set(old.flatMap { $0.read ?? [] }), seen: Set(old.flatMap { $0.seen ?? [] }))
        var all = Desk.Finish(state: .stopped, answer: "", log: tried)
        // Again when they say in the middle of it that it should go on in front of them, or in the background, and when they add something while it is just ending.
        while let now = desk.job(j.id), !now.state.over {
            _ = desk.readNews(j.id) // it is told all of it from the start
            let (f, isMoved) = await attempt(now, isInFront(now), grant, mine, known, all.log, ask)
            all = .init(state: f.state, answer: f.answer, page: f.page, isOpen: f.isOpen, isCut: f.isCut, dollars: all.dollars + f.dollars, steps: all.steps + f.steps, log: all.log + f.log)
            if isMoved { continue }
            guard f.state != .stopped, !f.isCut, desk.hasOtherNews(j.id) else { break }
            all.log.append(Desk.ended(f.answer))
        }
        // What was done before stays with the task that did it.
        all.log = Array(all.log.dropFirst(told))
        (all.seen, all.read) = (known.seen.isEmpty ? nil : known.seen.sorted(), known.read.isEmpty ? nil : known.read.sorted())
        return all
    }
    private func attempt(_ j: Job, _ isFront: Bool, _ grant: Accounts.Grant, _ mine: Front.Grant, _ known: Session.Known, _ before: [String], _ ask: @escaping Desk.Asking) async -> (Desk.Finish, isMoved: Bool) {
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "working on a task")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        do {
            let d = desk!, front = isFront ? front(j) : nil, past = earlier(than: j), begun = isFront && before.isEmpty ? ahead.take(j.wish, earlier: past) : nil
            if begun == nil { ahead.drop() }
            d.inFront(j.id, isFront)
            defer { if isFront { inApps[j.id] = nil; working[j.id] = nil; if inApps.isEmpty { theirHand.stop() }; scene.left(j.id); rest() } }
            let c = try await connect()
            weak var made: Session?
            let isMeant: @MainActor (String, String) -> Bool = { made?.isMeant($0, $1) ?? false }
            let s = Session(askedByUser: j.byUser, front: front, check: { try await d.gate(j.id) }, hasNews: { d.hasNews(j.id) }, opener: { [weak self] t in
                guard let self else { throw CancellationError() }
                if let w = try await front?.surface(t) { return w }
                // Two tasks would undo each other's work there.
                switch t {
                case .account(let u): try await d.hold("login " + Logins.site(u.host() ?? ""), "login", for: j.id)
                default: break
                }
                return try await surface(t, j.byUser, grant)
            }, ask: { try await ask(.approve, $0, $1) }, login: isFront ? Front.login(grant: mine, isMeant: isMeant, ask) : login(j.byUser, grant: grant, isMeant: isMeant, ask), asks: { mine.asks + grant.asks }, known: known)
            made = s
            s.goesOn(from: before)
            // It had to leave its app or its tab to a newer task and has it back. It looks before it does anything.
            d.cameBack[j.id] = { [weak front] in front?.cameBack() }
            defer { d.cameBack[j.id] = nil }
            working[j.id] = { [weak s] in await s?.bringForward() }
            s.pictured = { d.picture($0, for: j.id) }
            let ear = Agent.Ear(hasNews: { d.hasNews(j.id) }, read: { let n = d.readNews(j.id); if !n.isEmpty { front?.glance() }; return n }, doing: { d.doing(j.id, $0) }, isMoved: { [weak self] in d.job(j.id).map { self?.isInFront($0) } != isFront }, step: { d.step(j.id, $0, inApp: s.isInTheirApp) })
            let o = await Agent(claude: c, session: s, accounts: settings.logins, shows: j.byUser, ear: ear, earlier: past, begun: begun, begins: isFront && j.added == nil && before.isEmpty ? voice?.starts[j.id] : nil).run(j.wish), page = s.seenLink // the one it has read, not where that has gone since
            // "Open it", said while it worked, counts too, whatever the model made of it.
            let wanted = o.show ?? (o.claimed == true && d.job(j.id)?.background == false && !o.isTakenBack ? page.flatMap(Session.shown) : nil)
            d.step(j.id, true)
            // In front of them it also ends in front of them, with nothing left to press. Only what they are looking at from another task isn't taken away.
            let isThere = isFront && !o.isMoved && o.problem != "stopped" ? (try? await s.comeForward(always: wanted != nil)) ?? false : false, again = s.again(), mayCome = !isFront || isThere || scene.may(j.id, .end)
            await s.close()
            if o.isMoved { return (.init(state: .stopped, answer: "", dollars: o.dollars, steps: o.steps, log: Array(s.log.dropFirst(before.count))), true) }
            var isOpen = isThere
            if mayCome || page == nil, !isThere || wanted != nil && wanted?.absoluteString != page { isOpen = await show(wanted, for: j) || isThere }
            if isFront, await scene.ended(j.id, isStopped: o.problem == "stopped") { isOpen = false }
            // Also when they are elsewhere by now and only wanted to know something: the page it is from is one press away.
            if isFront, !isOpen, !mayCome || isThere || behind[j.id] == nil && o.problem != "stopped", let again { behind[j.id] = again }
            var log = Array(s.log.dropFirst(before.count))
            if o.problem != "", o.problem != "stopped" { log.append("problem: \(o.problem)") }
            let isMissing = o.isDirect && !isOpen && isFront && behind[j.id] == nil
            let answer = o.isDirect && !isOpen ? isMissing ? "The page didn’t open." : "It’s ready behind “Open page”." : !o.answer.isEmpty ? o.answer : o.problem.isEmpty ? "It ended without an answer." : Words.whyNot(o.problem)
            return (.init(state: o.problem == "stopped" ? .stopped : o.claimed == true && !isMissing ? .done : .failed, answer: answer, page: wanted?.absoluteString ?? page, isOpen: isOpen, isCut: o.isCut, dollars: o.dollars, steps: o.steps, log: log), false)
        } catch { return (.init(state: .failed, answer: "It didn't work: \(error)."), false) }
    }

    /// Opens what the user asked to see, in front of them. Only at the end of a task of theirs that worked, and not over an agent that is just using
    /// the screen; then the pill has the button for it.
    private func show(_ page: URL?, for j: Job) async -> Bool {
        guard j.byUser, let page, page.scheme == "https" || Named.isLocal(page), (try? await desk.gate(j.id)) != nil, desk.job(j.id)?.state.over == false, desk.job(j.id)?.background != true, !desk.hasOtherNews(j.id), desk.turn == nil || desk.isTurnAside else { return false }
        guard isInFront(j) else { return await inBrowser(page) }
        do {
            let (isThere, way) = try await front(j).show(page)
            if Home.test != nil { wouldDo(page.absoluteString) }
            if !isThere { behind[j.id] = way }
            return isThere
        } catch is CancellationError { return false } catch is Withdrawn { return false } catch { return await inBrowser(page) } // they have just said something new, and the task goes on with that
    }
    /// Opens the page with the switch that a task waits for. It allows nothing by itself.
    @discardableResult func openSwitch(_ id: Int) -> Bool {
        guard let w = desk.questions.first(where: { $0.id == id && $0.kind == .turnOn })?.needs else { return false }
        if Home.test != nil { wouldDo("settings \(w.rawValue)"); return true }
        return Access.open(w)
    }
    /// Whether something of this task waits to be seen: behind the button on its card, or a page that they haven't seen yet. Later "open it" is about something else.
    func hasWaiting(_ j: Job) -> Bool { behind[j.id] != nil || j.page != nil && j.opened != true && (j.ended ?? j.created).timeIntervalSinceNow > -600 }
    /// The page of a task that is over, when the user presses the button or says "open it". False: it didn't come up, and they can try it again.
    func visit(_ id: Int) async -> Bool {
        if let same = visits[id] { return await same.value }
        guard let j = desk.job(id) else { return false }
        let way = behind[id], page = Named.page(of: j), t = Task {
            // It is still open where the task has left it. If not, it is opened anew.
            if let way { let isThere = await way.bring(); rest(); if isThere { scene.visits(id, way); return true } }
            return if let page { await anew(page, id) } else { false }
        }
        visits[id] = t
        let isThere = await t.value
        visits[id] = nil
        if isThere { behind[id] = nil; opened(id); desk.wasOpened(id) }
        return isThere
    }
    var opened: (Int) -> Void = { _ in }
    private var visits: [Int: Task<Bool, Never>] = [:]
    /// In their Safari, like all that is done in front of them, and it is looked at whether it came. Where that can't be, their browser has to do.
    private func anew(_ page: URL, _ id: Int) async -> Bool {
        guard settings.front else { return await inBrowser(page) }
        defer { rest() }
        do {
            let s = try safari(), window = try await scene.window(for: id, isShown: true, s), p = try await SafariSurface(page, bridge: s, alone: window == nil, in: window, scene: scene, task: id)
            p.halt()
            if Home.test != nil { wouldDo(page.absoluteString) }
            if p.wasShown { scene.visits(id, (p.sight(), p.again())) }
            return p.wasShown
        } catch { return await inBrowser(page) }
    }
    /// What a task works with comes to the front, because the user wants to see it before they answer.
    func bringUp(_ id: Int) { Task { [weak self] in await self?.working[id]?(); self?.desk.changed() } }
    /// Whether a question is about something that lies behind what another task of theirs has put before them.
    private func isBehind(_ q: Question) -> Bool { q.job.map { working[$0] != nil && scene.shown != nil && scene.shown?.id != $0 } ?? false }
    private func inBrowser(_ page: URL) async -> Bool {
        // A test copy shows nothing and only writes it down.
        guard Home.test == nil else { wouldDo(page.absoluteString); return true }
        return (try? await NSWorkspace.shared.open(page, configuration: .init())) != nil
    }

    func stopAll() { ahead.drop(); commands.pause(true); desk.stopAll(); commands.stopAll(); helper?.stop() }
    /// The pill's Stop: every task, and what agents do right now. Apps that an agent has open but doesn't use stay, because of unsaved work.
    func stopWork() { ahead.drop(); commands.pause(true); desk.stopAll(); commands.stopBusy() }
    func switchAgents(_ on: Bool) { settings.agentsMayUse = on; if !on { desk.stopAgents(); commands.stopAll() } }
    func shutDown() { Wire.close(); voice?.close(); desk.shutDown(); stopAll(); ready?.shutDown() }

    /// What a task in the user's own Safari asks them.
    static func front(_ q: Question, isBehind: Bool = false) -> Card? {
        let no = Card.Button(title: "Not now", tag: .no(q.id))
        switch q.kind {
        case .safariOnce:
            return Card(kind: .ask, title: "May I read \(q.detail) in your Safari?", text: q.text, detail: "Your messages are there, and you haven’t asked for them. Only for this task.", buttons: [.init(title: "Allow", tag: .yes(q.id), strong: true), .init(title: "Don’t allow", tag: .no(q.id))])
        case .appOnce:
            return Card(kind: .ask, title: "May I work in \(q.detail)?", text: q.text, detail: "Your messages are there, and you haven’t asked for them. Only for this task.", buttons: [.init(title: "Allow", tag: .yes(q.id), strong: true), .init(title: "Don’t allow", tag: .no(q.id))])
        case .yourTurn: return Card(kind: .ask, title: "Your turn: sign in to \(q.detail)", text: q.text, detail: "Sign in on the page in Safari. I don’t see what you type there.", buttons: (isBehind ? q.job.map { [.init(title: "Show the page", tag: .show($0), strong: true)] } ?? [] : []) + [.init(title: "I’m in", tag: .yes(q.id)), no])
        case .prove: return Card(kind: .ask, title: "Your turn: \(q.detail) wants to see that you’re human", text: q.text, detail: "Do what the page in Safari asks for.", buttons: (isBehind ? q.job.map { [.init(title: "Show the page", tag: .show($0), strong: true)] } ?? [] : []) + [.init(title: "Done", tag: .yes(q.id)), no])
        case .turnOn:
            guard let w = q.needs else { return nil }
            return Card(kind: .ask, title: "One switch is missing: “\(w.name)”", text: q.text, detail: q.detail + " I go on by myself once it’s on.", buttons: [.init(title: w == .javascript ? "Open Safari" : "Open Settings", tag: .turnOn(q.id), strong: true), no])
        default: return nil
        }
    }

    /// A question the way it is asked, at the notch and in the window.
    func card(_ q: Question) -> Card {
        let mine = q.job.flatMap(desk.job)?.byUser == true
        return signIns.card(q, for: mine ? nil : q.who) ?? Self.front(q, isBehind: isBehind(q)) ?? (q.kind == .login
            ? Card(kind: .ask, title: !q.isApp ? "\(mine ? "May I" : "May \(q.who)") use your \(q.detail) login?" : "May \(q.who) use \(q.detail), signed in as you?", text: q.text, detail: (!q.isApp ? settings.logins ? "You signed in to it in \(Home.name)." : "In your Safari." : "In a copy of its own that you don’t see, not in yours.") + " Asked once, for all agents; you can take it back under Access. Risky steps are still asked every time.", buttons: [.init(title: "Allow", tag: .yes(q.id), strong: true), .init(title: "Don’t allow", tag: .no(q.id))])
            : q.kind == .screen
            ? Card(kind: .ask, title: "\(q.who) would like to use your screen and cursor", text: q.text, detail: q.app.map { "Its own \($0) comes to the front and moves your cursor, \(q.detail). It is saved and reopened for this, so its undo history and a running play test are lost. Move the mouse to pause it, or press Stop." } ?? "It lasts \(q.detail). It uses tools of its own, so Stop tells it to stop but can’t hold it back.", buttons: [.init(title: "Allow", tag: .yes(q.id), strong: true), .init(title: "Allow for 1 hour", tag: .giveHour(q.id)), .init(title: "Not now", tag: .no(q.id))])
            : q.kind == .help
            ? Card(kind: .ask, title: "\(q.who) needs you", text: q.text, detail: "It waits for you. Never give a password to an agent: only type one into the site or app itself.", buttons: (q.link.map { [.init(title: "Open \($0.host() ?? "")", tag: .link(q.id), strong: true)] } ?? []) + [.init(title: "I’ve done it", tag: .yes(q.id), strong: q.link == nil), .init(title: "Not now", tag: .no(q.id))])
            : Card(kind: .ask, title: mine ? "OK to go on?" : "\(q.who) needs your OK", text: q.text, detail: "Allow " + q.detail + ".", buttons: [.init(title: "Allow", tag: .yes(q.id), strong: true), .init(title: "Don’t allow", tag: .no(q.id))] + (isBehind(q) ? q.job.map { [.init(title: "Show it first", tag: .show($0))] } ?? [] : []), picture: q.picture))
    }
    /// macOS doesn't let agents have the cursor yet.
    var blocked: Card? {
        guard let b = commands.blocked, !Access.isAllowed else { return nil }
        return Card(kind: .ask, title: "\(b.who) needs your cursor, but macOS doesn’t allow it yet", text: b.reason, detail: "Switch on \(Home.name) under “\(Access.pageName)” once. After that, every turn at your screen is still asked for here.", buttons: [.init(title: "Open Settings", tag: .settings, strong: true), .init(title: "Not now", tag: .later)])
    }

    /// What waits for the user, each thing by a name of its own.
    var waiting: Set<String> { Set(desk.questions.map { "question \($0.id)" } + (commands.blocked.map { ["cursor \($0.who)"] } ?? []) + desk.jobs.filter { $0.state == .paused && !desk.isKept($0.id) }.map { "paused \($0.id)" }) }
    /// What the pill shows. `unread` are results that have just come.
    func cards(unread: [Int], isBoxOpen: Bool = false) -> [Card] {
        var out: [Card] = []
        out += desk.shown.map(card)
        // While the microphone is on, that is always to be seen somewhere.
        if let c = voice?.call, !isBoxOpen, !c.isOpen {
            // It is off. The ring shows that something is being done, so this is only there while the voice says something.
            if !c.said.isEmpty { out.append(Card(kind: .call, title: "Speaking", text: "Microphone off", buttons: [.init(title: "End", tag: .hangUp)], isDeaf: true)) }
        } else if let c = voice?.call, !isBoxOpen {
            let state = switch c.state { case .starting: "Starting…"; case .listening: "Listening"; case .thinking: "Thinking…"; case .speaking: "Speaking"; default: "Ending…" }
            out.append(Card(kind: .call, title: state, text: "Microphone on", buttons: [.init(title: "End", tag: .hangUp)]))
        }
        if let blocked { out.append(blocked) }
        if let t = desk.turn {
            if !desk.isTurnAside { out.append(desk.isTurnPaused(t)
                ? Card(kind: .screen, title: "Paused, the Mac is yours", text: "\(t.who) waits", buttons: [.init(title: "Go on", tag: .goOn), .init(title: "Stop", tag: .takeBack)])
                : Card(kind: .screen, title: "\(t.who) is using your screen", text: t.reason, buttons: [.init(title: "Stop", tag: .takeBack)])) }
        } else if let u = desk.openUntil, u > Date() {
            out.append(Card(kind: .screen, title: "Agents may use your screen", text: "until \(u.formatted(date: .omitted, time: .shortened))", buttons: [.init(title: "Take it back", tag: .takeBack)]))
        }
        // An agent's turn shows while it does something in it.
        let busy = commands.busy, work = desk.jobs.filter { j in j.state == .working && (j.byUser || busy.contains { $0.session == j.owner }) }, held = desk.jobs.filter { $0.state == .paused && !desk.isKept($0.id) }
        let others = busy.filter { b in !desk.jobs.contains { !$0.byUser && $0.owner == b.session && !$0.state.over } }
        if let first = work.first(where: { $0.id == scene.shown?.id }) ?? work.first(where: \.byUser) ?? work.first {
            let n = desk.jobs.filter { !$0.state.over && !desk.isKept($0.id) }.count + others.count - 1
            out.append(Card(kind: .hidden, title: "\(first.byUser ? Home.name : first.from) is working\(isInFront(first) ? "" : ", hidden")", text: first.doing.isEmpty ? first.goal : first.goal.prefix(40) + (first.goal.count > 40 ? "…" : "") + " · " + first.doing, detail: n > 0 ? "+\(n) more" : "", buttons: [n > 0 ? .init(title: "Stop all", tag: .stopAll) : .init(title: "Stop", tag: .stop(first.id))], count: n + 1))
        } else if let (session, who) = others.first {
            out.append(Card(kind: .hidden, title: "\(who) is using a hidden window", text: "", detail: others.count > 1 ? "+\(others.count - 1) more" : "", buttons: [others.count > 1 ? .init(title: "Stop all", tag: .stopAll) : .init(title: "Stop", tag: .stopAgent(session))], count: others.count))
        } else if let first = held.first {
            out.append(Card(kind: .hidden, title: held.count == 1 ? "Paused" : "\(held.count) tasks are paused", text: (first.byUser ? "" : "\(first.from): ") + first.goal, buttons: [.init(title: "Go on", tag: .resume), held.count > 1 ? .init(title: "Stop all", tag: .stopAll) : .init(title: "Stop", tag: .stop(first.id))]))
        }
        let cut = desk.cutOff.compactMap(desk.job).filter { $0.cut == true }
        if unread.contains(Out.cutOff), let first = cut.first {
            out.append(Card(kind: .bad, title: cut.count == 1 ? "A task was cut off" : "\(cut.count) tasks were cut off", text: cut.count == 1 ? first.title : cut.prefix(3).map { "• " + $0.title }.joined(separator: "\n") + (cut.count > 3 ? "\nand \(cut.count - 3) more" : ""),
                            buttons: [.init(title: "Go on", tag: .furtherCutOff, strong: true), .init(title: "", tag: .dismiss(Out.cutOff))]))
        }
        for j in unread.compactMap(desk.job).suffix(3) where j.state != .stopped {
            var b: [Card.Button] = [j.cut == true ? .init(title: "Go on", tag: .further(j.id), strong: true) : .init(title: "Copy", tag: .copy(j.id))]
            // What was done in front of them needs no second click.
            if behind[j.id] != nil || j.page != nil && j.opened != true && !isInFront(j) { b.append(.init(title: j.page == nil ? "Show it" : "Open page", tag: .page(j.id))) }
            out.append(Card(kind: j.state == .done ? .good : .bad, title: j.title, text: j.answer, buttons: b + [.init(title: "", tag: .dismiss(j.id))]))
        }
        return out
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = Engine(), pill = Pill(), box = CommandBox()
    private var island: Island? // made only in the copy that runs: making it clears the island
    private var item: NSStatusItem!, hotkey: Hotkey!, takeBack: Hotkey!, takesBack = false, shortcutWorks = true, spent = Engine.Spent(), out = Out(), open: Set<Int> = []
    private let outside = Outside()

    func applicationDidFinishLaunching(_: Notification) {
        do { guard try Wire.serve({ [engine] c, a, w in try await engine.commands.run(c, a, w) }) else { isSecond = true; return NSApp.terminate(nil) } }
        catch { NSLog("agents can't connect: \(error)") }
        engine.listen()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "cursorarrow.motionlines", accessibilityDescription: Home.name)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        hotkey = Hotkey(1) { [weak self] isReal in self?.summon(isReal) }
        takeBack = Hotkey(2) { [engine] _ in engine.takeBack() }
        shortcutWorks = hotkey.set(engine.settings.shortcut)
        box.entered = { [engine, weak self] text, task in
            if let task { engine.typed(text, for: task); return }
            if Words.isOpenIt(text), let j = engine.desk.jobs.filter({ $0.byUser && $0.state.over && $0.state != .stopped }).max(by: { $0.ended ?? $0.created < $1.ended ?? $1.created }), engine.hasWaiting(j) { self?.visit(j.id) } else { engine.typed(text) }
        }
        box.lines = { [engine] in engine.desk.lines }
        box.canContinue = { [engine] in engine.desk.canAnswer($0) }
        box.move = { [engine] id, by in if let i = engine.desk.waiting.firstIndex(where: { $0.id == id }) { engine.desk.move(id, to: i + 1 + by) } }
        box.pause = { [engine] id, isPaused in isPaused ? engine.desk.pause(id) : engine.desk.resume(id) }
        box.stop = { [engine] in engine.desk.stop($0) }
        box.stopAll = { [engine] in engine.stopWork() }
        engine.opened = { [weak self] in self?.out.drop($0) }
        box.typing = { [engine] in engine.voice?.typing() }
        box.opened = { [weak self, engine] in self?.out.unfold(); engine.getReady() }
        box.earlier = { [engine] in engine.desk.jobs.filter(\.byUser).reversed().map(\.goal) }
        // What was under it goes with it. Only what ends after that comes out again.
        box.closed = { [weak self, engine] in self?.out.close(); engine.voice?.endCall() }
        box.talkKey = { [weak self, engine] in self?.shortcutWorks == true && engine.canTalk ? Hotkey.shown(engine.settings.shortcut) : nil }
        box.canTalk = { [engine] in engine.canTalk }
        box.asks = { Home.test == nil && Access.microphone == .ask }
        box.talk = { [engine] in engine.voice?.startCall() }
        box.left = { [weak self] in self?.out.close(keepProblem: true); self?.update() }
        box.moved = { [weak self] in self?.hang() }
        outside.isInside = { [box, pill] in box.owns($0) || pill.owns($0) }
        outside.clicked = { [weak self] in
            guard let self else { return }
            box.clickedOutside()
            if out.click() { hang() }
        }
        hear()
        // Nobody is there to see that the microphone is on.
        // At once: held back until the app is in front, as usual for these two, would be never.
        for n in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] { DistributedNotificationCenter.default().addObserver(self, selector: #selector(nobodyLooks), name: .init(n), object: nil, suspensionBehavior: .deliverImmediately) }
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] { NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(nobodyLooks), name: n, object: nil) }
        pill.pressed = { [weak self] in self?.pressed($0) }
        island = Island()
        island?.pressed = { [weak self] in self?.pressed($0) }
        island?.changed = { [weak self] in self?.update() }
        engine.desk.changed = { [weak self] in self?.update() }
        engine.commands.changed = { [weak self] in self?.update() }
        if !engine.desk.cutOff.isEmpty { out.add(Out.cutOff); hide(Out.cutOff, after: 60) }
        update()
    }
    private func hear() {
        engine.voice?.levelChanged = { [weak self] in self?.box.hear($0) }
        engine.voice?.callChanged = { [weak self] in self?.callChanged() }
    }
    /// The shortcut: the box and the microphone together, or both off again. While the voice speaks, it only falls silent and listens. `isReal`: a finger pressed it, and not a program, which must not be able to
    /// switch the microphone on.
    private func summon(_ isReal: Bool) {
        // A finger that comes down twice wants it on, not on and off again: they are talking already. Esc, End and the locked screen still end it at once.
        let v = engine.voice
        guard Awake.now - summoned > 0.4 || v?.call?.isOpen != true && !box.isOpen else { return }
        if v?.call?.isOpen == true {
            if isReal, v?.silence() == true { summoned = Awake.now; return }
            v?.endCall()
            return box.close()
        }
        // Open without the microphone, such as from the menu: the key switches it on. When that has just failed, the key closes the box.
        // With a task given and the microphone off, the key opens it again, in the same conversation.
        if box.isOpen, !isReal || v?.problem.isEmpty != true { return box.close() }
        if isReal { summoned = Awake.now }
        if !box.isOpen { box.open() }
        if isReal, engine.canTalk { v?.startCall() }
    }
    /// When the key last opened the box, switched the microphone on or cut the voice short.
    private var summoned = -Double.infinity
    @objc private func nobodyLooks() { engine.voice?.endCall() }
    private var wasCalling = false
    private func callChanged() {
        let v = engine.voice, isOn = v?.call != nil
        if out.voiceProblem(v?.call?.problem ?? v?.problem ?? "", ended: wasCalling && !isOn) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Out.noticeSeconds) { [weak self] in self?.hang() }
        }
        box.show(v?.call, v?.problem ?? "")
        // Ended by a word or by Talk Back: the box goes too, unless something is typed in it or it has to say why.
        if wasCalling, !isOn, v?.problem.isEmpty != false, box.isOpen, box.isEmpty { box.close() }
        wasCalling = isOn
        update()
    }
    /// Opened again from Finder or Spotlight: the window. The microphone stays off, because any program can do this.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool { if island?.toPill() != true { window.open() }; return false }
    /// Saves logins that are in use, since sites renew their cookies. Not for longer than two seconds.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard engine.settings.logins, !isSecond else { return .terminateNow }
        var left = false
        func leave() { if !left { left = true; NSApp.reply(toApplicationShouldTerminate: true) } }
        Task { await engine.signIns.accounts.saveAll(); leave() }
        // A timer, because tasks stand still when the app is told to quit from within one.
        RunLoop.main.add(Timer(timeInterval: 2, repeats: false) { _ in MainActor.assumeIsolated { leave() } }, forMode: .common)
        return .terminateLater
    }
    func applicationWillTerminate(_: Notification) { if !isSecond { island?.end(); engine.shutDown() } }
    /// Another copy is running already. The list of tasks is that one's, and this one writes nothing over it.
    private var isSecond = false

    /// What comes by itself hangs under the open box, or at the notch when there is none.
    private func hang() {
        let cards = out.arrange(engine.cards(unread: out.results, isBoxOpen: box.isOpen), engine.waiting, boxOpen: box.isOpen)
        // Whose press it was can't be told in the island. So while an agent has the screen, the pill asks.
        if engine.desk.turn != nil { island?.toPill() }
        pill.show(engine.desk.turn == nil || !cards.contains { $0.kind == .ask } ? island?.takes(cards) ?? cards : cards, under: box.frame)
        outside.listen(box.isOpen || pill.cards.contains(where: \.goesAway))
    }
    private func update() {
        engine.watchScreen()
        // The shortcut exists only while there is something to take back.
        let needed = engine.desk.turn != nil || engine.desk.isScreenOpen
        if needed != takesBack { takesBack = needed; if needed { _ = takeBack.set(Hotkey.takeBack) } else { takeBack.drop() } }
        box.update()
        engine.voice?.update()
        for j in engine.desk.jobs where j.byUser {
            if !j.state.over { open.insert(j.id) }
            else if open.remove(j.id) != nil, j.state != .stopped { out.add(j.id); if j.background != true { hide(j.id, after: (j.opened == true ? 5 : 15) + Double(j.answer.count) / 12) } }
        }
        hang()
        if window.isOpen { window.refresh() }
    }

    // MARK: The window

    private let conversations = Conversations()
    private lazy var window: MainWindow = {
        MainWindow(page: { [unowned self] in page($0) }, hint: { [unowned self] in shortcutWorks ? Hotkey.shown(engine.settings.shortcut) : nil }, opens: { [unowned self] in if $0 == .access { engine.readLogins() } }) { [unowned self] in run($0) }
    }()
    private func page(_ s: MainWindow.Section) -> Page {
        switch s {
        case .home: return engine.home(engine.desk.asking.map(engine.card) + (engine.blocked.map { [$0] } ?? []))
        case .conversations: return conversations.page()
        case .access: return engine.access()
        case .settings:
            Task { let n = await Engine.Spent(engine.purse); if n != spent { spent = n; window.refresh() } }
            return engine.options(shortcutWorks: shortcutWorks, spent: spent)
        }
    }

    private func run(_ t: Page.Tag) {
        let e = engine
        switch t {
        case .card(let c): pressed(c)
        case .pause(let i): e.desk.pause(i)
        case .goOn(let i): e.desk.resume(i)
        case .first(let i): e.desk.job(i)?.byUser == true ? e.desk.now(i) : { e.desk.move(i, to: 1) }()
        case .again(let i): e.desk.again(i)
        case .apps(let on): e.settings.apps = on
        case .agents(let on): e.switchAgents(on)
        case .away(let on): e.settings.whileAway = on; e.desk.tick()
        case .screen(let n): n > 0 ? e.desk.giveScreen(minutes: n) : e.takeBack()
        case .microphoneSettings: Access.microphoneSettings()
        case .microphone(let on): e.settings.voice = on; if on { e.listen(); hear() } else { e.voice?.endCall() }
        case .keep(let on): Engine.voiceSettings?.set(on, forKey: "saveTranscripts")
        case .claude(let on): Engine.voiceSettings?.set(on, forKey: "askHaiku")
        case .listensFor(let s): Engine.voiceSettings?.set(s, forKey: "listensFor")
        case .signIn(let s): e.signIns.open(s)
        case .signOut(let s): e.signIns.forget(s)
        case .ask(let s): SignIns.tell(s) { try e.logins.forget(s) }
        case .closeApp(let s): e.commands.stop(session: s)
        case .everything:
            let open = Set(e.commands.apps.map(\.app)).sorted()
            guard !open.isEmpty else { e.takeEverythingBack(); break }
            window.ask("Take everything back?", "\(open.map { Words.quote($0) }.formatted(.list(type: .and))) \(open.count == 1 ? "closes" : "close") without saving. You stay signed in, and everything is asked for again.", "Take Back") { [weak self] in e.takeEverythingBack(); self?.window.refresh() }
        case .connect(let a):
            let me = Bundle.main.executablePath ?? "understudy"
            copy(a == "Codex" ? "codex mcp add understudy -- \"\(me)\" mcp" : "claude mcp add --scope user understudy -- \"\(me)\" mcp")
        case .key: if let w = window.window { e.askForKey(in: w) { [weak self] in self?.window.refresh() } }
        case .checkKey: e.checkKey { [weak self] in self?.window.refresh() }
        case .monthLimit(let n): e.settings.monthLimit = n
        case .dayLimit(let n): e.settings.dayLimit = n
        case .shortcut(let k): shortcutWorks = hotkey.set(k); e.settings.shortcut = k
        case .atLogin(let on): do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch { NSLog("opening at login: \(error)") }
        case .delete(let n): conversations.delete(n); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.window.refresh() }
        }
        window.refresh()
    }

    /// A result goes away by itself, but not while the pointer is on it. It stays in the menu.
    private func hide(_ id: Int, after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self, out.results.contains(id) else { return }
            if pill.isMouseInside { hide(id, after: 5) } else { read(id) }
        }
    }
    private func read(_ id: Int) { out.drop(id); update() }
    /// The result stays where it is until its page is there.
    private func visit(_ id: Int) { Task { _ = await engine.visit(id) } }

    private func pressed(_ t: Card.Tag) {
        switch t {
        case .stop(let i): engine.desk.stop(i)
        case .stopAgent(let s): engine.commands.stop(session: s)
        case .stopAll: engine.stopWork()
        case .takeBack: engine.takeBack()
        case .goOn: engine.goOn()
        case .giveHour(let i): if engine.desk.questions.contains(where: { $0.id == i }) { engine.desk.giveScreen(minutes: 60) } // starts with whoever asks now
        case .resume: engine.desk.resume(engine.desk.jobs.filter { $0.state == .paused && !engine.desk.isKept($0.id) }.map(\.id))
        case .link(let i): if let u = engine.desk.questions.first(where: { $0.id == i })?.link { NSWorkspace.shared.open(u) }
        case .settings: engine.commands.forgetBlocked(); Access.ask()
        case .turnOn(let i): engine.openSwitch(i)
        case .later: engine.commands.forgetBlocked()
        case .yes(let i):
            let q = engine.desk.questions.first { $0.id == i }
            engine.signIns.yes(i)
            if let q { engine.answered(q) }
        case .no(let i): engine.signIns.no(i)
        case .hangUp: engine.voice?.endCall()
        case .tasks: if !box.isOpen { box.open() } // to read and type; the microphone stays as it is
        case .history: window.open(.home)
        case .copy(let i): copy(engine.desk.job(i)?.answer ?? "")
        case .page(let i): visit(i)
        case .further(let i): engine.desk.further(i); read(i)
        case .furtherCutOff: engine.desk.furtherCutOff(); read(Out.cutOff)
        case .show(let i): engine.bringUp(i)
        case .dismiss: out.close(); update() // all that came out, and nothing older after it
        case .unfold: out.unfold(); update()
        }
    }
    private func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }

    // MARK: Menu

    func menuNeedsUpdate(_ m: NSMenu) {
        guard m === item.menu else { return }
        m.removeAllItems()
        let e = engine, s = e.settings
        func add(_ to: NSMenu, _ title: String, _ f: (() -> Void)? = nil) -> NSMenuItem { let i = Line(title, f); to.addItem(i); return i }
        _ = add(m, "Open \(Home.name)") { [weak self] in self?.window.open() }
        _ = add(m, "New Task…   \(shortcutWorks ? Hotkey.shown(s.shortcut) : "")") { [weak self] in self?.summon(false) } // a program can choose this line too, so it leaves the microphone off
        m.addItem(.separator())
        if e.desk.turn != nil || e.desk.isScreenOpen { _ = add(m, "Take My Screen Back   \(Hotkey.shown(Hotkey.takeBack))") { e.takeBack() } }
        if !e.desk.lines.isEmpty || !e.commands.busy.isEmpty || !e.commands.apps.isEmpty { _ = add(m, "Stop Everything") { e.stopAll() } }
        if s.voice, Engine.voiceApp == nil { _ = add(m, "The Voice Is Missing. Install \(Home.name) Again") }
        m.addItem(.separator())
        _ = add(m, "Quit \(Home.name)") { NSApp.terminate(nil) }
    }
}

/// A menu line that runs a closure. Without one it is only text.
private final class Line: NSMenuItem {
    private let run: (() -> Void)?
    init(_ title: String, _ run: (() -> Void)?) {
        self.run = run
        super.init(title: title, action: run == nil ? nil : #selector(go), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }
    @objc private func go() { run?() }
}
