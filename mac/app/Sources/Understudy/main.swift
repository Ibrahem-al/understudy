import AgentCore
import AppKit

// One program: the app when opened, the command when called with words, the agent tools with `mcp`.

@MainActor func openApp() {
    let app = NSApplication.shared, delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}

/// A test copy: no menu, no pill, and nobody to say yes.
@MainActor func serve() throws {
    guard Home.test != nil else { throw Failure("serve is only for test copies") }
    let app = NSApplication.shared, engine = Engine()
    app.setActivationPolicy(.prohibited)
    engine.desk.changed = { engine.voice?.update(); DispatchQueue.main.async { if let q = engine.desk.question { engine.desk.answer(q.id, false) } } }
    guard try Wire.serve({ try await engine.commands.run($0, $1, $2) }) else { return }
    engine.listen()
    orders(engine)
    signal(SIGTERM, SIG_IGN)
    let end = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    end.setEventHandler { MainActor.assumeIsolated { engine.shutDown() }; exit(0) }
    end.resume()
    withExtendedLifetime(end) { app.run() }
}

/// What the key, the box and the pill do in the real app, for tests of a copy: lines on its standard input. "listen", "hush", or "type …" for a task of the
/// user's, which is refused when the copy may use Mac apps, or "press" for the key during a call. What the box would show of a call is printed.
@MainActor func orders(_ engine: Engine) {
    var levels: [Double] = []
    engine.voice?.levelChanged = { levels.append($0) }
    engine.voice?.callChanged = {
        print("call: \(engine.voice?.call.map { "\($0.state) heard \"\($0.heard)\" said \"\($0.said)\"" } ?? "none \(engine.voice?.problem ?? "")")")
        if engine.voice?.call == nil, !levels.isEmpty { print("loudness: \(levels.count) times, \(levels.min()!) to \(levels.max()!)"); levels = [] }
        fflush(stdout)
    }
    Thread.detachNewThread {
        while let l = readLine() { DispatchQueue.main.async { MainActor.assumeIsolated {
            if l == "listen" { engine.voice?.startCall() } else if l == "hush" || l == "press" && engine.voice?.silence() != true { engine.voice?.endCall() }
            else if l.hasPrefix("type "), !engine.settings.apps { engine.typed(String(l.dropFirst(5))) }
        } } }
    }
}

/// Has macOS ask for Accessibility. The app is opened a second time for it, only for this moment.
@MainActor func permission() throws {
    // Also when it was called through the link in ~/.local/bin.
    let app = (Bundle.main.executableURL ?? Bundle.main.bundleURL).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard Home.test == nil, app.pathExtension == "app" else { throw Failure("only the installed app can ask") }
    switch Access.step(isAllowed: Access.isAllowed, openedByMacOS: getppid() == 1) {
    case .nothing: return
    case .ask:
        NSApplication.shared.setActivationPolicy(.accessory)
        Access.ask()
        RunLoop.main.run(until: Date().addingTimeInterval(5)) // macOS shows the question a moment later
    case .reopen:
        if try Wire.call("ping", [:], who: "")?["accessibility"] as? Bool == true { return print("allowed already") }
        let p = Process()
        (p.executableURL, p.arguments) = (URL(fileURLWithPath: "/usr/bin/open"), ["-n", app.path, "--args", "permission"])
        try p.run()
        p.waitUntilExit()
        print("macOS is asking now")
    }
}

/// Pictures of the pill and the box, without showing them.
@MainActor func render(_ folder: String) throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try Render.run(to: URL(fileURLWithPath: folder))
}

let words = Array(CommandLine.arguments.dropFirst())
do {
    switch words.first {
    case nil where Bundle.main.bundleURL.pathExtension == "app": MainActor.assumeIsolated { openApp() }
    case "mcp": MCP.run()
    case "become": throw Stage.become(Array(words.dropFirst()))
    case "safari": MainActor.assumeIsolated { SafariHelper.serve() }
    case "serve": try MainActor.assumeIsolated { try serve() }
    case "idle": // for the installer: fails while anybody's work is going on
        if let n = try Wire.call("ping", [:], who: "")?["busy"] as? Int, n > 0 { throw Failure("\(n) tasks, windows or questions are open") }
    case "permission": try MainActor.assumeIsolated { try permission() }
    case "render": try MainActor.assumeIsolated { try render(words.count > 1 ? words[1] : ".") }
    default: exit(CLI.run(words))
    }
} catch { print("understudy: \(error)"); exit(1) }
