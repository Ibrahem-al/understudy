import AgentCore
import AppKit

/// `understudy …` for agents and scripts. Talks to the running app.
enum CLI {
    static let help = """
    understudy: out of sight, what would otherwise need the user's screen and cursor.

    Agents: only for what you can't do in the background yourself. If files, commands, web fetch or another connection can do it, use those.

    First put your work in line. The user sees it in their list, with your name, and can move, pause or stop it. You do it yourself when it is your turn:
      queue "WHAT" --where web|app|studio|screen
                                 print its id and wait until it is your turn. Run it in the background and do something else
                                 meanwhile (--no-wait: only print the id)
      wait ID                    the same for one that is in line already. Ends with 0 when it is your turn
      finish "RESULT" [--failed] as soon as you are done: closes your windows and lets the next one in (--id N: another one)
      status [ID]                what you have in line
      stop ID                    take it out of the line
    A turn in which you do nothing for a few minutes ends.

    Web pages that need clicks, in a hidden browser that is signed in nowhere:
      open ADDRESS               open a page and print what it shows, with a number for every control
                                 (--keep: next to the page you have, not instead of it;
                                 --account --why "…": with the user's login, which they are asked for once per site)
      open APP [--file PATH]     the same for a Mac app, as a copy of your own, if the user has switched that on.
                                 Roblox Studio needs one local place. More actions there: right_click (text: the item to pick),
                                 drag (to_x, to_y), key with seconds to hold it
      act 'JSON'                 for example '[{"do":"set","id":4,"text":"hello"},{"do":"click","id":5}]'
      look FILE.jpg              save a picture of the page
      ask "QUESTION" --id N      (or --action 'JSON', for a step that isn't a click) get the user's OK before you press N (sending, paying, deleting, installing, agreeing, merging…)
      close                      close the page

    The user's own screen and cursor, for what can't be done out of sight. Needs their OK each time:
      screen "REASON" [--minutes N]   ask, wait for the answer, print the turn's id
                                      (--window N: bring the Roblox Studio you have open here to their screen for it.
                                      It is saved and opened anew; act then uses their real cursor)
      release ID                      give the screen back as soon as you are done

    When you can't go on without the user and they may not be looking at you:
      need "WHAT" [--link URL]        something only they can do, such as signing in; waits until they say it's done
      need "WHAT" --allow             their OK for a risky step that you take with your own tools

    For the user:
      permission                 have macOS ask for the permission that Mac apps need (Accessibility)

      mcp                        the same as tools for an agent (MCP over standard input and output)

    Options: --from NAME (shown to the user), --session NAME (for several pages at once), --window N
    """

    static func run(_ a: [String]) -> Int32 {
        do { return try perform(a) } catch { FileHandle.standardError.write(Data("understudy: \(error)\n".utf8)); return 1 }
    }

    private static func perform(_ all: [String]) throws -> Int32 {
        var words: [String] = [], options: [String: String] = [:], files: [String] = [], i = 0
        while i < all.count {
            let s = all[i]
            i += 1
            guard s.hasPrefix("--") else { words.append(s); continue }
            let k = String(s.dropFirst(2))
            if ["no-wait", "help", "keep", "account", "allow", "failed"].contains(k) { options[k] = "1"; continue }
            guard ["from", "session", "window", "id", "minutes", "why", "file", "action", "link", "where"].contains(k) else { throw Failure("unknown option \(s) (see `understudy help`)") }
            guard i < all.count else { throw Failure("\(s) needs a value") }
            if k == "file" { files.append(URL(fileURLWithPath: all[i]).path) } else { options[k] = all[i] }
            i += 1
        }
        let command = words.isEmpty ? "help" : words.removeFirst(), me = caller(), who = options["from"] ?? me.name
        func word(_ what: String) throws -> String { guard let w = words.first else { throw Failure("\(what) is missing (see `understudy help`)") }; return w }
        // What an agent started belongs to that agent, whichever of its shells asks. A name of its own for `--session` stays apart from another agent's.
        // One that isn't known here may start a new shell for every command, and then only that name is the same each time.
        let session = options["session"].map { me.isKnown ? "cli-\(me.id)-\($0)" : "cli-named-\($0)" } ?? "cli-\(me.id)"
        func call(_ c: String, _ args: [String: Any]) throws -> [String: Any] { try Client.call(c, args.merging(["session": session]) { $1 }, who: who) }
        var exact: [String: Any] = ["session": session]
        exact["window"] = options["window"]
        /// Waits for its turn first, when need be: without a word about its work it is in line all the same. nil when it is off the list.
        func inTurn(_ c: String, _ a: [String: Any]) throws -> [String: Any]? {
            let a = a.merging(["wait": 0]) { $1 }
            var r = try call(c, a)
            while r["waiting"] as? Bool == true, let id = r["id"] {
                FileHandle.standardError.write(Data("\(r["text"] ?? "")\n".utf8))
                guard try waitForTurn(id) == 0 else { return nil }
                r = try call(c, a)
            }
            return r
        }
        func show(_ r: [String: Any]) -> Int32 { print(r["text"] as? String ?? ""); return r["failed"] as? Bool == true ? 1 : 0 }

        switch options["help"] != nil ? "help" : command {
        case "help": print(help); return 0
        case "queue", "do":
            if command == "do" { FileHandle.standardError.write(Data("Understudy's own assistant works only for the user now, so this is in line for you to do yourself.\n".utf8)) }
            else { guard let w = options["where"], Place(rawValue: w) != nil else { throw Failure("say where, with --where web, app, studio or screen") } }
            let r = try call("queue", ["goal": try word("what you will do"), "where": options["where"] ?? "", "wait": 0]), id = r["id"] ?? 0
            print("\(id)")
            fflush(stdout)
            return options["no-wait"] != nil ? 0 : try waitForTurn(id)
        case "wait": return try waitForTurn(try word("the task's id"))
        case "finish":
            var a: [String: Any] = ["result": words.first ?? "", "failed": options["failed"] != nil]
            a["id"] = options["id"]
            let r = try call("finish", a)
            guard r["failed"] as? Bool != true else { return show(r) }
            print(r["stopped_by_user"] == nil ? "off the list" : "off the list: the user had stopped it. Don't start it again unless they ask")
            return 0
        case "status":
            let r = try call("status", words.first.map { ["id": $0] } ?? [:])
            for t in r["tasks"] as? [[String: Any]] ?? [r] { print("\(t["id"] ?? "?")  \(t["state"] ?? "")  \(t["goal"] ?? "")\((t["answer"] ?? t["note"]).map { "\n    \($0)" } ?? "")") }
            return 0
        case "stop":
            let r = try call("stop", ["id": try word("the task's id")])
            guard r["failed"] as? Bool != true else { return show(r) }
            print("off the list")
            return 0
        case "open":
            guard let r = try inTurn("open", exact.merging(["address": try word("the address"), "files": files, "keep": options["keep"] != nil, "account": options["account"] != nil, "why": options["why"] ?? ""]) { $1 }) else { return 1 }
            return show(r)
        case "act":
            guard let list = try? JSONSerialization.jsonObject(with: Data(try word("the actions").utf8)) as? [[String: Any]] else { throw Failure("the actions must be a JSON list") }
            return show(try call("act", exact.merging(["actions": list]) { $1 }))
        case "look":
            let r = try call("look", exact), file = try word("the file")
            guard let p = try (r["picture"] as? String).flatMap({ Data(base64Encoded: $0) }) ?? Client.shot(r) else { return show(r) }
            try p.write(to: URL(fileURLWithPath: file))
            print(file)
            return 0
        case "ask":
            var step: [String: Any] = [:]
            if let id = options["id"] { step["id"] = id }
            if let s = options["action"] {
                guard let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { throw Failure("--action must be a JSON object") }
                step["action"] = d
            }
            guard !step.isEmpty else { throw Failure("say which control you will press, with --id, or what you will do, with --action") }
            var r: [String: Any]
            repeat { r = try call("ask_user", exact.merging(step.merging(["question": try word("the question")]) { $1 }) { $1 }) } while r["waiting"] != nil
            _ = show(r)
            return r["state"] as? String == "yes" ? 0 : 1 // so that a script goes on only after a yes
        case "need":
            var r: [String: Any]
            repeat { r = try call("need", ["session": exact["session"]!, "text": try word("what you need"), "kind": options["allow"] == nil ? "do" : "allow", "link": options["link"] ?? "", "wait": 30]) } while r["state"] as? String == "waiting"
            print(r["state"] as? String == "yes" ? options["allow"] == nil ? "done" : "allowed" : "the user said \(options["allow"] == nil ? "not now" : "no")")
            return r["state"] as? String == "yes" ? 0 : 1
        case "close": return show(try call("close", exact))
        case "screen":
            guard var r = try inTurn("screen", exact.merging(["reason": try word("the reason"), "minutes": options["minutes"] ?? "2"]) { $1 }) else { return 1 }
            while ["waiting", "moving"].contains(r["state"] as? String) { r = try call("screen_status", ["id": r["id"] ?? 0, "wait": 30]) }
            guard r["state"] as? String == "granted" else { throw Failure("no screen: \(r["text"] ?? r["note"] ?? "")") }
            print("\(r["id"] ?? "")")
            if let t = r["text"] { print(t) }
            return 0
        case "release":
            let r = try call("release_screen", ["id": try word("the turn's id")])
            return r["text"] == nil ? 0 : show(r)
        default: throw Failure("unknown command \"\(command)\"\n\n" + help)
        }
    }

    /// How an agent calls this command.
    static var quoted: String { let p = Bundle.main.executablePath ?? "understudy"; return p.contains(" ") ? "\"\(p)\"" : p }
    /// Costs nothing while it waits.
    private static func waitForTurn(_ id: Any) throws -> Int32 {
        while true {
            let r = try Client.call("wait", ["id": id, "wait": 600], who: "An agent")
            if over(r) {
                FileHandle.standardError.write(Data((r["stopped_by_user"] == nil ? "off the list: it has ended. Put it in line again if it isn't done\n" : "the user has stopped it. Don't start it again unless they ask\n").utf8))
                return 1
            }
            if r["turn"] as? Bool == true, r["state"] as? String != "paused" { print("it is your turn (\(id))"); return 0 }
        }
    }

    static func over(_ r: [String: Any]) -> Bool { Job.State(rawValue: r["state"] as? String ?? "")?.over ?? true }

    /// The agent that runs this command, for the pill. Only a name to show; it gives no rights.
    /// `id` tells two of the same kind apart: the number and start of the agent's program, or of the shell when there is no agent.
    static func caller() -> (name: String, id: String, isKnown: Bool) {
        func info(_ p: pid_t) -> proc_bsdinfo? { var i = proc_bsdinfo(); return proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 ? i : nil }
        func id(_ p: pid_t) -> String { "\(p)-\(info(p)?.pbi_start_tvsec ?? 0)" }
        var pid = getppid()
        for _ in 0..<12 where pid > 1 {
            var path = [CChar](repeating: 0, count: 4096)
            proc_pidpath(pid, &path, 4096)
            if let n = agent(String(cString: path)) { return (n, id(pid), true) }
            guard let i = info(pid) else { break }
            pid = pid_t(i.pbi_ppid)
        }
        return ("Terminal", id(getppid()), false)
    }
    static func agent(_ s: String) -> String? {
        let l = s.lowercased()
        return [("claude", "Claude"), ("codex", "Codex"), ("gemini", "Gemini"), ("antigravity", "Antigravity"), ("/agy", "Antigravity"), ("cursor", "Cursor"), ("t3 code", "T3 Code")].first { l.contains($0.0) }?.1
    }
}

enum Client {
    /// Calls the running app, starting it first if needed.
    static func call(_ command: String, _ args: [String: Any], who: String) throws -> [String: Any] {
        if let r = try Wire.call(command, args, who: who) { return r }
        try launch()
        for _ in 0..<100 {
            usleep(100_000)
            if let r = try Wire.call(command, args, who: who) { return r }
        }
        throw Failure("the \(Home.name) app did not start")
    }

    /// A picture of a window on the user's screen. Taken from here, because macOS goes by the app that runs this, and that one may have the
    /// user's permission to record the screen. nil when the answer names no window.
    static func shot(_ r: [String: Any]) throws -> Data? {
        guard let s = r["shot"] as? [String: Any], let n = s["window"] as? Int, let w = s["width"] as? Int, let h = s["height"] as? Int else { return nil }
        guard CGPreflightScreenCaptureAccess() else { throw Failure("no picture: the app you run in may not record the screen. Go by the text") }
        let file = NSTemporaryDirectory() + "understudy-\(UUID().uuidString).png", p = Process()
        defer { try? FileManager.default.removeItem(atPath: file) }
        (p.executableURL, p.arguments) = (URL(fileURLWithPath: "/usr/sbin/screencapture"), ["-x", "-o", "-l", "\(n)", file])
        (p.standardInput, p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try p.run()
        p.waitUntilExit()
        // One pixel for each point, so a place in the picture is the place to click.
        guard let d = FileManager.default.contents(atPath: file), let i = NSBitmapImageRep(data: d)?.cgImage,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure("no picture could be taken") }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) }
    }

    private static func launch() throws {
        let bundle = Bundle.main.bundleURL, app = bundle.pathExtension == "app" ? bundle.path : "/Applications/\(Home.name).app", p = Process()
        if Home.test == nil {
            guard FileManager.default.fileExists(atPath: app) else { throw Failure("\(Home.name).app is not installed") }
            (p.executableURL, p.arguments) = (URL(fileURLWithPath: "/usr/bin/open"), ["-g", app])
        } else { (p.executableURL, p.arguments) = (Bundle.main.executableURL, ["serve"]) } // a test copy shows nothing
        // Not ours to share: for the MCP server, standard output is the conversation.
        (p.standardInput, p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try p.run()
    }
}
