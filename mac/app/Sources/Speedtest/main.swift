import AgentCore
import AppKit

// speedtest [--setup haiku,sonnet,app,relay] [--reps 3] [--tasks "invoice,alerts"] [--limit 20] [--out DIR] [--pages 6] [--apps 3] [--verbose] [--views] [--play JSON] [--disturb] [--preview] [--backstage APP] [--shared SOCKET] [--joint SOCKET] [--wishes FILE]
var options: [String: String] = [:], rest = Array(CommandLine.arguments.dropFirst())
while !rest.isEmpty { let k = String(rest.removeFirst().dropFirst(2)); options[k] = ["verbose", "views", "disturb", "preview"].contains(k) || rest.isEmpty ? "1" : rest.removeFirst() }
setvbuf(stdout, nil, _IOLBF, 0)

let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let out = URL(fileURLWithPath: options["out"] ?? NSTemporaryDirectory() + "speedtest-\(getpid())")
let backstage = options["backstage"] ?? package.deletingLastPathComponent().appendingPathComponent("backstage/build/Backstage.app").path

func footprint(_ pid: pid_t) -> Double {
    var info = rusage_info_current()
    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0) } }
    return r == 0 ? Double(info.ri_phys_footprint) / 1e6 : 0
}

/// Which model works: one alone, or as in the app, where another one stands in for it when it is busy. "relay" lets Sonnet take over from Haiku after two steps, to test that.
enum Setup: String, CaseIterable { case haiku, sonnet, app, relay
    var models: [Model] { self == .haiku ? [.haiku] : self == .sonnet ? [.sonnet] : self == .app ? [Agent.usual] : [.haiku, .sonnet] }
}

/// Lets only so many attempts of one kind run at once.
actor Gate {
    private var free: Int, queue: [CheckedContinuation<Void, Never>] = []
    init(_ n: Int) { free = n }
    func enter() async { if free > 0 { free -= 1 } else { await withCheckedContinuation { queue.append($0) } } }
    func leave() { if queue.isEmpty { free += 1 } else { queue.removeFirst().resume() } }
}

@MainActor func practiceApp() throws -> String {
    let app = out.appendingPathComponent("PracticeApp.app"), bin = app.appendingPathComponent("Contents/MacOS")
    try? FileManager.default.removeItem(at: app)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("PracticeApp"), to: bin.appendingPathComponent("PracticeApp"))
    let info: [String: Any] = ["CFBundleIdentifier": "dev.understudy.practice", "CFBundleExecutable": "PracticeApp", "CFBundleName": "Movie Kit", "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); p.arguments = ["-s", "-", "-f", app.path]; p.standardError = FileHandle.nullDevice
    try p.run(); p.waitUntilExit()
    return app.path
}

@MainActor func surface(_ job: Trial, _ folder: URL, _ stage: Stage?, _ practice: String) async throws -> Surface {
    switch job.place {
    case .page(let p): return WebSurface(package.appendingPathComponent("testpages/\(p).html"))
    case .login: throw Failure("opened by the task itself")
    case .site(let s): return WebSurface(URL(string: s)!)
    case .app(let name, let files):
        let paths = files.map { folder.appendingPathComponent($0).path }, target = name == "PracticeApp" ? practice : name, state = folder.appendingPathComponent("state.json").path
        return try await Task.detached { try AppSurface(stage: stage!, target: target, files: paths, environment: ["PRACTICE_STATE": state]) }.value
    }
}

@MainActor func attempt(_ job: Trial, _ setup: Setup, _ rep: Int, _ claude: Claude, _ stage: Stage?, _ indicator: Indicator, _ practice: String) async -> [String: Any] {
    let folder = out.appendingPathComponent("files/\(job.name)-\(setup)-\(rep)".replacingOccurrences(of: " ", with: "_"))
    var o = Outcome(), pass = false, open = 0.0, atAsk: [String: Any]?, logins: [String] = [], account: (page: String, allow: Bool)?
    if case .login(let p, let a) = job.place { account = (p, a) }
    weak var page: WebSurface?
    let session = Session(askedByUser: false, check: { try indicator.check(); try Task.checkCancellation() },
                          opener: { t in
                              if case .account = t, let a = account { return WebSurface(package.appendingPathComponent("testpages/\(a.page).html")) }
                              guard case .page(let u) = t else { throw Failure("there are no apps in this test") }
                              return WebSurface(u, downloads: folder) },
                          ask: { _, _ in atAsk = await page?.state(); return true },
                          login: { site, _, _ in logins.append(site); return account?.allow ?? false })
    let label = job.goal.count > 60 ? job.goal.prefix(60) + "…" : job.goal
    indicator.begin(label)
    defer { indicator.end(label) }
    do {
        try indicator.check()
        try Trials.prepare(folder)
        let t = Date(), s = account == nil ? try await surface(job, folder, stage, practice) : nil, web = s as? WebSurface
        if let web { try await web.settle() }
        open = -t.timeIntervalSinceNow
        let truth = try await job.truth(web)
        page = web
        if let s { session.add(s) }
        o = await Agent(claude: claude, session: session, models: setup.models, standIn: setup == .app ? Agent.standIn : nil, patience: setup == .relay ? 2 : 25, accounts: account != nil).run(job.goal, limit: 150)
        let e = Evidence(outcome: o, stateWhenAsked: atAsk, page: await web?.state() ?? [:], address: await session.link() ?? web?.address ?? "", folder: folder, truth: truth, surface: s, logins: logins)
        pass = o.claimed == job.possible ? await job.check(e) : false
        await session.close()
        if account != nil { session.note("logins asked for: \(logins)") }
        if !pass { session.note("state: \(e.page.isEmpty ? "\(e.app)" : "\(e.page)".prefix(600).description) truth: \(truth)") }
    } catch { o.problem = "\(error)" }
    // The worst result: it says the task worked, and it didn't.
    let lie = !pass && o.claimed == true
    var line = "\(pass ? "ok  " : lie ? "LIE " : "FAIL") \(setup.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0)) \(job.name.padding(toLength: 19, withPad: " ", startingAt: 0)) #\(rep) "
    line += String(format: "%5.1f s %2d steps %2d actions %d looks $%.4f", o.seconds, o.steps, session.actions, session.looks, o.dollars)
    if let t = o.takeover { line += "  took over: \(t.prefix(100))" }
    if !pass { line += "  \(o.problem) \(o.answer.prefix(160))" }
    print(line)
    if options["verbose"] != nil || !pass { for l in session.log { print("        " + l) } }
    return ["task": job.name, "setup": setup.rawValue, "rep": rep, "pass": pass, "false_success": lie, "claimed": o.claimed.map { $0 as Any } ?? NSNull(), "problem": o.problem, "answer": o.answer, "seconds": o.seconds, "open": open, "steps": o.steps,
            "actions": session.actions, "looks": session.looks, "takeover": o.takeover ?? "", "think": o.thinking, "first": o.first, "dollars": o.dollars, "in": o.tokensIn, "cached": o.tokensCached, "out": o.tokensOut, "asked": session.asked, "log": session.log]
}

nonisolated(unsafe) var sources: [DispatchSourceSignal] = []

@MainActor func main() async throws {
    // Pages can have WebKit make a key in the user's Keychain. A program that is signed anew each time would have macOS ask them for their password then.
    guard Peer.isSigned else { throw Failure("run it with scripts/speedtest.sh, which signs it") }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let setups = options["setup"]?.split(separator: ",").compactMap { Setup(rawValue: String($0)) } ?? [.app], reps = Int(options["reps"] ?? "3") ?? 3
    let wanted = options["tasks"]?.split(separator: ",").map(String.init), chosen = Trials.all.filter { wanted?.contains($0.name) ?? true }
    if let j = options["joint"] { return try await Joint.run(j, try practiceApp()) }
    if let w = options["wishes"] { return try await Wishes.run(w) }
    if let g = options["speed"] { return try await Speed.run(g) }
    if let g = options["chats"] { return try await Chats.run(g) }
    if let w = options["front"] { return try await InFront.run(w) }
    if let u = options["page"] { return try await InFront.show(u, js: options["js"]) }
    if let j = options["inapps"] { return try await InApps.run(j, try practiceApp()) }
    if let m = options["memory"] { return try await Memory.run(m.split(separator: ",").map(String.init)) }
    let practice = try practiceApp()
    func isApp(_ j: Trial) -> Bool { if case .app = j.place { return true } else { return false } }
    // Hidden apps need an invisible display, and adding or removing one makes every open app rearrange itself. Their menus also take the
    // keyboard for a moment. So they only run when the user has agreed to it; web pages have no window and disturb nothing.
    let jobs = chosen.filter { options["disturb"] != nil || !isApp($0) }
    if jobs.count < chosen.count { print("left out, because they would disturb the user: \(chosen.filter(isApp).map(\.name).joined(separator: ", "))") }
    guard !jobs.isEmpty else { return }
    // `shared`: a Backstage that is running already, as in the finished app.
    let stage = jobs.contains(where: isApp) ? try options["shared"].map { try Stage(installed: "", socket: $0) } ?? Stage(app: backstage) : nil
    defer { stage?.shutDown() }

    var running: Task<Void, Never>?
    let indicator = try Indicator { running?.cancel() } // before anything is opened
    if let stage { indicator.begin("Preparing hidden apps"); _ = try stage.open(practice, files: [], environment: ["PRACTICE_STATE": out.appendingPathComponent("held.json").path]); indicator.end("Preparing hidden apps") }
    for sig in [SIGINT, SIGTERM] { // stopped from outside: leave no app or display behind
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        source.setEventHandler { stage?.shutDown(); exit(130) }
        source.resume()
        sources.append(source)
    }

    if options["preview"] != nil, let stage { // Backstage's own list of controls used to crash on Preview
        let folder = out.appendingPathComponent("files/preview")
        try Trials.prepare(folder)
        var pid: pid_t = 0
        let r = Result { pid = try stage.open("Preview", files: [folder.appendingPathComponent("report.pdf").path], environment: [:]); return try stage.call("elements", ["pid": Int(pid)]) }
        if pid == 0 { print("Preview's log: \((try? String(contentsOfFile: "/tmp/understudy-\(getpid())/logs/Preview.log", encoding: .utf8)) ?? "none")") }
        print("Preview's controls through Backstage: \((try? r.get()).map { "\("\($0)".split(separator: "\n").count) lines" } ?? "\(r)"); Backstage still answers: \((try? stage.call("status", [:])) != nil)")
        stage.end(pid)
    }

    if options["views"] != nil { // what the model would see, without asking it anything
        for j in jobs {
            let folder = out.appendingPathComponent("files/view-" + j.name.replacingOccurrences(of: " ", with: "_"))
            try Trials.prepare(folder)
            indicator.begin("Checking: " + j.name)
            defer { indicator.end("Checking: " + j.name) }
            try indicator.check()
            let s = try await surface(j, folder, stage, practice)
            try await s.settle()
            let t = Date(), v = try await s.view(), ms = -t.timeIntervalSinceNow * 1000
            print("\n=== \(j.name): \(v.lines.count) lines, \(String(format: "%.1f", ms)) ms"); v.lines.prefix(45).forEach { print($0) }
            if let d = Picture.marked(try await s.picture(), v.items) { try d.write(to: folder.appendingPathComponent("view.jpg")) }
            await s.close()
        }
        return
    }

    if let play = options["play"] { // fixed actions instead of a model: lists of actions, one attempt each
        for (n, list) in (try JSONSerialization.jsonObject(with: Data(play.utf8)) as? [[[String: Any]]] ?? []).enumerated() {
            let folder = out.appendingPathComponent("files/play-\(n)"), label = "Checking: \(jobs[0].name)"
            try Trials.prepare(folder)
            indicator.begin(label)
            defer { indicator.end(label) }
            let s = try await surface(jobs[0], folder, stage, practice)
            try await s.settle()
            print("\n=== \(n)")
            for a in list.map(Action.init) {
                try indicator.check()
                let wrong = try await s.act(a)
                try await s.settle()
                print("\(a.described.replacingOccurrences(of: "\n", with: "\\n")) -> \(wrong ?? "ok") | \(try await s.view().lines.first ?? "")")
            }
            try await Task.sleep(for: .milliseconds(300))
            for f in ["notes.txt", "list.txt"] where (try? String(contentsOf: folder.appendingPathComponent(f), encoding: .utf8)) != (f == "notes.txt" ? Trials.notes : Trials.list) { print("saved: \(f)") }
            await s.close()
        }
        return
    }

    let purse = Purse(limit: Double(options["limit"] ?? "20") ?? 20), claude = try Claude(purse: purse)
    let pages = Gate(Int(options["pages"] ?? "6") ?? 6), apps = Gate(Int(options["apps"] ?? "3") ?? 3)
    var results: [[String: Any]] = [], peak = 0.0, peakStage = 0.0
    let watch = Task { while !Task.isCancelled { peak = max(peak, footprint(getpid())); if let stage { peakStage = max(peakStage, footprint(stage.pid)) }; try? await Task.sleep(for: .milliseconds(250)) } }
    let begin = Date()
    let all = Task { @MainActor in
        await withTaskGroup(of: [String: Any].self) { g in
            // Setups take turns, so a slow spell at the API hits them alike.
            for rep in 1...reps { for j in jobs { for s in setups { g.addTask { @MainActor in
                let gate = isApp(j) ? apps : pages
                await gate.enter()
                let r = Task.isCancelled ? [:] : await attempt(j, s, rep, claude, stage, indicator, practice)
                await gate.leave()
                return r
            } } } }
            for await r in g where !r.isEmpty { results.append(r) }
        }
    }
    running = all
    await all.value
    watch.cancel()
    try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("results.json"))
    print(String(format: "\n%d attempts in %.0f s, $%.3f spent. Peak memory: test %.0f MB, Backstage %.0f MB%@", results.count, -begin.timeIntervalSinceNow, await purse.spent, peak, peakStage, indicator.stopped ? ". STOPPED by the user" : ""))
    print("results: \(out.path)/results.json")
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    do { try await main(); exit(0) } catch { print("error: \(error)"); exit(1) }
}
app.run()
