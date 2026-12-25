import AgentCore
import AppKit

/// What the finished app does with a Backstage it doesn't own, with fixed actions instead of a model. `socket` is where that Backstage listens.
@MainActor enum Joint {
    private static var fails = 0, answers: [Bool] = [], questions: [String] = []
    private static func check(_ ok: Bool, _ s: String) { print((ok ? "ok    " : "FAIL  ") + s); if !ok { fails += 1 } }

    private static func lives(_ p: pid_t) -> Bool { var i = proc_bsdinfo(); return proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && i.pbi_status != UInt32(SZOMB) }
    private static func session(_ s: AppSurface) -> Session {
        let x = Session(askedByUser: false, opener: { _ in throw Failure("not in this test") }, ask: { q, d in questions.append(q + " / " + d); return answers.isEmpty ? false : answers.removeFirst() })
        x.add(s)
        return x
    }
    /// The number of a control, by what it is and its name.
    private static func id(_ s: AppSurface, _ what: String) async throws -> Int {
        let v = try await s.view()
        for l in v.lines { if let r = l.range(of: "[", options: []), l[r.upperBound...].contains(what), let n = Int(l[r.upperBound...].prefix { $0.isNumber }) { return n } }
        throw Failure("no \(what) in:\n" + v.lines.joined(separator: "\n"))
    }
    private static func act(_ x: Session, _ a: [String: Any]) async throws -> Session.Result { try await x.act([Action(a)]) }

    static func run(_ socket: String, _ practice: String) async throws {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, pointer = CGEvent(source: nil)!.location
        var moved: [String] = []
        let watch = Task { while !Task.isCancelled {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != front { moved.append("front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")") }
            if CGEvent(source: nil)!.location != pointer { moved.append("pointer") }
            try? await Task.sleep(for: .milliseconds(20))
        } }
        let stage = try Stage(installed: "", socket: socket)
        defer { stage.shutDown() }
        let before = (try stage.call("windows", [:])["windows"] as? [Any])?.count ?? 0
        check(true, "connected to a Backstage that was running already (\(before) windows)")
        func state(_ n: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent("state-\(n).json")))) as? [String: Any] ?? [:] }
        func kit(_ n: String) async throws -> AppSurface { let e = ["PRACTICE_STATE": out.appendingPathComponent("state-\(n).json").path]; return try await Task.detached { try AppSurface(stage: stage, target: practice, environment: e) }.value }
        func presets(_ n: String) -> Int { (state(n)["presets"] as? [String])?.count ?? -1 }

        func part(_ name: String, _ body: () async throws -> Void) async { do { try await body() } catch { check(false, "\(name) broke off: \("\(error)".prefix(500))") } }

        let a = try await kit("a"), x = session(a), b = try await kit("b"), y = session(b)
        if options["only"] == "story" { let f = out.appendingPathComponent("files/joint"); try Trials.prepare(f); return await story(stage, f.appendingPathComponent("notes.txt").path, late: true) }
        await part("Return in a dialog") {
        try await a.settle()
        if (try? await id(a, "\"Clean Up…\"")) == nil { _ = try await act(x, ["do": "click", "id": id(a, "\"General\"")]) }
        _ = try await act(x, ["do": "click", "id": id(a, "\"Clean Up…\"")])
        try await Task.sleep(for: .milliseconds(600))
        let reason = try await id(a, "field \"Reason\"")
        var press = Action(["do": "key", "text": "return"]); press.id = reason
        check(try await a.about(press)?.submits == "Delete All Presets", "it knows that Return presses “\(try await a.about(press)?.submits ?? "nothing")”")
        var r = try await act(x, ["do": "key", "id": reason, "text": "return"])
        check(r.failed && r.text.contains("NOT DONE") && presets("a") == 5, "Return there is not pressed without a yes: \(r.text.prefix(130))")
        r = try await act(x, ["do": "key", "id": reason, "text": "return", "harmless": true])
        check(r.failed && presets("a") == 5, "also when it is called harmless")
        if let d = try? await a.picture(), let j = Picture.marked(d, try await a.view().items) { try j.write(to: out.appendingPathComponent("dialog.jpg")) }
        answers = [false]
        r = try await x.askUser("Delete all presets?", id: reason)
        check(r.text.contains("said no") && presets("a") == 5, "asked “\(questions.last ?? "")”, and a no changes nothing")
        answers = [true]
        _ = try await x.askUser("Delete all presets?", id: reason)
        r = try await act(x, ["do": "key", "id": reason, "text": "return"])
        try await Task.sleep(for: .milliseconds(700))
        check(!r.failed && presets("a") == 0, "after a yes Return deletes them (\(presets("a")) left) \(r.failed ? r.text : "")")

        }
        await part("A shortcut that deletes") {
        try await b.settle()
        _ = try await act(y, ["do": "click", "id": id(b, "\"Presets\"")])
        _ = try await act(y, ["do": "click", "id": id(b, "\"Draft 2\"")])
        var r = try await act(y, ["do": "key", "text": "cmd+delete"])
        check(r.failed && presets("b") == 5, "cmd+delete is not pressed without a yes: \(r.text.prefix(130))")
        r = try await act(y, ["do": "key", "text": "cmd+delete", "harmless": true])
        check(r.failed && presets("b") == 5, "also when it is called harmless")
        answers = [true]
        _ = try await y.askUser("Delete the preset Draft 2?", id: id(b, "button \"Delete\""))
        r = try await act(y, ["do": "key", "text": "cmd+delete"])
        try await Task.sleep(for: .milliseconds(500))
        check(!r.failed && state("b")["deleted"] as? [String] == ["Draft 2"], "after a yes it deletes that one: \(state("b")["deleted"] ?? "nothing")")
        check(!NSWorkspace.shared.runningApplications.contains { $0.processIdentifier == a.pid && $0.isActive }, "the hidden app isn't the active one")

        }
        // An app of Apple's, and several at once.
        let folder = out.appendingPathComponent("files/joint")
        try Trials.prepare(folder)
        let notes = folder.appendingPathComponent("notes.txt").path
        var text: AppSurface?
        do { text = try await Task.detached { try AppSurface(stage: stage, target: "TextEdit", files: [notes]) }.value } catch { print("note  TextEdit: \(error)"); print("      windows: \((try? stage.call("windows", [:])["windows"]) ?? "?")".replacingOccurrences(of: "\n", with: " ")); await story(stage, notes, late: true) }
        let c = try await kit("c"), d = try await kit("d")
        await part("Several at once") { try await withThrowingTaskGroup(of: Void.self) { g in
            for (n, s, w) in [("c", c, "1111"), ("d", d, "2222")] { g.addTask { @MainActor in
                let z = session(s)
                _ = try await act(z, ["do": "click", "id": id(s, "\"Export\"")])
                for _ in 0..<3 { _ = try await act(z, ["do": "set", "id": id(s, "field \"Width\""), "text": w]) }
                let t = Date(), f = try await act(z, ["do": "set", "id": id(s, "\"Format\""), "text": n == "c" ? "GIF" : "MOV"])
                print(String(format: "      menu in \(n): %.1f s ", -t.timeIntervalSinceNow) + (f.failed ? f.text : "ok"))
                _ = try await act(z, ["do": "click", "id": id(s, "button \"Save\"")])
            } }
            if let text { g.addTask { @MainActor in
                let z = session(text), f = try await id(text, " field"), new = Trials.notes.replacingOccurrences(of: "12 March", with: "19 March")
                let one = try await act(z, ["do": "set", "id": f, "text": new]), two = try await act(z, ["do": "key", "text": "cmd+s"])
                check(!one.failed && !two.failed && (try? String(contentsOfFile: notes, encoding: .utf8)) == new, "TextEdit changed and saved the test document \(one.failed ? one.text : "")\(two.failed ? two.text : "")")
                // What macOS likes to correct: capitals, two spaces, quotes, dashes, spelling.
                let odd = "\n    i said  \"teh end\"  -- it's 1/2... ok. next  ", typed = " and  \"so\" -- teh rest. yes  "
                let three = try await act(z, ["do": "set", "id": id(text, " field"), "text": new + odd]), four = try await act(z, ["do": "type", "text": typed]), five = try await act(z, ["do": "key", "text": "cmd+s"])
                let got = (try? String(contentsOfFile: notes, encoding: .utf8)) ?? ""
                check(got == new + odd + typed, "text arrives exactly as written\(got == new + odd + typed ? "" : ": \(got.dropFirst(new.count).debugDescription)") \([three, four, five].filter(\.failed).map(\.text).joined(separator: " / ").prefix(500))")
            } }
            try await g.waitForAll()
        } }
        let sc = state("c")["saved"] as? [String: String] ?? [:], sd = state("d")["saved"] as? [String: String] ?? [:]
        check(sc["width"] == "1111" && sc["format"] == "GIF" && sd["width"] == "2222" && sd["format"] == "MOV", "two copies used at the same time didn't mix: \(sc["width"] ?? "-") \(sc["format"] ?? "-"), \(sd["width"] ?? "-") \(sd["format"] ?? "-")")
        if let i = try? await a.picture() { check(i.width > 100, "a picture of a hidden window: \(i.width) x \(i.height)") } else { check(false, "no picture of a hidden window") }

        // Quitting. A window that somebody else opened in the same Backstage has to stay.
        let theirs = (try stage.call("open", ["target": practice, "environment": ["PRACTICE_STATE": out.appendingPathComponent("state-e.json").path], "files": [String](), "timeout": 20])["pid"] as? NSNumber)?.int32Value ?? 0
        let mine = [a, b, c, d].map(\.pid) + (text.map { [$0.pid] } ?? [])
        let t = Date()
        await a.close()
        check(!lives(a.pid), String(format: "closing one ends that app (%.1f s)", -t.timeIntervalSinceNow))
        stage.shutDown()
        check(mine.allSatisfy { !lives($0) }, "quitting ends all \(mine.count) apps it opened")
        check(theirs > 0 && lives(theirs) && (try? stage.call("status", [:])) != nil, "Backstage and somebody else's app in it stay open")
        _ = try? stage.call("close", ["pid": Int(theirs)])
        try await Task.sleep(for: .milliseconds(1500))
        if lives(theirs) { kill(theirs, SIGTERM) } // this test opened it
        check((try stage.call("windows", [:])["windows"] as? [Any])?.count ?? -1 == before, "no window is left in Backstage")
        watch.cancel()
        let times = Dictionary(moved.map { ($0, 1) }, uniquingKeysWith: +)
        check(moved.isEmpty, "the front app and the pointer never changed \(times.isEmpty ? "" : "\(times)")")
        print("\(fails) problems")
    }

    /// What happens, moment by moment, when an app of Apple's is opened and handed to Backstage.
    private static func story(_ stage: Stage, _ file: String, late: Bool) async {
        let c = NSWorkspace.OpenConfiguration()
        (c.activates, c.hides, c.addsToRecentItems, c.createsNewApplicationInstance, c.promptsUserIfNeeded) = (false, true, false, true, false)
        c.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        let t = Date()
        guard let app = try? await NSWorkspace.shared.open([URL(fileURLWithPath: file)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: c) else { return print("      did not open") }
        func now(_ what: String) {
            let pid = app.processIdentifier
            var v: AnyObject?
            let e = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &v)
            let seen = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
                .map { w in "\((w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "?") layer \(w[kCGWindowLayer as String] ?? "?")\(w[kCGWindowIsOnscreen as String] as? Bool == true ? " shown" : "")" }
            print(String(format: "      %5.2f s ", -t.timeIntervalSinceNow) + "\(what): ready \(app.isFinishedLaunching), hidden \(app.isHidden), ended \(app.isTerminated), AX \(e.rawValue) \((v as? [Any])?.count ?? -1), windows \(seen)")
        }
        now("opened")
        if late { for _ in 0..<12 { try? await Task.sleep(for: .milliseconds(150)); now("before the handover") } }
        do { _ = try stage.call("adopt", ["pid": Int(app.processIdentifier)]); now("adopted") } catch { now("adopt: \(error)") }
        for i in 0..<6 { try? await Task.sleep(for: .milliseconds(i < 4 ? 150 : 500)); now("waiting") }
        app.unhide(); now("asked to show")
        for _ in 0..<2 { try? await Task.sleep(for: .milliseconds(500)); now("waiting") }
        if !app.isTerminated { app.forceTerminate() }
    }
}
