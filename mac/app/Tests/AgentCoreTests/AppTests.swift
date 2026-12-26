@testable import AgentCore
import AppKit
import Testing

/// Answers like Backstage does, but opens nothing: its "apps" are programs without a window.
private final class PretendBackstage: @unchecked Sendable {
    let path = "/tmp/us-b\(UInt32.random(in: 0...(.max))).sock"
    private let lock = NSLock(), listener: Int32
    private var said: [String] = [], children: [Process] = []
    var allowed = true, stubborn = false
    /// Asked to quit, its apps ask whether to save.
    var holdsOn = false
    /// A window with a dialog in it, for reading controls through Backstage.
    var controls: [Int: [String: Any]] = [
        1: ["role": "AXWindow", "title": "Untitled", "frame": [100, 50, 800, 600], "children": [2, 3, 4]],
        2: ["role": "AXTextField", "description": "Title", "value": "old", "frame": [120, 90, 200, 20]],
        3: ["role": "AXCheckBox", "title": "Bold", "value": 0, "frame": [120, 120, 60, 20]],
        4: ["role": "AXSheet", "children": [5, 6], "frame": [300, 80, 300, 150]],
        5: ["role": "AXStaticText", "value": "Delete “Layer 1”?"],
        6: ["role": "AXButton", "title": "OK", "frame": [500, 180, 60, 20], "enabled": true],
    ]
    /// Whether window 7 is there too.
    var alsoOpen: () -> Bool = { false }
    /// The one in front, and the app's menus.
    var front: Int?, menuBar: Int?
    /// How many controls were read one by one.
    var reads = 0
    /// What has the keyboard, and what can get it.
    var focus = 2, takesFocus: Set<Int> = [2], tabTo: Int?, hasWindow = false
    /// The button that Return presses in the window.
    var preset: Int?
    /// Where Return goes on to, and how long the app takes to say that the keyboard has moved. `keeps`: what is typed shows up in the field.
    var returnTo: Int?, slow = 0.0, keeps = false
    /// How long after Return it says nothing about the keyboard, how late what is typed shows, the text that its paragraphs are a part of, and whether Return makes a field one for a password.
    /// `shows`: what the field shows in place of what is typed. `start`: what has the keyboard before each step.
    var shows: String?, start = 2
    /// Return makes a new control right after the one with the keyboard, which goes there. It can take a moment until it is in its place.
    var makes: [String: Any]?, until = 0.0
    private var places: (at: Date, () -> Void)?
    var silent = 0.0, late = 0.0, area: Int?, locks = false
    private var moves: (to: Int, at: Date)?, coming: [(at: Date, to: Int, text: String)] = [], quiet = Date.distantPast
    func settle(_ at: Int) { (focus, moves, coming, quiet) = (at, nil, [], .distantPast) }
    private func show(_ to: Int, _ t: String) { let was = controls[to]?["value"] as? String ?? ""; controls[to]?["value"] = was + t.replacingOccurrences(of: "\r\n", with: "\n") }
    /// What lies at any place, and what is selected in the field.
    var lies = 6, selected = ""
    /// The same for one place alone.
    var liesAt: (Double, Double) -> Int? = { _, _ in nil }
    private func ax(_ a: [String: Any]) -> [String: Any] {
        let e = a["element"] as? Int ?? 0, name = a["name"] as? String ?? ""
        if let m = moves, m.at < Date() { (focus, moves) = (m.to, nil) }
        if let p = places, p.at < Date() { places = nil; p.1() }
        while let c = coming.first, c.at < Date() { coming.removeFirst(); show(c.to, c.text) }
        func node(_ i: Int) -> [String: Any] { controls[i, default: [:]].merging(["id": i]) { x, _ in x } }
        switch a["op"] as? String {
        case "tree": return ["nodes": controls.keys.sorted().map(node), "windows": alsoOpen() ? [1, 7] : [1]]
        case "read":
            reads += 1
            return controls[e] == nil ? [:] : ["node": node(e)]
        case "get" where name == "AXSelectedText": return ["value": selected]
        case "get": return name == "AXFocusedUIElement" ? focus == 0 || quiet > Date() ? [:] : ["element": focus] : name == "AXFocusedWindow" ? front.map { ["element": $0] } ?? [:] : name == "AXMenuBar" ? menuBar.map { ["element": $0] } ?? [:] : name == "AXWindows" ? ["elements": [1]] : name == "AXTopLevelUIElement" ? preset == nil ? [:] : ["element": 1] : name == "AXDefaultButton" ? preset.map { ["element": $0] } ?? [:] : name == "AXParent" ? controls.first { ($0.value["children"] as? [Int])?.contains(e) == true }.map { ["element": $0.key] } ?? [:] : [:]
        case "set": if name == "AXValue" { controls[e]?["value"] = a["value"] } else if name != "AXFocused" { return ["ok": true] } else if takesFocus.contains(e) { focus = e }; return ["ok": true]
        case "do": lock.withLock { said.append("\(a["action"]!) \(e)") }; return ["ok": true]
        case "actions": return ["actions": ["AXPress"]]
        default: return ["element": (a["x"] as? NSNumber).flatMap { x in (a["y"] as? NSNumber).flatMap { liesAt(x.doubleValue, $0.doubleValue) } } ?? lies]
        }
    }
    /// Called when Backstage receives a scroll, with its `dy`.
    var onScroll: ((Int) -> Void)?
    /// The file that cmd+s changes, if saving works.
    var saves: String?
    /// Where a started "Studio" writes its number.
    lazy var studio = path + ".pid"
    var calls: [String] { lock.withLock { said } }

    init() throws {
        Hand.isReal = false // no event leaves a test
        Screen.isAllowed = { false }
        listener = try Wire.listen(path)
        Thread.detachNewThread { [self, listener] in
            while case let fd = accept(listener, nil, nil), fd >= 0 {
                var d = Data(), b = [UInt8](repeating: 0, count: 65536)
                while d.last != 10 { let n = read(fd, &b, b.count); guard n > 0 else { break }; d.append(contentsOf: b[0..<n]) }
                if d.isEmpty { Darwin.close(fd); continue } // only looked whether somebody is here
                let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                Wire.write(fd, try! JSONSerialization.data(withJSONObject: answer(r["command"] as? String ?? "", r["args"] as? [String: Any] ?? [:])) + [10])
                Darwin.close(fd)
            }
        }
    }
    /// Its apps are on no disk, so any name is as good as a place.
    func stage(_ app: String = "", patience: Double, trusted: @escaping () -> Bool = { true }) throws -> Stage { let s = try Stage(installed: app, socket: path, patience: patience, trusted: trusted); s.find = { $0 }; return s }
    /// Starts one that nothing here will end.
    func stand() -> pid_t { _ = answer("open", ["target": "Theirs"]); return last }
    var last: pid_t { lock.withLock { children.last!.processIdentifier } }
    func stop() { shutdown(listener, SHUT_RDWR); Darwin.close(listener); unlink(path); children.forEach { kill($0.processIdentifier, SIGKILL) } }

    private func answer(_ command: String, _ a: [String: Any]) -> [String: Any] {
        lock.withLock { if command != "status", command != "ax" { said.append(([command] + ["target", "key", "text"].compactMap { a[$0] as? String }).joined(separator: " ")) } }
        switch command {
        case "ax": return ["result": ax(a)]
        case "status": return ["result": ["apps": [], "permissions": ["accessibility": allowed, "screenRecording": true]]]
        case "open":
            guard a["target"] as? String != "Nothing" else { return ["error": "no app called \"Nothing\"; give its full path"] }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", stubborn ? "trap '' TERM; while :; do sleep 0.2; done" : "exec sleep 60"]
            try! p.run()
            lock.withLock { children.append(p) }
            return ["result": ["pid": Int(p.processIdentifier), "app": a["target"]!, "windows": []]]
        case "type":
            let t = a["text"] as? String ?? "", isReturn = t.last?.isNewline == true, to = t == "\t" ? tabTo : isReturn ? returnTo : nil, at = focus
            if let to { if slow > 0 { moves = (to, Date() + slow) } else { focus = to } }
            if let shows { show(at, shows) }
            if keeps, to == nil || area != nil, !(isReturn && makes != nil) { if late > 0 { coming.append((Date() + late, area ?? at, t)) } else { show(area ?? at, t) } }
            if isReturn, let makes {
                let i = 200 + controls.count
                (controls[i], focus) = (makes, i)
                places = (Date() + until, { [self] in let up = controls.first { ($0.value["children"] as? [Int])?.contains(at) == true }!.key, all = controls[up]!["children"] as! [Int]; controls[up]!["children"] = all.flatMap { $0 == at ? [at, i] : [$0] } })
            }
            if isReturn, silent > 0 { quiet = Date() + silent }
            if isReturn, locks { controls[at]?["subrole"] = "AXSecureTextField" }
            return ["result": [:]]
        case "key":
            if a["key"] as? String == "cmd+s", let saves { try? "saved \(calls.count)".write(toFile: saves, atomically: true, encoding: .utf8) }
            return ["result": [:]]
        case "close" where holdsOn: return ["result": [:]]
        case "close": kill(pid_t(a["pid"] as! Int), SIGTERM); return ["result": [:]]
        case "scroll":
            onScroll?((a["dy"] as? NSNumber)?.intValue ?? 0)
            return ["result": [:]]
        case "windows":
            let p = (try? String(contentsOfFile: studio, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if hasWindow { return ["result": ["windows": [["pid": lock.withLock { Int(children.last!.processIdentifier) }, "window": 7, "visible": true]]]] }
            return ["result": ["windows": p.map { [["pid": $0, "window": 7, "visible": true, "width": 800, "height": 600]] } ?? []]]
        default: return ["result": [:]]
        }
    }
}

/// A line break or a tab in a text that is typed in an app is a key, and is judged as one.
@MainActor @Suite(.serialized) struct KeysInAppsTests {
    /// A window with a page in it, as apps built with Electron have it, or one that names the button for Return itself.
    private func shop(_ b: PretendBackstage, _ stage: Stage, isTheirs: Bool, preset: Int? = nil) async throws -> AppSurface {
        func button(_ s: String) -> [String: Any] { ["role": "AXButton", "title": s, "enabled": true, "frame": [120, 400, 100, 20]] }
        func field(_ s: String, _ role: String = "AXTextField", _ sub: String = "") -> [String: Any] { ["role": role, "subrole": sub, "description": s, "value": "", "frame": [120, 90, 200, 20]] }
        b.controls = [1: ["role": "AXWindow", "title": "Shop", "frame": [100, 50, 800, 600], "children": [2]], 2: ["role": "AXWebArea", "title": "Shop", "children": [10, 20, 30, 40, 50, 60]],
                      10: ["role": "AXGroup", "children": [11, 12, 13, 14, 15, 16]], 11: field("Coupon"), 12: button("Apply"), 13: button("Place order"), 14: button("OK"), 15: field("Notes", "AXTextArea"), 16: field("Password", "AXTextField", "AXSecureTextField"),
                      // Everyday ones: a search with a button of the chat after it, one that names itself a search, a box to jump somewhere, a title, and an address.
                      20: ["role": "AXGroup", "subrole": "AXLandmarkBanner", "children": [21, 22]], 21: field("Search"), 22: button("Send a gift"),
                      30: ["role": "AXGroup", "subrole": "AXLandmarkSearch", "children": [31, 32]], 31: field("What do you want to play?"), 32: button("Delete history"),
                      40: ["role": "AXGroup", "subrole": "AXApplicationDialog", "children": [41, 42]], 41: field("Go to file"), 42: button("Close"),
                      50: ["role": "AXGroup", "subrole": "AXLandmarkMain", "children": [51, 52, 53, 54, 55, 56]], 51: field("Title"), 52: button("Share"), 53: button("Star"), 54: button("Comments"), 55: button("Delete page"), 56: field("Address"),
                      60: ["role": "AXGroup", "subrole": "AXLandmarkForm", "children": [61, 62, 63, 64, 65, 66]], 61: field("Project name"), 62: button("Copy"), 63: button("Help"), 64: button("More"), 65: button("Delete project"), 66: ["role": "AXCheckBox", "title": "I am sure", "value": 0, "frame": [120, 120, 60, 20]]]
        (b.takesFocus, b.focus, b.hasWindow, b.front, b.preset) = (Set(b.controls.keys).subtracting([1, 2, 16]), 2, true, 1, preset)
        if isTheirs { let p = b.stand(); return AppSurface(theirs: p, path: "Shop", pass: Pass(), eyes: BackstageEyes(stage, p), hand: nil, reach: stage) }
        return try await Task.detached { try AppSurface(stage: stage, target: "Shop") }.value
    }
    /// What became of a step, and what the app got.
    private func steps(_ list: [(kind: String, text: String, at: String)], isTheirs: Bool, preset: Int? = nil, harmless: Bool = false, then: (PretendBackstage) -> Void = { _ in }, _ change: (PretendBackstage) -> Void = { _ in }) async throws -> [(r: Session.Result, keys: [String])] {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: isTheirs, preset: preset)
        change(b)
        let s = Session(askedByUser: isTheirs, opener: { _ in w }, ask: { _, _ in false }, login: { _, _, _ in true })
        let t = try await s.open("Shop").text
        var all: [(Session.Result, [String])] = []
        for a in list {
            // Every step from the same start. "@Name" is what has the keyboard already, for what the window doesn't list.
            let name = a.at.hasPrefix("@") ? String(a.at.dropFirst()) : nil, start = name.flatMap { n in b.controls.first { $0.value["description"] as? String == n }?.key }
            b.settle(start ?? b.start)
            let i = name == nil ? Int(try #require(Words.matches(#"\[(\d+) [a-z]+ ""# + NSRegularExpression.escapedPattern(for: a.at) + "\"", t).first, "no \(a.at) in \(t)")[1])! : nil, before = b.calls.count
            all.append((try await s.act([Action(["do": a.kind, "text": a.text, "id": i as Any, "harmless": harmless])]), b.calls.dropFirst(before).filter { $0.hasPrefix("type") || $0.hasPrefix("key") }))
        }
        then(b)
        await s.close()
        return all
    }
    /// What a field for a password or a card holds stays with them, also in a row of a list and in a dialog.
    @Test(arguments: [false, true]) func whatIsHiddenStaysHidden(isTheirs: Bool) async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: isTheirs)
        func field(_ s: String, _ v: String, _ sub: String = "") -> [String: Any] { ["role": "AXTextField", "subrole": sub, "title": s, "value": v, "frame": [120, 90, 200, 20]] }
        b.controls = [1: ["role": "AXWindow", "title": "Shop", "frame": [100, 50, 800, 600], "children": [10, 11, 12, 13, 20, 30]], 10: field("Card number", "4111"), 11: field("Word", "4222", "AXSecureTextField"), 12: field("Town", "Lisbon"), 13: field("New card number", ""),
                      20: ["role": "AXRow", "frame": [120, 200, 200, 20], "children": [21, 22]], 21: field("CVV", "4333"), 22: ["role": "AXStaticText", "value": "Ada"],
                      30: ["role": "AXSheet", "frame": [300, 80, 300, 150], "children": [31, 32]], 31: field("IBAN", "4444"), 32: ["role": "AXButton", "title": "Save", "enabled": true, "frame": [500, 180, 60, 20]]]
        let t = try await w.view().lines.joined(separator: "\n"), save = Action(["do": "click", "id": Int(try #require(Words.matches(#"\[(\d+) button "Save""#, t).first, "\(t)")[1])!])
        let around = try await w.about(save)?.around ?? "", row = try await w.row(save)
        #expect(!["4111", "4222", "4333", "4444"].contains { (t + around + row).contains($0) }, "\(t) \(around) \(row)")
        #expect(t.contains("\"Card number\" = \"•••\"") && t.contains("\"Word\" = \"•••\"") && t.contains("\"New card number\" = \"\"") && t.contains("\"Town\" = \"Lisbon\"") && t.contains("Ada"), "\(t)")
        #expect(around.contains("•••"), "\(around)")
        await w.close()
    }
    @Test(arguments: [false, true]) func aLineBreakIsReturn(isTheirs: Bool) async throws {
        // On the button itself, whatever button the window names for Return, and in a field of the same form or right before such a button.
        for preset in [nil, 14] {
            let list = [("type", "\n", "Place order"), ("type", " ", "Place order"), ("key", "return", "Place order"), ("type", "\n", "Delete project"), ("type", "x\n", "Delete project"), ("type", "\r\n", "Place order")]
            for (a, r) in zip(list, try await steps(list, isTheirs: isTheirs, preset: preset)) { #expect(r.r.failed && r.r.text.contains("the user has to agree first") && r.keys.isEmpty, "\(a) \(String(describing: preset)): \(r)") }
        }
        let list = [("type", "SAVE10\n", "Coupon"), ("key", "return", "Coupon"), ("type", "atlas\n", "Project name"), ("key", "return", "Project name"), ("type", "\n", "I am sure"), ("type", "a\nb", "Coupon")]
        for (a, r) in zip(list, try await steps(list, isTheirs: isTheirs)) { #expect(r.r.failed && r.r.text.contains("the user has to agree first") && r.keys.isEmpty, "\(a): \(r)") }
    }
    /// What nobody needs to be asked about.
    @Test(arguments: [false, true]) func everydayReturnStaysQuiet(isTheirs: Bool) async throws {
        let list = [("type", "otters\n", "Search"), ("key", "return", "Search"), ("type", "jazz\n", "What do you want to play?"), ("key", "return", "What do you want to play?"), ("type", "main.swift\n", "Go to file"), ("key", "return", "Go to file"),
                    ("type", "Trip\n", "Title"), ("key", "return", "Title"), ("type", "example.com\n", "Address"), ("key", "return", "Address"), ("type", "\n", "OK"), ("type", "\n", "Star"), ("type", "one\ntwo\n", "Notes"), ("set", "SAVE10\n", "Coupon"), ("type", "SAVE10", "Coupon")]
        for (a, r) in zip(list, try await steps(list, isTheirs: isTheirs) { $0.keeps = true }) { #expect(!r.r.failed, "\(a): \(r)"); #expect(a.0 == "set" || !r.keys.isEmpty) }
    }
    /// Without a page in it a window says itself which button Return presses, such as one with a list of files where a name is changed.
    @Test(arguments: [false, true]) func aNativeWindowKnowsItsButton(isTheirs: Bool) async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: isTheirs)
        b.controls[2]!["role"] = "AXGroup"
        let s = Session(askedByUser: isTheirs, opener: { _ in w }, ask: { _, _ in false }, login: { _, _, _ in true }), t = try await s.open("Files").text
        let i = Int(try #require(Words.matches(#"\[(\d+) field "Coupon""#, t).first)[1])!
        #expect(try await !s.act([Action(["do": "type", "text": "b.txt\n", "id": i])]).failed)
        await s.close()
    }
    /// After a tab or Return the keyboard may be somewhere else, and an app can take its time to say so.
    @Test(arguments: [0, 0.25]) func whatFollowsStaysInTheField(slow: Double) async throws {
        let list = [("set", "x\t\n", "Notes"), ("set", "x\tsecret", "Notes"), ("type", "x\nsecret", "Notes"), ("type", "x\nsecret", "Title"), ("type", "x\n\n", "Title")]
        for (a, r) in zip(list, try await steps(list, isTheirs: true) { ($0.tabTo, $0.returnTo, $0.slow) = (16, 16, slow) }) {
            #expect(r.r.failed && r.r.text.contains("moves on to something else") && r.keys == ["type x", a.0 == "set" ? "type \t" : "type \n"], "\(a): \(r)")
        }
        guard slow == 0 else { return }
        for r in try await steps(["x\t\n", "x\tsecret", "\t"].map { ("type", $0, "Coupon") }, isTheirs: true) { #expect(r.r.failed && r.r.text.contains("a tab moves on") && r.keys.isEmpty, "\(r)") }
        // A document keeps both. Only the first of each is waited for, and the rest goes in one piece.
        let letter = "Hi,\nsee you.\nAda\n", table = "a\tb\nc\td\n", r = try await steps([("type", letter, "Notes"), ("set", letter + table, "Notes")], isTheirs: true) { $0.keeps = true }
        #expect(!r[0].r.failed && r[0].keys == ["type Hi,", "type \n", "type see you.\nAda\n"], "\(r[0])")
        #expect(!r[1].r.failed && r[1].keys == ["type a", "type \t", "type b", "type \n", "type c\td\n"], "\(r[1])")
    }
    /// A letter stays whole, also in an app that says nothing for a moment, shows what is typed late, or has the keyboard on one paragraph of the text.
    @Test func aLetterStaysWhole() async throws {
        let letter = "Dear Ada,\nsee you at two.\nZoë\n", apps: [(String, (PretendBackstage) -> Void)] = [
            ("silent for a moment", { $0.silent = 0.05 }), ("silent for longer", { $0.silent = 0.3 }), ("late", { $0.late = 0.9 }), ("later", { $0.late = 1.2 }),
            ("paragraphs", { b in b.controls[15]!["children"] = [17, 18]; for i in [17, 18] { b.controls[i] = ["role": "AXGroup"] }; (b.takesFocus, b.start, b.area, b.returnTo) = ([], 17, 15, 18) }),
        ]
        for (name, app) in apps {
            var shown = ""
            let r = try await steps([("type", letter, "Notes")], isTheirs: true, then: { shown = $0.controls[15]?["value"] as? String ?? "" }) { $0.keeps = true; app($0) }[0]
            #expect(!r.r.failed && !["changed the text", "moves on"].contains(where: r.r.text.contains), "\(name): \(r)")
            #expect(r.keys.map { $0.dropFirst(5) }.joined() == letter && letter.hasPrefix(shown.isEmpty ? "?" : shown), "\(name): \(shown.debugDescription)")
        }
        // Both ways to write a line break are the same one.
        let lines = try await steps([("type", "Dear Ada,\r\nsee you at two.\r\nZoë", "Notes")], isTheirs: true) { $0.keeps = true }[0]
        #expect(!lines.r.failed && !lines.r.text.contains("typed, but"), "\(lines)")
        // Said as it is: nothing about the keyboard any more, and only a part of the text so far.
        let gone = try await steps([("type", letter, "Notes")], isTheirs: true) { $0.silent = 60 }[0]
        #expect(gone.r.text.contains("doesn't say any more where the keyboard is") && gone.keys == ["type Dear Ada,", "type \n"], "\(gone)")
        let part = try await steps([("type", "Dear Ada, see you", "Notes")], isTheirs: true) { b in b.controls[15]!["value"] = "PS"; b.shows = "Dear A" }[0]
        #expect(part.r.text.contains("only the beginning of it shows so far: \"Dear A\"") && part.r.text.contains("look before you type any of it again"), "\(part)")
        let other = try await steps([("type", "teh cat", "Notes")], isTheirs: true) { $0.shows = "the cat" }[0]
        #expect(other.r.text.contains("the app changed the text"), "\(other)")
        // A button in the text, and the text around a field with one line, are something else.
        for (role, start) in [("AXButton", 17), ("AXTextField", 18)] {
            let r = try await steps([("type", "x\nsecret", "@Caption")], isTheirs: true) { b in
                (b.controls[2]!["children"], b.controls[15]!["children"]) = ([10], [17, 18])
                for i in [17, 18] { b.controls[i] = i == start ? ["role": "AXTextField", "description": "Caption", "value": ""] : ["role": "AXGroup"] }
                if role == "AXButton" { (b.controls[17], b.controls[18]) = (["role": "AXGroup", "description": "Caption"], ["role": role, "title": "Send"]) }
                (b.returnTo, b.area) = (role == "AXButton" ? 18 : 17, 15)
            }[0]
            #expect(r.r.text.contains("moves on to something else") && r.keys == ["type x", "type \n"], "\(role): \(r)")
        }
        // One that has become a field for a password gets nothing more.
        for (a, r) in zip(["Title", "Notes"], try await steps([("type", "x\nsecret", "Title"), ("type", "x\nsecret", "Notes")], isTheirs: true) { $0.locks = true }) {
            #expect(r.r.text.contains("off limits") && r.keys == ["type x", "type \n"], "\(a): \(r)")
        }
    }
    /// In some editors each paragraph is a text of its own, and Return makes the next one.
    @Test func paragraphsOfTheirOwn() async throws {
        let letter = "Dear Ada,\nsee you at two.\n\nZoë", old: [String: Any] = ["role": "AXTextArea", "value": "An older one"], new: [String: Any] = ["role": "AXTextArea", "value": ""]
        func page(_ b: PretendBackstage, _ makes: [String: Any]) { b.controls[2]!["children"] = [10]; b.controls[10]!["children"] = [15, 17]; b.controls[17] = ["role": "AXGroup", "children": [18]]; b.controls[18] = old; (b.keeps, b.makes) = (true, makes) }
        for (n, until) in [0, 0.1].enumerated() {
            var shown: [String] = []
            let r = try await steps([("type", letter, "Notes")], isTheirs: n == 0, then: { b in shown = (b.controls[10]!["children"] as! [Int]).map { b.controls[$0]!["value"] as? String ?? "?" } }) { page($0, new); $0.until = until }[0]
            #expect(!r.r.failed && !r.r.text.contains("typed, but") && r.keys.map { $0.dropFirst(5) }.joined() == letter, "\(r)")
            #expect(shown == ["Dear Ada,", "see you at two.", "", "Zoë", "?"], "\(shown)")
        }
        // Anything else that is new there isn't the next paragraph, and neither is a text that was there before, empty or not, beside it or not.
        let others: [[String: Any]] = [["role": "AXTextField", "value": ""], ["role": "AXButton", "title": "Send"], ["role": "AXTextArea", "description": "Write a comment", "value": ""], ["role": "AXTextField", "subrole": "AXSecureTextField", "value": ""]]
        for o in others { let r = try await steps([("type", letter, "Notes")], isTheirs: true) { page($0, o) }[0]; #expect(r.r.text.contains("moves on to something else") && r.keys == ["type Dear Ada,", "type \n"], "\(o): \(r)") }
        for (text, isBeside) in [("", true), ("Private", true), ("", false)] {
            let r = try await steps([("type", letter, "Notes")], isTheirs: true) { b in
                page(b, new)
                (b.makes, b.returnTo, b.controls[18]) = (nil, 18, ["role": "AXTextArea", "description": "Private note", "value": text])
                if !isBeside { b.controls[2]!["children"] = [10, 17]; b.controls[10]!["children"] = [15, 11] }
            }[0]
            #expect(r.r.text.contains("moves on to something else") && r.keys == ["type Dear Ada,", "type \n"], "\(text) \(isBeside): \(r)")
        }
    }
    /// What Return in a field may press, on a page of an app.
    private enum Part { case field(String, String = "AXTextField"), button(String), box(String, String, [Part]) }
    private func put(_ all: [Part], on b: PretendBackstage) {
        func add(_ p: Part) -> Int {
            let i = 100 + b.controls.count
            b.controls[i] = [:]
            switch p {
            case .field(let s, let role): b.controls[i] = ["role": role, "description": s, "value": "", "frame": [120, 90, 200, 20]]
            case .button(let s): b.controls[i] = ["role": "AXButton", "title": s, "enabled": true, "frame": [120, 400, 100, 20]]
            case .box(let role, let sub, let inner): let c = inner.map(add); b.controls[i] = ["role": role, "subrole": sub, "children": c]
            }
            return i
        }
        // Nothing of the page before is left to be taken for this one.
        b.controls = b.controls.filter { $0.key < 3 }
        b.controls[2]!["children"] = all.map(add)
        b.takesFocus = Set(b.controls.keys)
    }
    private func row(_ all: [Part]) -> Part { .box("AXGroup", "", all) }
    private func list(_ role: String, _ all: [Part]) -> Part { .box(role, "", all) }
    private func form(_ all: [Part]) -> Part { .box("AXGroup", "AXLandmarkForm", all) }
    private func dialog(_ all: [Part]) -> Part { .box("AXGroup", "AXApplicationDialog", all) }
    private static func row(_ all: Part...) -> Part { .box("AXRow", "", all.map { .box("AXGroup", "", [$0]) }) }
    private static func item(_ all: Part...) -> Part { .box("AXGroup", "", all) }
    private static func form(_ all: Part...) -> Part { .box("AXGroup", "AXLandmarkForm", all) }
    private static func dialog(_ all: Part...) -> Part { .box("AXGroup", "AXApplicationDialog", all) }
    private static func list(_ all: Part...) -> Part { .box("AXList", "", all) }
    private static func table(_ all: Part...) -> Part { .box("AXTable", "", all) }
    private static func deep(_ n: Int, _ p: Part) -> Part { (0..<n).reduce(p) { p, _ in .box("AXGroup", "", [p]) } }
    private static let order = Part.button("Place order"), text = Part.box("AXStaticText", "", [])
    /// To-do lists, logins, settings and searches, in forms and dialogs.
    private static let quiet: [(String, [Part])] = [
        ("Add a task", [form(.field("Add a task"), .button("Add task"), list(row(.button("Buy milk"), .button("Delete")), row(.button("Pay rent"), .button("Delete"))))]),
        ("Add a task", [dialog(.field("Add a task"), list(row(.button("Buy milk"), .button("Delete")), row(.button("Pay rent"), .button("Delete"))))]),
        ("Add a task", [dialog(.field("Add a task"), table(row(text, .button("Delete"))))]), ("Add an item", [dialog(form(.field("Add an item"), .button("Add"), .button("Cancel")), list(row(.button("Buy milk"))), .button("Delete checklist"))]),
        ("@Name", [dialog(table(row(.field("Name")), row(text, .button("Delete")), row(text, .button("Delete"))))]),
        ("Email", [form(.field("Email"), .button("Continue"), list(row(.button("Forgot password?")), row(.button("Sign in with a passkey"))))]), ("User name", [dialog(form(.field("User name"), .button("Show password"), .button("Sign in")), .button("Create account"), .button("Close"))]),
        ("Display name", [dialog(list(row(.button("Account")), row(.button("Billing")), row(.button("Delete account"))), .field("Display name"), .button("Save changes"))]), ("List name", [dialog(form(.field("List name"), .button("Save changes")), .button("Delete list"))]),
        ("Search", [dialog(form(.field("Search"), .button("Clear")), list(row(.button("Delete history"))))]),
        ("@Title", [deep(60, form(.field("Title"), .button("Next")))]),
        // A form with a button of its own has nothing to do with those around it, and neither has what is beside one person in a list.
        ("Coupon", [dialog(form(.field("Coupon"), .button("Apply")), .button("Send"))]), ("List name", [dialog(form(.field("List name"), .button("Rename"), .button("Cancel")), .button("Delete list"))]), ("User name", [dialog(form(.field("User name"), .button("Log in")), .button("Subscribe"))]),
        ("Group name", [dialog(.field("Group name"), list(row(text, .button("Email Bob"))), .button("Close"))]), ("Group name", [dialog(.field("Group name"), list(row(text, .button("Email Bob")), row(text, .button("Email Ann"))))]),
        ("Display name", [form(.field("Display name"), .button("Save changes"), .button("Delete account"))]), ("Display name", [dialog(.field("Display name"), .button("Save changes"), .button("Close account"), .button("Deactivate account"))]),
        ("@Name", [dialog(table(row(text, .button("Delete")), row(.field("Name")), row(text, .button("Delete"))))]),
    ]
    private static let risky: [(String, String, [Part])] = [
        // What is added or saved on the side isn't what the form is for.
        ("Address", "Place order", [form(.field("Address"), .button("Add promo code"), .button("Add a gift note"), order)]), ("Title", "Send", [form(.field("Title"), .button("Save draft"), .button("Send"))]), ("Title", "Publish", [dialog(.field("Title"), .button("Add image"), .button("Publish"))]),
        // Forms that are laid out as lists and tables, whose columns have the same buttons once more.
        ("Coupon", "Place order", [form(.field("Coupon"), list(row(order), row(.button("Cancel"))))]), ("Coupon", "Place order", [form(.field("Coupon"), .button("Help"), list(order))]), ("Coupon", "Place order", [form(.field("Coupon"), table(row(text, order), .box("AXColumn", "", [order])))]),
        ("@Street", "Place order", [form(table(row(.field("Street")), row(.button("Cancel"), order)))]), ("@Reason", "Delete project", [dialog(list(row(.field("Reason")), row(.button("Delete project"))))]),
        // A form that has only something harmless of its own.
        ("Reason", "Delete project", [dialog(form(.field("Reason"), .button("Help"), .button("Cancel")), .button("Delete project"))]),
        ("@Coupon", "Place order", [form(deep(60, .field("Coupon")), order)]),
        // The same button in several rows doesn't hide the one for the form, and doesn't hide itself in the list that the field is in.
        ("Street", "Place order", [form(list(item(.field("Street")), item(.field("City"), .button("Clear")), item(.field("Zip"), .button("Clear")), item(order)))]), ("Title", "Send", [form(list(item(.field("Title")), item(.button("Help")), item(.button("Help")), item(.button("Send"))))]),
        ("Reason", "Delete project", [dialog(list(item(.field("Reason")), item(.button("Help")), item(.button("Help")), item(.button("Delete project"))))]), ("Coupon", "Place order", [form(list(item(.field("Coupon")), item(order), item(order)))]),
        ("@Street", "Place order", [form(table(row(.field("Street")), row(.field("City"), .button("Clear")), row(.field("Zip"), .button("Clear")), row(order)))]), ("@Coupon", "Place order", [form(table(row(.field("Coupon")), row(order), row(order)))]), ("@Text", "Send", [form(table(row(.field("Text")), row(.button("Send")), row(.button("Send"))))]),
        ("Coupon", "Place order", [form(.field("Coupon"), list(row(.button("Clear")), row(.button("Clear")), row(order)))]), ("Coupon", "Place order", [form(.field("Coupon"), list(row(.button("")), row(.button(""), order)))]), ("Coupon", "Place order", [form(.field("Coupon"), .button("Add a gift note"), list(row(order)))]),
        // Money can be sent as well as a mail, and a half of a mail.
        ("To", "Send", [dialog(.field("To"), .field("Amount"), .button("Send"))]), ("To", "Send ($500)", [dialog(.field("To"), .button("Send ($500)"))]), ("To", "Send", [dialog(.field("To"), .field("Subject"), .field("Text", "AXTextArea"), .button("Send"))]), ("Subject", "Send", [form(.field("Your name"), .field("Subject"), .field("Message", "AXTextArea"), .button("Send"))]),
    ]
    /// The names of these fields look like a message. What Return may press there is said every time, to the model and to the user.
    @Test(arguments: [false, true]) func theButtonIsAlwaysNamed(isTheirs: Bool) async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: isTheirs)
        var said: [String] = []
        let s = Session(askedByUser: isTheirs, opener: { _ in w }, ask: { _, d in said.append(d); return false }, login: { _, _, _ in true })
        _ = try await s.open("Shop")
        for field in ["Postal code", "Order comments", "Gift message", "Reply", "Coupon"] {
            for button in ["Place order", "Pay now", "Buy now", "Delete post"] {
                put([Self.form(.field(field), .button(button))], on: b)
                let i = Int(try #require(Words.matches(#"\[(\d+) field ""# + field, try await s.look().text).first)[1])!
                for a in [Action(["do": "type", "text": "10115\n", "id": i, "harmless": true]), Action(["do": "key", "text": "return", "id": i, "harmless": true])] {
                    let r = try await s.act([a])
                    #expect(r.failed && r.text.contains("Return may press \"\(button)\"") && r.text.contains("the user has to agree first"), "\(field) \(a.kind): \(r)")
                    said = []
                    _ = try await s.askUser("Use it?", id: nil, action: a)
                    #expect(said.count == 1 && said[0].contains(a.kind == "type" ? "into “\(field)” in Shop, where Return may press “\(button)”" : "that may press “\(button)”"), "\(field) \(button) \(a.kind): \(said)")
                }
            }
        }
        await s.close()
    }
    /// A table with a thousand rows isn't read to its end each time.
    @Test func aLongTableIsNotReadWhole() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: true), rows = (0..<1000).map { _ in Self.row(.button("Open")) }
        for (page, button) in [([form([.field("Name"), .box("AXTable", "", rows), .button("Help")])], nil), ([form([.field("Name"), .box("AXTable", "", rows)]), Self.order], nil), ([dialog([form([.box("AXTable", "", [Self.row(.field("Name"))] + rows)]), Self.order])], nil), ([form([Self.order, .field("Name"), .box("AXTable", "", rows)])], "Place order")] {
            put(page, on: b)
            b.focus = try #require(b.controls.first { $0.value["description"] as? String == "Name" }).key
            let before = b.reads, c = try await w.about(Action(["do": "key", "text": "return"]))
            #expect(b.reads - before < 450 && c?.name == "Name" && c?.submits == button, "\(b.reads - before): \(String(describing: c))")
        }
        // Wherever in a long to-do list that ends, no task is taken for what the form is for.
        for n in 0..<6 {
            put([dialog([.field("Name")] + Array(repeating: Self.text, count: n) + [.box("AXList", "", (0..<80).map { _ in Self.row(.button("Buy milk \(UUID().uuidString.prefix(4))"), .button("Delete")) })])], on: b)
            b.focus = try #require(b.controls.first { $0.value["description"] as? String == "Name" }).key
            #expect(try await w.about(Action(["do": "key", "text": "return"]))?.submits == nil, "\(n)")
        }
    }
    /// Said with one reason where that is the only one, and without a name where nothing is known.
    @Test func whyReturnAsks() async throws {
        let reply = try await steps([("type", "Yes\n", "Reply"), ("key", "return", "Reply")], isTheirs: true, harmless: true) { self.put([.field("Reply"), .button("Delete")], on: $0) }
        #expect(reply[0].r.text.contains("\"Reply\" sends or publishes something") && reply[0].r.text.contains(", and Return may press \"Delete\", so") && reply[1].r.text.contains("Return may press \"Delete\", and that deletes something"), "\(reply)")
        for r in try await steps([("type", "x\n", "@Coupon"), ("key", "return", "@Coupon")], isTheirs: false, harmless: true, { self.put([Self.deep(120, .field("Coupon")), Self.order], on: $0) }) { #expect(r.r.text.contains("Return may press a button that isn't known here, and that may be hard to undo") && r.keys.isEmpty, "\(r)") }
    }
    /// In an app as well: the same name opens the box and later posts what was written there, also as a link, from a menu, and with Return where the window says that this is its button.
    @Test(arguments: [false, true]) func aCommentIsPostedOnlyWithAYes(isTheirs: Bool) async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: isTheirs), quiet = ["Comments", "Comments (12)", "12 comments"]
        put([.field("Your thoughts")] + (quiet + ["Comment", "Comment", "Add comment"]).map { .button($0) }, on: b)
        let all = b.controls.filter { ["Comment", "Add comment"].contains($0.value["title"] as? String) }.keys.sorted(), last = try #require(b.controls.first { $0.value["title"] as? String == "12 comments" }).key
        for i in [all[1], last] { b.controls[i]!["role"] = "AXLink" }
        let s = Session(askedByUser: isTheirs, opener: { _ in w }, ask: { _, _ in true }, login: { _, _, _ in true }), t = try await s.open("Shop").text
        func at(_ name: String, _ role: String = "[a-z]+") throws -> Int { Int(try #require(Words.matches(#"\[(\d+) "# + role + " \"" + NSRegularExpression.escapedPattern(for: name) + "\"", t).first, "no \(name) in \(t)")[1])! }
        func act(_ d: [String: Any], harmless: Bool = false) async throws -> Session.Result { try await s.act([Action(d.merging(["harmless": harmless]) { x, _ in x })]) }
        // Looking at what others wrote never asks.
        func read() async throws {
            for n in quiet { let r = try await act(["do": "click", "id": at(n)]); #expect(!r.failed, "\(n): \(r.text)") }
            #expect(try await !act(["do": "menu", "text": "View > Comments"]).text.contains("NOT DONE"))
        }
        let field = try at("Your thoughts"), pick: [String: Any] = ["do": "menu", "text": "Message > Comment"], key: [String: Any] = ["do": "key", "id": field, "text": "return"]
        let clicks: [[String: Any]] = [["do": "click", "id": try at("Comment", "button")], ["do": "click", "id": try at("Comment", "link")], ["do": "click", "id": try at("Add comment")]]
        func pressed() -> [Int] { all.filter { b.calls.contains("AXPress \($0)") } }
        try await read()
        for d in clicks + [pick] { #expect(try await act(d).text.contains("repeat the action with \"harmless\": true") && pressed() == [], "\(d)") }
        for d in clicks { #expect(try await !act(d, harmless: true).failed, "opens the box: \(d)") }
        #expect(try await !act(pick, harmless: true).text.contains("NOT DONE") && pressed() == all)
        #expect(try await !act(["do": "set", "id": field, "text": "Lovely"]).failed)
        try await read()
        b.preset = all[0]
        #expect(try await !act(["do": "click", "id": field]).failed, "a click into the field asks nothing")
        for d in clicks + [pick, key] {
            let count = b.calls.filter { $0.hasPrefix("AXPress") || $0.hasPrefix("key") }.count, r = try await act(d, harmless: true)
            #expect(r.failed && r.text.contains("sends or publishes something, so the user has to agree first") && b.calls.filter { $0.hasPrefix("AXPress") || $0.hasPrefix("key") }.count == count, "\(d): \(r.text)")
        }
        // Their own app is only worked in with their screen around it, which isn't here.
        if !isTheirs {
            #expect(try await s.askUser("Post it?", id: nil, action: Action(key)).yes == true)
            #expect(try await !act(key).failed && b.calls.last == "key return")
        }
        await s.close()
    }
    @Test func everydayFormsStayQuiet() async throws {
        let rows = [row([.button("Buy milk"), .button("Delete")]), row([.button("Pay rent"), .button("Delete")])]
        let pages: [(String, [Part])] = [
            ("Add a task", [.field("Add a task"), .button("Add"), list("AXList", rows)]), ("Add a task", [.field("Add a task"), list("AXList", rows)]), ("Add a task", [.field("Add a task"), .button("Add")] + rows),
            ("Add a task", [form([.field("Add a task"), .button("Add"), list("AXList", rows)])]), ("Add a task", [dialog([.field("Add a task"), list("AXTable", rows)])]), ("Add a task", [.field("Add a task"), list("AXOutline", rows)]),
            ("List name", [.field("List name"), .button("Save"), .button("Delete list")]), ("List name", [form([.button("Delete list"), .field("List name"), .button("Save changes")])]), ("Project name", [dialog([.field("Project name"), .button("Create project"), .button("Delete project")])]),
            // A name that is changed in one row of a list.
            ("@Name", [list("AXList", [row([.field("Name")]), row([.button("Delete")])])]), ("@Name", [list("AXTable", [list("AXRow", [.field("Name"), .button("OK"), .button("Delete")]), list("AXRow", [.button("Delete")])])]),
            // Searches, by their name or by what they are in.
            ("بحث", [form([.field("بحث"), .button("إرسال")])]), ("Pesquisar", [form([.field("Pesquisar"), .button("Enviar")])]), ("Suche", [.field("Suche"), .button("Senden")]), ("搜索", [.field("搜索"), .button("删除")]),
            ("What do you want to read?", [.box("AXGroup", "AXLandmarkSearch", [form([.field("What do you want to read?"), .button("Delete history")])])]),
            ("Neue Aufgabe", [.field("Neue Aufgabe"), .button("Hinzufügen"), .button("Löschen")]), ("Nova tarefa", [.field("Nova tarefa"), .button("Adicionar"), .button("Excluir")]), ("مهمة جديدة", [.field("مهمة جديدة"), .button("إضافة"), .button("حذف")]),
        ]
        for (n, (field, page)) in (pages + Self.quiet).enumerated() {
            for (a, r) in zip(["type", "key"], try await steps([("type", "Eggs\n", field), ("key", "return", field)], isTheirs: n % 2 == 0) { $0.keeps = true; self.put(page, on: $0) }) { #expect(!r.r.failed && !r.keys.isEmpty, "\(n) \(field) \(a): \(r)") }
        }
    }
    @Test func riskyFormsAsk() async throws {
        let order = Part.button("Place order")
        let pages: [(String, String, [Part])] = [
            // The strictest one is named.
            ("Coupon", "Place order", [form([.field("Coupon"), .button("Submit"), order])]), ("Coupon", "Submit", [.field("Coupon"), .button("Submit")]),
            ("Quantity", "Place order", [.field("Quantity", "AXIncrementor"), order]), ("@Day", "Place order", [.field("Day", "AXDateField"), order]), ("@Day", "Place order", [.field("Day", "AXDateTimeArea"), order]), ("@Time", "Place order", [.field("Time", "AXTimeField"), order]),
            // A named part of a form or dialog isn't the whole of it, and a dialog can have its buttons outside of the form.
            ("Coupon", "Place order", [form([.box("AXGroup", "AXLandmarkRegion", [.field("Coupon")]), .button("Help"), .button("More"), .button("Terms"), order])]), ("Coupon", "Place order", [dialog([.box("AXGroup", "AXLandmarkRegion", [.field("Coupon")]), order])]),
            ("Reason", "Delete project", [dialog([form([.field("Reason")]), .button("Delete project")])]), ("Street", "Place order", [form([list("AXList", [row([.field("Street")]), row([order])])])]), ("Coupon", "Place order", [form([order, .field("Coupon")])]),
            // It does more than to take what is in the field.
            ("Address", "Save and pay", [.field("Address"), .button("Save and pay"), .button("Pay now")]),
            ("Gutschein", "Jetzt kaufen", [.field("Gutschein"), .button("Jetzt kaufen")]), ("Nom", "Supprimer", [.field("Nom"), .button("Supprimer")]), ("Titre", "Envoyer", [.field("Titre"), .button("Envoyer")]), ("Nombre", "Eliminar", [.field("Nombre"), .button("Eliminar")]),
        ]
        for (n, (field, button, page)) in (pages + Self.risky).enumerated() {
            for (a, r) in zip(["type", "key", "shift", "cmd"], try await steps([("type", "2\n", field), ("key", "return", field), ("key", "shift+return", field), ("key", "cmd+return", field)], isTheirs: n % 2 == 0, harmless: true) { self.put(page, on: $0) }) {
                #expect(r.r.failed && r.r.text.contains("Return may press \"\(button)\", and that ") && r.r.text.contains("the user has to agree first") && r.keys.isEmpty, "\(n) \(field) \(a): \(r)")
            }
        }
        // On the button itself as well.
        for r in try await steps(["return", "shift+return", "cmd+return"].map { ("key", $0, "Place order") }, isTheirs: false, harmless: true) { #expect(r.r.failed && r.r.text.contains("the user has to agree first") && r.keys.isEmpty, "\(r)") }
    }
    /// The question says that it isn't sure, and the yes is good for that one step.
    @Test func aGuessIsAskedAboutAsOne() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: false)
        var said: [String] = [], answer = false
        let s = Session(askedByUser: false, opener: { _ in w }, ask: { _, d in said.append(d); return answer }, login: { _, _, _ in true }), t = try await s.open("Shop").text
        let i = Int(try #require(Words.matches(#"\[(\d+) field "Coupon""#, t).first)[1])!, key = Action(["do": "key", "text": "return", "id": i]), type = Action(["do": "type", "text": "SAVE10\n", "id": i])
        for (a, words) in [(key, "presses “return” in Shop, and that may press “Place order”"), (type, "into “Coupon” in Shop, where Return may press “Place order”")] {
            #expect(try await s.askUser("Use the coupon?", id: nil, action: a).yes == false)
            #expect(said.last?.contains(words) == true, "\(said)")
        }
        #expect(try await s.askUser("Use the coupon?", id: i).yes == false && said.last == "in “Coupon” on Shop, where Return may press “Place order”", "\(said)")
        answer = true
        #expect(try await s.askUser("Use the coupon?", id: nil, action: key).yes == true)
        #expect(try await !s.act([key]).failed && b.calls.last == "key return")
        #expect(try await s.act([key]).failed)
        // In a field for a message it sends as well.
        answer = false
        put([.field("Reply"), .button("Delete")], on: b)
        let reply = Int(try #require(Words.matches(#"\[(\d+) field "Reply""#, try await s.look().text).first)[1])!
        #expect(try await s.askUser("Send it?", id: nil, action: Action(["do": "type", "text": "Yes\n", "id": reply])).yes == false && said.last == "enters “Yes ⏎” into “Reply” in Shop, where Return may press “Delete”", "\(said)")
        #expect(try await s.askUser("Send it?", id: nil, action: Action(["do": "key", "text": "return", "id": reply])).yes == false && said.last?.contains("that may press “Delete”") == true, "\(said)")
        await s.close()
    }
    /// What has the keyboard is named in the question, whatever the question itself says.
    @Test func theQuestionNamesTheButtonAKeyPresses() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await shop(b, stage, isTheirs: false)
        var said = ""
        let s = Session(askedByUser: false, opener: { _ in w }, ask: { _, d in said = d; return false }, login: { _, _, _ in true })
        _ = try await s.open("Shop")
        put([.field("Name"), .button("Delete"), .button("")], on: b)
        let t = try await s.look().text, i = Int(try #require(Words.matches(#"\[(\d+) button "Delete""#, t).first)[1])!, field = Int(try #require(Words.matches(#"\[(\d+) field "Name""#, t).first)[1])!
        for k in ["return", "space", "cmd+return"] {
            #expect(try await s.askUser("Go on?", id: nil, action: Action(["do": "key", "text": k, "id": i])).yes == false)
            #expect(said == "presses “\(k)” in Shop, which presses “Delete”", "\(k): \(said)")
        }
        _ = try await s.askUser("Go on?", id: nil, action: Action(["do": "key", "text": "down", "id": i]))
        #expect(said == "presses “down” in Shop", "\(said)")
        _ = try await s.askUser("Go on?", id: nil, action: Action(["do": "key", "text": "space", "id": field]))
        #expect(said == "presses “space” in Shop", "\(said)")
        await s.close()
    }
    @Test func noKeysHiddenInAText() async throws {
        let list = [("type", "SAVE10\u{3}"), ("type", "\u{3}"), ("type", "a\u{1B}"), ("type", "a\u{19}b"), ("type", "a\u{F700}"), ("set", "a\u{3}")].flatMap { a in ["Place order", "Coupon", "Notes"].map { (a.0, a.1, $0) } }
        for (a, r) in zip(list, try await steps(list, isTheirs: false)) { #expect(r.r.failed && r.r.text.contains("a key and no text") && r.keys.isEmpty, "\(a): \(r)") }
        for t in ["Zoë 👩‍👩‍👧 \u{F8FF}", "a\u{200F}b\u{FEFF}\u{AD}", "one\r\ntwo\u{2028}three", "a\tb", "नमस्ते\u{200D}", ""] { #expect(!Rules.holdsKeys(t), "\(t.debugDescription)") }
    }
    @Test func riskyButtonsBesideAField() {
        for s in ["Place order", "Send", "Delete", "Pay 48 dollars", "Buy now", "Submit", "Senden", "Löschen", "Envoyer", "Supprimer", "Enviar", "Eliminar", "Jetzt kaufen", "Acheter", "Comprar", "Отправить", "送信", "删除"] { #expect(Rules.risky(["Close", s, "More"]) == s, "\(s)") }
        #expect(Rules.risky(["Submit", "Place order"]) == "Place order" && Rules.risky(["Add", "Delete"]) == nil && Rules.risky(["Delete", "Add"]) == "Delete" && Rules.risky(["Submit", "Save", "Delete"]) == "Submit")
        for s in ["Add", "Add task", "Save", "Save changes", "OK", "Create", "Create list", "Done", "Speichern", "Ajouter", "Guardar", "Сохранить", "保存", "저장", "حفظ"] { #expect(Rules.risky([s, "Delete"]) == nil, "\(s)") }
        for s in ["Add and pay", "Save & publish", "Create order", "Add payment", "OK, send it", "Share", "Next", "Cancel"] { #expect(Rules.risky([s, "Delete"]) != nil, "\(s)") }
        for s in ["Search", "Find a file", "Filter", "Buscar", "Rechercher", "Pesquisar", "Procurar", "بحث", "חיפוש", "Поиск", "検索", "搜索", "검색", "ค้นหา", "Tìm kiếm", "Ara"] { #expect(Rules.searches(s), "\(s)") }
        for s in ["Coupon", "Research", "Araba", "Cercado", "Name", "Adresse", "Título", "名前", "Notes", "Quantity", "Caridad", "Haematology"] { #expect(!Rules.searches(s), "\(s)") }
        #expect(Rules.risky(["Share", "Star", "Reply", "Clear", "Create", "OK", "Next", "Play", "Remove", "Search", "Order history", ""]) == nil)
    }
}

@MainActor @Suite(.serialized) struct AppTests {
    /// One that has ended but isn't cleared away yet doesn't count.
    private func lives(_ p: pid_t) -> Bool { var i = proc_bsdinfo(); return proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && i.pbi_status != UInt32(SZOMB) }

    @Test func saysWhatIsMissing() throws {
        #expect { try Stage(installed: "/nowhere.app", socket: "/tmp/us-none.sock") { true } } throws: { "\($0)".contains("isn't installed") }
        let b = try PretendBackstage()
        defer { b.stop() }
        // Without our own permission it goes through Backstage, except for macOS's own apps and the user's screen.
        let s = try Stage(installed: "/nowhere.app", socket: b.path) { false }
        #expect { try s.open("TextEdit", files: [], environment: [:]) } throws: { "\($0)".contains("Accessibility") }
        #expect { try s.open("Roblox Studio", files: ["/tmp/a.rbxl"], environment: [:], onScreen: true) } throws: { "\($0)".contains("Accessibility") }
        #expect(s.eyes(1) is BackstageEyes)
        #expect { try Stage(app: "/nowhere.app", other: b.path) } throws: { "\($0)".contains("already running") }
        b.allowed = false
        #expect { try Stage(installed: "/nowhere.app", socket: b.path) { true } } throws: { "\($0)".contains("menu bar icon") }
    }

    @Test func endsWhatItOpenedAndNothingElse() throws {
        let b = try PretendBackstage(), s = try b.stage(patience: 0.4)
        defer { b.stop() }
        #expect { try s.open("Nothing", files: [], environment: [:]) } throws: { "\($0)".contains("no app called") }
        let polite = try s.open("Drawing", files: [], environment: [:])
        s.end(polite)
        #expect(b.calls.last == "close" && !lives(polite))
        b.stubborn = true
        let stubborn = try s.open("Drawing", files: [], environment: [:])
        usleep(100_000)
        s.end(stubborn)
        usleep(50_000)
        #expect(!lives(stubborn), "it was asked, didn't go, and was ended")
        let theirs = Process() // a program of the user's
        theirs.executableURL = URL(fileURLWithPath: "/bin/sleep")
        theirs.arguments = ["60"]
        try theirs.run()
        s.end(theirs.processIdentifier)
        b.stubborn = false
        let last = try s.open("Drawing", files: [], environment: [:])
        s.shutDown()
        #expect(!lives(last) && lives(theirs.processIdentifier))
        #expect((try? s.call("status", [:])) != nil, "Backstage itself goes on")
        theirs.terminate()
    }

    /// The rules come before anything reaches the app.
    @Test func riskyKeysWaitForAYes() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2)
        defer { b.stop() }
        var answer = false, asked: [String] = []
        let s = Session(askedByUser: false, opener: { t in
            guard case .app(let n, _) = t else { throw Failure("no page here") }
            return try await Task.detached { try AppSurface(stage: stage, target: n) }.value
        }, ask: { q, _ in asked.append(q); return answer }, login: { _, _, _ in true })
        #expect(try await s.open("Terminal").failed && b.calls.isEmpty, "off limits, so Backstage never hears of it")
        #expect(try await !s.open("Drawing").failed)
        let r = try await s.act([Action(["do": "key", "text": "cmd+delete"])])
        #expect(r.failed && r.text.contains("deletes something") && !b.calls.contains("key cmd+delete"))
        #expect(try await s.act([Action(["do": "key", "text": "cmd+delete", "harmless": true])]).failed, "the model can't wave that through")
        #expect(try await s.act([Action(["do": "key", "text": "cmd+k"])]).failed)
        _ = try await s.act([Action(["do": "key", "text": "cmd+k", "harmless": true]), Action(["do": "key", "text": "cmd+c"])])
        #expect(b.calls.contains("key cmd+k") && b.calls.contains("key cmd+c"))
        answer = true
        await s.close()
        #expect(b.calls.last == "close")
        _ = asked
    }

    @Test func shortcuts() {
        func judge(_ k: String, _ c: Control? = Control(role: "row", name: "Report")) -> Rules.Verdict { Rules.judge(Action(["do": "key", "text": k]), c, app: true) }
        for k in ["cmd+c", "Cmd + S", "command+shift+z", "cmd++", "left", "tab", "escape", "cmd+q", "a"] { #expect(judge(k) == .fine, "\(k)") }
        for k in ["cmd+delete", "cmd+backspace", "cmd+shift+delete", "cmd+option+backspace"] { #expect(judge(k) == .ask(.delete), "\(k)"); #expect(judge(k, nil) == .ask(.delete), "\(k)") }
        #expect(judge("delete") == .unsure(.delete) && judge("cmd+shift+d") == .ask(.send) && judge("cmd+shift+k") == .unsure(.other) && judge("ctrl+alt+x") == .unsure(.other))
        for c in [Control(role: "field", secret: true), Control(role: "field", card: true)] {
            for k in ["p", "4", "alt+p", "cmd+return", "cmd+v", "space", "delete", "return"] { for place in ["Drawing", "Roblox Studio"] { if case .never = Rules.judge(Action(["do": "key", "text": k]), c, app: true, place: place) {} else { Issue.record("\(k) went into a closed field") } } }
            for k in ["escape", "tab", "shift+tab"] { #expect(judge(k, c) == .fine, "\(k)") }
        }
        for k in ["alt++p", "cmd+shift++o", "+p", "cmd++s", "cmd+", "hyper+a"] { if case .never = judge(k) {} else { Issue.record("\(k) was read as something else") } }
        for k in ["cmd+shift+q", "Command + Option + Shift + Q", "ctrl+cmd+q", "cmd+alt+q", "cmd+alt+escape", "cmd+shift+option+esc", "cmd+alt+h", "cmd+m", "fn+cmd+m", "cmd+alt+m"] {
            for place in ["Drawing", "Roblox Studio"] { if case .never = Rules.judge(Action(["do": "key", "text": k]), Control(role: "field", name: "Title"), app: true, place: place) {} else { Issue.record("\(k) reached the Mac") } }
        }
        func type(_ t: String, _ c: Control?) -> Rules.Verdict { Rules.judge(Action(["do": "type", "text": t]), c, app: true) }
        #expect(type(" ", Control(role: "button", name: "Delete")) == .ask(.delete) && type("x", Control(role: "button", name: "Delete")) == .fine && type("a b", Control(role: "field", name: "Title")) == .fine, "a space presses a button")
        #expect(type("a b", nil) == .unsure(.other))
        let field = Control(role: "field", name: "Title"), chat = Control(role: "field", name: "", message: Rules.isMessage("", app: "Slack"))
        #expect(judge("delete", field) == .fine && judge("cmd+delete", field) == .fine && judge("return", field) == .fine)
        #expect(judge("return", chat) == .ask(.send) && judge("cmd+return", chat) == .ask(.send) && judge("cmd+return", field) == .unsure(.send))
        #expect(judge("return", Control(role: "field", submits: "Delete")) == .ask(.delete) && judge("return", nil) == .unsure(.other))
        if case .never = judge("return", Control(role: "field", secret: true)) {} else { Issue.record("a sign-in was allowed") }
        #expect(Rules.judge(Action(["do": "click", "x": 5, "y": 5]), nil, app: true) == .unsure(.other) && Rules.judge(Action(["do": "type", "text": "hi\n"]), nil, app: true) == .unsure(.send))
        #expect(Rules.judge(Action(["do": "key", "text": "cmd+delete"]), nil) == .fine, "pages are judged by their controls")
        #expect(Rules.isCard("Card number") && !Rules.isCard("Card title"))
    }

    /// Without our own permission, Backstage reads and presses for us, and the rules stay the same.
    @Test func worksThroughBackstagesEyes() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let s = Session(askedByUser: true, opener: { t in
            guard case .app(let n, _) = t else { throw Failure("no page here") }
            return try await Task.detached { try AppSurface(stage: stage, target: n) }.value
        }, ask: { _, _ in false })
        let v = try await s.open("Drawing").text
        #expect(v.contains("Window \"Untitled\"") && v.contains("[1 field \"Title\" = \"old\"]") && v.contains("[2 checkbox \"Bold\" (off)]") && v.contains("-- dialog on top --") && v.contains("[3 button \"OK\"]"), "\(v)")
        #expect(try await !s.act([Action(["do": "set", "id": 1, "text": "new"]), Action(["do": "click", "id": 2])]).failed)
        #expect(b.controls[2]?["value"] as? String == "new" && b.calls.last == "AXPress 3")
        let r = try await s.act([Action(["do": "click", "id": 3])])
        #expect(r.failed && r.text.contains("deletes something") && b.calls.last == "AXPress 3", "the dialog around the button says what OK means")
        b.controls[2] = nil
        #expect(try await s.act([Action(["do": "set", "id": 1, "text": "x"])]).text.contains("no longer in the window"))
        await s.close()
    }

    /// The mark in the picture for a question is only drawn around what one sees at that place. Here that is always the OK button.
    @Test func knowsWhatIsInFront() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let w = try await Task.detached { try AppSurface(stage: stage, target: "Drawing") }.value
        _ = try await w.view()
        #expect(w.seen(3) == CGRect(x: 500, y: 180, width: 60, height: 20) && w.seen(1) == nil && w.seen(2) == nil && w.seen(99) == nil)
        await w.close()
    }

    /// An app says that it moved the keyboard, and leaves it in the password field.
    @Test func nothingIsTypedWhereItWasNotMeant() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls[1]!["children"] = [2, 3, 7]
        b.controls[7] = ["role": "AXTextField", "subrole": "AXSecureTextField", "description": "Password", "frame": [120, 200, 200, 20]]
        let s = try await Task.detached { try AppSurface(stage: stage, target: "Drawing") }.value
        _ = try await s.view()
        func act(_ d: [String: Any]) async throws -> String { try await s.act(Action(d)) ?? "done" }
        b.focus = 7
        for d in [["do": "type", "text": "x", "id": 2], ["do": "key", "text": "cmd+v", "id": 2], ["do": "key", "text": "cmd+v"], ["do": "type", "text": "x"]] { #expect(try await act(d).contains("off limits"), "\(d)") }
        #expect(try await act(["do": "key", "text": "tab"]) == "done")
        b.focus = 2
        #expect(try await act(["do": "type", "text": "x", "id": 2]).contains("doesn't take the keyboard"), "a field, and what was named is a checkbox")
        #expect(!b.calls.contains { $0.hasPrefix("type") || $0.contains("cmd+v") }, "\(b.calls)")
        b.focus = 3
        _ = try await act(["do": "type", "text": "x", "id": 1])
        #expect(b.focus == 2 && b.calls.contains("type x"), "one that does take it")
        // A row with a field for messages in it: the row was judged, and the field would send.
        b.controls[1]!["children"] = [2, 3, 7, 8, 10]
        b.controls[10] = ["role": "AXTextArea", "description": "Text", "value": "old", "frame": [120, 350, 200, 20]]
        b.controls[8] = ["role": "AXRow", "children": [9], "frame": [120, 300, 200, 40]]
        b.controls[9] = ["role": "AXTextArea", "description": "Message", "value": "", "frame": [120, 300, 200, 20]]
        let lines = try await s.view().lines.joined(separator: "\n"), at = try #require(lines.range(of: #"\[\d+ row"#, options: .regularExpression)), row = Int(lines[at].dropFirst().prefix { $0.isNumber })!
        b.focus = 9
        for d in [["do": "type", "text": "hi\n", "id": row], ["do": "key", "text": "return", "id": row], ["do": "key", "text": "cmd+return", "id": row]] { #expect(try await act(d).contains("something inside of"), "\(d)") }
        #expect(try await act(["do": "type", "text": " ", "id": row]).contains("something inside of"))
        b.focus = 1 // the list or window around a field that doesn't take the keyboard
        #expect(try await act(["do": "key", "text": "cmd+delete", "id": 3]).contains("doesn't take the keyboard"))
        b.focus = 1
        #expect(try await act(["do": "key", "text": "cmd+delete", "id": row]).contains("isn't selected"))
        b.focus = 0
        #expect(try await act(["do": "type", "text": "y", "id": row]).contains("doesn't say what has the keyboard") && !b.calls.contains { $0.contains("hi") || $0 == "type y" || $0.contains("return") }, "\(b.calls)")
        // A long text is typed. A tab that moves on ends it.
        b.focus = 10
        b.takesFocus = [2, 10]
        (b.tabTo, b.hasWindow) = (7, true)
        let field = try #require(lines.range(of: #"\[\d+ field "Text"#, options: .regularExpression)), message = Int(lines[field].dropFirst().prefix { $0.isNumber })!
        await #expect { try await act(["do": "set", "text": "one\ttwo", "id": message]) } throws: { "\($0)".contains("tab moves on") }
        #expect(b.calls.contains("type ne") && !b.calls.contains { $0.contains("two") }, "\(b.calls)")
        await s.close()
    }
    @Test func whatAYesGoesByInApps() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls = [1: ["role": "AXWindow", "title": "Files", "frame": [0, 0, 800, 600], "children": [2]], 2: ["role": "AXList", "children": [3, 6]],
                      3: ["role": "AXGroup", "children": [4, 5]], 4: ["role": "AXStaticText", "value": "a.txt"], 5: ["role": "AXGroup", "children": [10, 11]], 10: ["role": "AXButton", "title": "Edit"], 11: ["role": "AXButton", "title": "Delete"],
                      6: ["role": "AXGroup", "children": [7, 8]], 7: ["role": "AXStaticText", "value": "b.txt"], 8: ["role": "AXGroup", "children": [12, 13]], 12: ["role": "AXButton", "title": "Edit"], 13: ["role": "AXButton", "title": "Delete"]]
        let s = try await Task.detached { try AppSurface(stage: stage, target: "Drawing") }.value, first = Action(["do": "click", "id": 2])
        #expect(try await s.view().lines.joined().contains("[2 button \"Delete\"]"))
        #expect(try await s.row(first) == "a.txt Edit Delete")
        #expect(try await s.row(Action(["do": "click", "id": 4])) == "b.txt Edit Delete")
        b.focus = 11
        #expect(try await s.row(Action(["do": "key", "text": "return"])) == "a.txt Edit Delete", "what has the keyboard")
        b.controls[4]!["value"] = "c.txt"
        #expect(try await s.row(first) == "c.txt Edit Delete")
        #expect(try await s.mark().lines.joined().contains("b.txt"))
        #expect(try await s.about(first)?.isOld == true)
        b.controls[2]!["children"] = [3, 6, 9]
        b.controls[9] = ["role": "AXButton", "title": "Really delete"]
        _ = try await s.view()
        #expect(try await s.about(Action(["do": "click", "id": 5]))?.isOld == false)
        // A dialog, with its buttons and a remark in a box of their own.
        b.controls[1]!["children"] = [2, 20]
        b.controls[20] = ["role": "AXSheet", "children": [21, 22]]
        b.controls[21] = ["role": "AXStaticText", "value": "Delete prod.rbxl?"]
        b.controls[22] = ["role": "AXGroup", "children": [23, 24]]
        b.controls[23] = ["role": "AXStaticText", "value": "This can't be undone."]
        b.controls[24] = ["role": "AXButton", "title": "Go on"]
        b.focus = 24
        #expect(try await s.row(Action(["do": "key", "text": "return"])) == "Delete prod.rbxl? This can't be undone. Go on")
        await s.close()
    }
    /// The task is cancelled at once, and its windows are closed a moment later.
    @Test func nothingIsPressedAfterStop() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let s = try await Task.detached { try AppSurface(stage: stage, target: "Drawing") }.value
        _ = try await s.view()
        let t = Task { while !Task.isCancelled { await Task.yield() }; return try await s.act(Action(["do": "click", "id": 2])) }
        t.cancel()
        #expect(try await t.value == "it was stopped" && !b.calls.contains { $0.hasPrefix("AXPress") })
        await s.close()
    }

    // MARK: The user's own apps, for their own tasks

    private static let editor = "/System/Applications/TextEdit.app"
    private func theirs(_ b: PretendBackstage, _ stage: Stage, isAllowed: @escaping () -> Bool = { true }, inFront: @escaping () -> String? = { nil }, who: @escaping () -> pid_t? = { nil }, opened: @escaping (String) -> Void = { _ in }, passed: @escaping (Pass) -> Void = { _ in }, sure: @escaping (String, String) async throws -> Bool = { _, _ in false }, turnOn: @escaping (@escaping @MainActor () async -> Bool) async throws -> Bool = { _ in false }) -> Front {
        var apps = Front.Apps(running: { [] }, open: { _ in })
        apps.isAllowed = isAllowed
        apps.inFront = inFront
        apps.who = who
        apps.work = { p, files, pass, _ in
            opened(([p] + files).joined(separator: " "))
            passed(pass)
            _ = b.stand() // a program without a window
            return AppSurface(theirs: b.last, path: p, pass: pass, eyes: BackstageEyes(stage, b.last), hand: nil, reach: stage)
        }
        return Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, apps: apps, media: { _ in "" }, turn: { _, _ in false }, sure: sure, accessibility: turnOn)
    }
    private func session(_ f: Front, _ wish: String, login: @escaping Session.Login = { _, _, _ in true }, ask: @escaping Session.Ask = { _, _ in false }) -> Session {
        let s = Session(askedByUser: true, front: f, opener: { t in
            guard let w = try await f.surface(t) else { throw Failure("only their own apps here") }
            return w
        }, ask: ask, login: login)
        s.wish = wish
        return s
    }
    /// "File" with three commands, and the menu with the app's own name.
    private func menus(_ b: PretendBackstage) {
        b.menuBar = 50
        b.controls[50] = ["role": "AXMenuBar", "children": [51, 54, 60]]
        for (i, title, inside) in [(51, "Apple", 52), (54, "TextEdit", 55), (60, "File", 61)] { b.controls[i] = ["role": "AXMenuBarItem", "title": title, "children": [inside]] }
        b.controls[52] = ["role": "AXMenu", "children": [53]]
        b.controls[53] = ["role": "AXMenuItem", "title": "Shut Down…"]
        b.controls[55] = ["role": "AXMenu", "children": [56]]
        b.controls[56] = ["role": "AXMenuItem", "title": "Quit TextEdit"]
        b.controls[61] = ["role": "AXMenu", "children": [62, 63, 64, 65]]
        b.controls[62] = ["role": "AXMenuItem", "title": "New"]
        b.controls[63] = ["role": "AXMenuItem", "title": "Move to Trash"]
        b.controls[64] = ["role": "AXMenuItem", "title": "Rename…", "enabled": false]
        b.controls[65] = ["role": "AXMenuItem", "title": "Export", "children": [66]]
        b.controls[66] = ["role": "AXMenu", "children": [67]]
        b.controls[67] = ["role": "AXMenuItem", "title": "As PDF…"]
    }

    @Test func worksInAnAppOfTheirs() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        menus(b)
        // Another window of the app, which isn't what they have in front of them.
        b.alsoOpen = { true }
        b.front = 1
        b.controls[1]!["subrole"] = "AXStandardWindow"
        b.controls[7] = ["role": "AXWindow", "subrole": "AXStandardWindow", "title": "Taxes", "frame": [0, 0, 1200, 900], "children": [8]]
        b.controls[8] = ["role": "AXStaticText", "value": "very private"]
        var opened: [String] = [], questions: [String] = [], says = false
        let s = session(theirs(b, stage, opened: { opened.append($0) }), "write new into TextEdit", ask: { q, d in questions.append(d); return says })
        let v = try await s.open("TextEdit").text
        #expect(opened == [Self.editor] && v.contains("[1 field \"Title\" = \"old\"]") && v.contains("use the action menu"), "\(v)")
        #expect(v.contains(#"window "Taxes"]"#) && !v.contains("very private"), "of other windows only the name")
        let other = try #require(v.range(of: #"\[\d+ window "Taxes"#, options: .regularExpression)), taxes = Int(v[other].dropFirst().prefix { $0.isNumber })!
        #expect(try await !s.act([Action(["do": "set", "id": 1, "text": "new"]), Action(["do": "click", "id": taxes])]).failed)
        #expect(b.controls[2]?["value"] as? String == "new" && b.calls.last == "AXRaise 7")
        // Menus: what there is, picking, and what isn't there.
        func menu(_ way: String) async throws -> Session.Result { try await s.act([Action(["do": "menu", "text": way])]) }
        #expect(try await menu("").text.contains("The menus: TextEdit, File"), "Apple's own is left out")
        #expect(try await menu("File").text.contains("New, Move to Trash, Rename… (greyed out), Export"))
        #expect(try await !menu("File > New").failed && b.calls.last == "AXPress 62")
        #expect(try await !menu("file → export → as pdf...").failed && b.calls.last == "AXPress 67")
        #expect(try await menu("File > Rename").text.contains("greyed out") && b.calls.last == "AXPress 67")
        #expect(try await menu("Apple > Shut Down…").failed && b.calls.last == "AXPress 67")
        #expect(try await menu("TextEdit > Quit TextEdit").failed && b.calls.last == "AXPress 67")
        #expect(try await s.act([Action(["do": "key", "text": "cmd+q"])]).text.contains("tool app"))
        // A risky command asks, and a yes is for one time.
        #expect(try await menu("File > Move to Trash").text.contains("this in menu") && b.calls.last == "AXPress 67")
        let ask = Action(["do": "menu", "text": "File > Move to Trash"])
        #expect(try await s.askUser("Move it to the Trash?", id: nil, action: ask).yes == false && questions == ["picks “File > Move to Trash” from the menus of TextEdit"], "\(questions)")
        says = true
        #expect(try await s.askUser("Move it to the Trash?", id: nil, action: ask).yes == true)
        #expect(try await !menu("File > Move to Trash").failed && b.calls.last == "AXPress 63")
        #expect(try await menu("File > Move to Trash").text.contains("NOT DONE"))
        // Opened a second time it is the same one, and at the end it stays open.
        #expect(try await !s.open("TextEdit").failed && opened.count == 1)
        await s.close()
        #expect(lives(b.last) && !b.calls.contains { $0.hasPrefix("close") })
    }
    @Test func onlyAppsTheyMean() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        var asked: [String] = [], logins: [String] = [], opened: [String] = [], says = false, isIn: String? = nil
        /// A task that begins with this app in front of them.
        func begin(_ app: String?) -> Session {
            isIn = app
            let f = theirs(b, stage, inFront: { isIn }, opened: { opened.append($0) })
            return session(f, "read this page and tell me what to do", login: { site, _, place in logins.append(site + place); return true }, ask: { q, _ in asked.append(q); return says })
        }
        // Nothing was read yet, so it was their words that led there.
        var s = begin(nil)
        #expect(try await !s.open("TextEdit").failed && asked.isEmpty && opened.count == 1 && logins.isEmpty, "nobody is signed in there")
        // From one app into another that they haven't spoken of.
        #expect(try await s.open("Stickies").failed && asked == ["May I go on to Stickies, after reading TextEdit?"] && opened.count == 1)
        says = true
        #expect(try await !s.open("Stickies").failed && asked.count == 2 && opened.count == 2)
        // What comes to the front later isn't what they meant with "this".
        isIn = "/System/Applications/Notes.app"
        #expect(!s.isAppInFront)
        await s.close()
        // What they have in front of them needs no name.
        s = begin("/System/Applications/Notes.app")
        isIn = "/System/Applications/Stickies.app"
        #expect(s.isAppInFront)
        #expect(try await !s.open("", tab: "").failed && asked.count == 2 && logins == ["Stickies", "Notes"] && opened.last == "/System/Applications/Notes.app")
        #expect(try await s.open("/tmp/Notes.app").text.contains("there is no app"), "a name, and no place")
        let count = opened.count
        for a in ["System Settings", "Passwords", "Terminal", "Keychain Access", "iPhone Mirroring", "Disk Utility"] { #expect(try await s.open(a).failed && opened.count == count, "\(a)") }
        #expect(try await s.open("Safari").text.contains("by their address") && opened.count == count)
        await s.close()
        s = begin("/System/Applications/Utilities/Terminal.app")
        let before = s.log.count, r = try await s.open("", tab: "")
        #expect(r.failed && r.text.contains("off limits") && !(r.text + s.log.dropFirst(before).joined()).contains("Terminal") && opened.count == count, "\(r.text) \(s.log)")
        await s.close()
        s = begin("/Applications/Safari.app")
        #expect(!s.isAppInFront)
        await s.close()
    }
    /// What is cut off in what the agent sees must not get lost.
    @Test func longTextsStayWhole() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let long = String(repeating: "a line of theirs\n", count: 300)
        b.controls[2]!["value"] = long
        let s = session(theirs(b, stage), "add a line in TextEdit")
        #expect(try await s.open("TextEdit").text.contains("cut here: the first 3000 of \(long.count) characters"))
        let r = try await s.act([Action(["do": "set", "id": 1, "text": "one line"])])
        #expect(r.failed && r.text.contains("would delete the rest") && b.controls[2]?["value"] as? String == long, "\(r.text)")
        // Everything selected and typed over comes to the same.
        b.selected = long
        func act(_ d: [String: Any]) async throws -> Session.Result { try await s.act([Action(d)]) }
        menus(b)
        let count = b.calls.count
        for d in [["do": "type", "text": "one"], ["do": "key", "text": "delete"], ["do": "key", "text": "cmd+x"], ["do": "key", "text": "cmd+z"], ["do": "menu", "text": "File > Cut"]] as [[String: Any]] {
            let r = try await act(d.merging(["harmless": true]) { x, _ in x })
            #expect(r.failed && r.text.contains("could delete the rest") && b.calls.count == count, "\(d): \(r.text)")
        }
        for k in ["cmd+c", "right"] { #expect(try await !act(["do": "key", "text": k]).failed, "\(k)") }
        b.selected = "a word"
        #expect(try await !act(["do": "key", "text": "cmd+x", "harmless": true]).failed)
        b.controls[2]!["value"] = "short"
        #expect(try await !s.act([Action(["do": "set", "id": 1, "text": "one line"])]).failed && b.controls[2]?["value"] as? String == "one line")
        await s.close()
    }
    /// They have clicked or typed in between: what was in front may not be there any more.
    @Test func looksAgainAfterTheUsersHand() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        menus(b)
        let f = theirs(b, stage), s = session(f, "copy the text in TextEdit", ask: { _, _ in true })
        func menu(_ way: String) async throws -> Session.Result { try await s.act([Action(["do": "menu", "text": way])]) }
        _ = try await s.open("TextEdit")
        #expect(try await !menu("File > New").failed && b.calls.last == "AXPress 62")
        f.pressed()
        #expect(try await menu("File > Export > As PDF…").text.contains("the user has used the mouse or the keyboard") && b.calls.last == "AXPress 62")
        #expect(try await !menu("File > Export > As PDF…").failed && b.calls.last == "AXPress 67", "it has seen what is there now")
        // What names its control goes on as long as the window shows the same.
        f.pressed()
        #expect(try await !s.act([Action(["do": "set", "id": 1, "text": "new"])]).failed && b.controls[2]?["value"] as? String == "new")
        // They have opened another note, which the same field shows now.
        for d in [["do": "set", "id": 1, "text": "mine"], ["do": "type", "id": 1, "text": "mine"], ["do": "click", "id": 1]] as [[String: Any]] {
            f.pressed()
            b.controls[2]!["value"] = "Shopping \(b.calls.count) \(d["do"]!)"
            let note = b.controls[2]!["value"] as! String, count = b.calls.filter { !["status", "windows"].contains($0) }.count, r = try await s.act([Action(d)])
            #expect(r.text.contains("the user has used the mouse or the keyboard") && r.text.contains(note) && b.controls[2]!["value"] as? String == note && b.calls.filter { !["status", "windows"].contains($0) }.count == count, "\(r.text)")
        }
        // A shortcut is for whatever is in front, also when it names a control. Moving the mouse changes nothing.
        f.touched()
        #expect(try await !menu("File > New").failed)
        f.pressed()
        #expect(try await s.act([Action(["do": "key", "id": 1, "text": "cmd+c"])]).text.contains("the user has used the mouse or the keyboard"))
        #expect(try await !s.act([Action(["do": "key", "id": 1, "text": "cmd+c"])]).failed)
        // Pressing Allow is no reason to look again, and what they do after it is.
        let ask = Action(["do": "menu", "text": "File > Move to Trash"])
        #expect(try await s.askUser("Move it to the Trash?", id: nil, action: ask).yes == true)
        #expect(try await !menu("File > Move to Trash").failed && b.calls.last == "AXPress 63")
        #expect(try await s.askUser("Move it to the Trash?", id: nil, action: ask).yes == true)
        f.pressed()
        let count = b.calls.count
        #expect(try await menu("File > Move to Trash").failed && b.calls.count == count)
        await s.close()
    }
    /// The user opens another note while a yes is asked for or after it. "Delete" would delete that one.
    @Test func aYesIsForWhatWasOpenThen() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls[6]!["title"] = "Delete"
        var meanwhile: () -> Void = {}, here = true
        let f = theirs(b, stage, who: { here ? b.last : 1 }), s = session(f, "delete the old note in TextEdit", ask: { _, _ in meanwhile(); return true })
        f.redraw = 0.02
        func note(_ t: String) { b.controls[2]!["value"] = t }
        /// They press something in the app that was in front until then, and another one comes to the front by it.
        func goes(_ isHere: Bool) { f.pressed(); here = isHere; f.arrived() }
        let v = try await s.open("TextEdit").text, button = try #require(v.range(of: #"\[\d+ button "Delete""#, options: .regularExpression).flatMap { Int(v[$0].dropFirst().prefix { $0.isNumber }) }, "\(v)")
        func press() async throws -> Session.Result { try await s.act([Action(["do": "click", "id": button])]) }
        func ask() async throws -> Session.Result { try await s.askUser("Delete “Old”?", id: button) }
        func fresh() async throws { (meanwhile, here) = ({}, true); note("Old"); _ = try await s.look() }
        let scroll = Action(["do": "scroll", "dy": 1]), wait = Action(["do": "wait", "seconds": 0.05])
        // After Allow, whatever it does before it tries, and tries again.
        for first in [{}, { _ = try await s.look() }, { _ = try await s.act([scroll]) }, { _ = try await s.act([wait]) }] as [() async throws -> Void] {
            for isFromElsewhere in [false, true] {
                try await fresh()
                if isFromElsewhere { goes(false) }
                #expect(try await ask().yes == true)
                if isFromElsewhere { goes(true) } else { f.pressed() }
                note("Shopping")
                try await first()
                for _ in 0..<3 { #expect(try await press().failed && !b.calls.contains("AXPress 6")) }
                #expect(try await press().text.contains("has to agree first"))
            }
        }
        // While the question is open. Another app can also come to the front by itself.
        func leaves() { here = false; f.arrived() }
        for (isHere, way) in [(true, { f.pressed(); note("Shopping") }), (true, { f.pressed(); note("Shopping"); leaves() }), (true, { goes(false); goes(true); note("Shopping") }),
                              (false, { goes(true); note("Shopping") }), (false, { goes(true); note("Shopping"); leaves() }), (false, { goes(true); note("Shopping"); goes(false) })] as [(Bool, () -> Void)] {
            try await fresh()
            (here, meanwhile) = (isHere, way)
            let r = try await ask()
            #expect(r.yes == nil && r.failed && r.text.contains("counts for nothing"), "\(r.text)")
            for _ in 0..<2 { #expect(try await press().failed && !b.calls.contains("AXPress 6")) }
        }
        // Before the question: it isn't asked.
        try await fresh()
        f.pressed()
        note("Shopping")
        #expect(try await ask().text.contains("Not asked"))
        #expect(!b.calls.contains("AXPress 6"))
        await s.close()
    }
    /// They click another note, and the app shows it a moment later than the click: what is read in between isn't what is open.
    @Test func anAppNeedsAMomentToShowWhatTheyOpened() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        // Between other buttons, so that the text beside it doesn't tell.
        b.controls[6]!["title"] = "Delete"
        (b.controls[8], b.controls[9]) = (["role": "AXButton", "title": "New", "frame": [440, 180, 50, 20]], ["role": "AXButton", "title": "Share", "frame": [570, 180, 50, 20]])
        b.controls[7] = ["role": "AXToolbar", "children": [8, 6, 9], "frame": [430, 170, 200, 40]]
        (b.controls[4], b.controls[5]) = (nil, nil)
        b.controls[1]!["children"] = [2, 3, 7]
        var meanwhile: () -> Void = {}
        let f = theirs(b, stage, who: { b.last }), s = session(f, "delete the old note in TextEdit", ask: { _, _ in meanwhile(); return true })
        // A slow app has 0.8 seconds here.
        f.redraw = 0.08
        func note(_ t: String) { b.controls[2]!["value"] = t }
        func clicks() { f.pressed(); Task { try await Task.sleep(for: .milliseconds(40)); note("Shopping") } }
        let v = try await s.open("TextEdit").text, button = try #require(v.range(of: #"\[\d+ button "Delete""#, options: .regularExpression).flatMap { Int(v[$0].dropFirst().prefix { $0.isNumber }) }, "\(v)")
        func ask() async throws -> Session.Result { try await s.askUser("Delete “Old”?", id: button) }
        func press() async throws -> Session.Result { try await s.act([Action(["do": "click", "id": button])]) }
        func fresh() async throws { meanwhile = {}; note("Old"); try await Task.sleep(for: .milliseconds(820)); _ = try await s.look() }
        // Right before the question.
        try await fresh()
        clicks()
        #expect(try await ask().text.contains("Not asked"))
        #expect(try await press().failed)
        // Right before a look: it shows the one that is open now, so the question is about that one.
        try await fresh()
        clicks()
        _ = try await s.look()
        #expect(try await s.act([Action(["do": "wait", "seconds": 0.02])]).text.contains("Nothing changed"), "that look has read Shopping")
        #expect(try await ask().yes == true, "and a question after it is about Shopping, which the model has read")
        // A slow app: the look after the click still shows the old one, and the question sees the difference.
        try await fresh()
        f.pressed()
        _ = try await s.look()
        note("Shopping")
        #expect(try await ask().text.contains("Not asked"))
        // Slower still. The question only comes up once such an app has had its time, and that is what it is about then.
        func slowly(_ after: Double) { f.pressed(); Task { try await Task.sleep(for: .seconds(after)); note("Shopping") } }
        try await fresh()
        slowly(0.45)
        _ = try await s.look()
        #expect(try await ask().text.contains("Not asked"))
        // Nothing was pressed before the look, and then something was before the question.
        try await fresh()
        slowly(0.45)
        #expect(try await ask().text.contains("Not asked"))
        // Clicked while the question is open, and Allow right after it.
        try await fresh()
        meanwhile = { slowly(0.45) }
        #expect(try await ask().yes == nil)
        #expect(try await press().failed)
        // Right after Allow.
        try await fresh()
        #expect(try await ask().yes == true)
        slowly(0.45)
        #expect(try await press().failed)
        // While the question is open, and right after the yes.
        try await fresh()
        meanwhile = clicks
        #expect(try await ask().yes == nil)
        #expect(try await press().failed)
        try await fresh()
        #expect(try await ask().yes == true)
        clicks()
        #expect(try await press().failed && !b.calls.contains("AXPress 6"))
        // And without any of that one Allow is enough.
        try await fresh()
        #expect(try await ask().yes == true)
        #expect(try await !press().failed && b.calls.contains("AXPress 6"))
        await s.close()
    }
    /// The user quits the app in the middle. The task is told so, and can open it again.
    @Test func anAppThatWasQuitIsOpenedAnew() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        let f = theirs(b, stage), s = session(f, "write something in TextEdit")
        #expect(try await s.open("TextEdit").text.contains("Delete “Layer 1”?"))
        let old = b.last
        kill(old, SIGKILL)
        for _ in 0..<200 where kill(old, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let r = try await s.look()
        #expect(r.failed && r.text.contains("isn't open any more") && r.text.contains("open it again"), "\(r.text)")
        #expect(try await s.open("TextEdit").text.contains("Delete “Layer 1”?"))
        #expect(b.last != old)
        await s.close()
    }
    /// The model has sent two steps at once, and the app they are for is gone after the first. The second isn't for the other app that is still open, where the same number is something else.
    @Test func noStepLandsInTheAppThatIsLeft() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls[6]!["title"] = "Delete"
        var asked = 0
        let f = theirs(b, stage), s = session(f, "write 5 in Calculator and TextEdit", ask: { _, _ in asked += 1; return true })
        _ = try await s.open("Calculator")
        let first = b.last
        let v = try await s.open("TextEdit", keep: true).text, button = try #require(v.range(of: #"\[\d+ button "Delete""#, options: .regularExpression).flatMap { Int(v[$0].dropFirst().prefix { $0.isNumber }) }, "\(v)")
        #expect(b.last != first)
        kill(b.last, SIGKILL)
        for _ in 0..<200 where kill(b.last, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let press = Action(["do": "click", "id": button]), before = b.calls.count
        #expect(try await s.act([press]).text.contains("isn't open any more"))
        #expect(try await s.act([press]).text.contains("NOT DONE: the window this was for has closed. Open now: window 1 (Calculator)"))
        #expect(try await s.askUser("Delete “Old” in TextEdit?", id: button).failed && asked == 0)
        #expect(try await s.look().failed && !b.calls.dropFirst(before).contains("AXPress 6"))
        // It says which one it means, and from then on that is the one.
        #expect(try await !s.look(window: 1).text.contains("NOT DONE"))
        #expect(try await !s.act([Action(["do": "wait", "seconds": 0.02])], window: 1).failed)
        #expect(try await !s.act([Action(["do": "wait", "seconds": 0.02])]).failed)
        #expect(try await s.open("TextEdit", keep: true).text.contains("Delete"))
        #expect(try await !s.act([Action(["do": "wait", "seconds": 0.02])]).failed)
        await s.close()
    }
    /// And one that is right counts, at once and after one Allow.
    @Test func aRightYesIsEnough() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        menus(b)
        b.controls[6]!["title"] = "Delete"
        var meanwhile: () -> Void = {}, here = true, asked = 0
        let f = theirs(b, stage, who: { here ? b.last : 1 }), s = session(f, "delete the old note in TextEdit", ask: { _, _ in asked += 1; meanwhile(); return true })
        f.redraw = 0.02
        let v = try await s.open("TextEdit").text, button = try #require(v.range(of: #"\[\d+ button "Delete""#, options: .regularExpression).flatMap { Int(v[$0].dropFirst().prefix { $0.isNumber }) }, "\(v)")
        func done() -> Int { b.calls.filter { $0 == "AXPress 6" }.count }
        // Allow pressed while the app is in front, while another one is, in a window where the time runs, after typing elsewhere, and after "Show it first".
        for (i, way) in ([{}, { here = false }, { b.controls[2]!["value"] = "10:01" }, { b.controls[2]!["value"] = "10:02"; here = false; for _ in 0..<5 { f.pressed() } },
                          { here = false; f.pressed(); let t = Task { try await f.now { here = true; f.arrived() } }; _ = t }] as [() -> Void]).enumerated() {
            (here, meanwhile) = (true, way)
            // Some time after they last did something there: `redraw` times ten.
            f.arrived()
            try await Task.sleep(for: .milliseconds(220))
            _ = try await s.look()
            #expect(try await s.askUser("Delete “Old”?", id: button).yes == true, "\(i)")
            let r = try await s.act([Action(["do": "click", "id": button])])
            #expect(!r.failed && done() == i + 1 && asked == i + 1, "\(i) \(r.text)")
        }
        // They press something in the app after it, and it shows the same as before.
        (here, meanwhile) = (true, {})
        _ = try await s.look()
        #expect(try await s.askUser("Delete “Old”?", id: button).yes == true)
        f.pressed()
        #expect(try await !s.act([Action(["do": "click", "id": button])]).failed && done() == 6)
        // The time runs, and they have pressed something right before the look: one more look, and no question more than there has to be.
        (here, meanwhile) = (true, {})
        f.pressed()
        _ = try await s.look()
        b.controls[2]!["value"] = "11:01"
        let n = asked
        #expect(try await s.askUser("Delete “Old”?", id: button).text.contains("Not asked") && asked == n)
        meanwhile = { b.controls[2]!["value"] = "11:02" }
        for i in 7...8 {
            _ = try await s.look()
            #expect(try await s.askUser("Delete “Old”?", id: button).yes == true, "\(i)")
            b.controls[2]!["value"] = "11:0\(i)"
            #expect(try await !s.act([Action(["do": "click", "id": button])]).failed && done() == i && asked == n + i - 6, "\(i)")
        }
        meanwhile = {}
        // The yes was asked for with the menu's name alone, and the step says it in another way: Allow itself is no reason to look again.
        #expect(try await s.askUser("Move it to the Trash?", id: nil, action: Action(["do": "menu", "text": "File > Move to Trash"])).yes == true)
        #expect(try await !s.act([Action(["do": "menu", "text": "File > Move to Trash"])]).failed && b.calls.last == "AXPress 63")
        #expect(try await s.askUser("Send it?", id: 1).yes == true)
        #expect(try await !s.act([Action(["do": "key", "id": 1, "text": "Return"])]).text.contains("the user has used the mouse"))
        await s.close()
    }
    /// A window in which the time runs, while the user types in another app.
    @Test func typingElsewhereHoldsUpNothing() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        menus(b)
        var here = false
        let f = theirs(b, stage, who: { here ? b.last : 1 }), s = session(f, "make new files in TextEdit", ask: { _, _ in false })
        _ = try await s.open("TextEdit")
        for i in 0..<6 {
            f.pressed()
            b.controls[2]!["value"] = "0:0\(i)"
            #expect(try await !s.act([Action(["do": "menu", "text": "File > New"])]).failed, "\(i)")
        }
        // The click that brings them here may have opened something.
        f.pressed()
        here = true
        b.controls[2]!["value"] = "Shopping"
        #expect(try await s.act([Action(["do": "menu", "text": "File > New"])]).text.contains("the user has used the mouse or the keyboard"))
        #expect(try await !s.act([Action(["do": "menu", "text": "File > New"])]).failed)
        await s.close()
    }
    /// They click a note while another app is in front, and a step comes before this one is there. The click counts all the same.
    @Test func aStepForgetsNoClickThatBringsThemHere() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        menus(b)
        var here = true, pass: Pass?
        let f = theirs(b, stage, who: { here ? b.last : 1 }, passed: { pass = $0 }), s = session(f, "make new files in TextEdit", ask: { _, _ in false })
        _ = try await s.open("TextEdit")
        here = false
        f.pressed()
        let before = f.touches
        #expect(try await !s.act([Action(["do": "menu", "text": "File > New"])]).failed)
        #expect(f.touches == before)
        here = true
        f.arrived()
        #expect(f.touches == before + 1, "the step has taken the click away")
        // They type in another app, and a step that needs the keyboard brings this one to the front. That is us, and not they.
        here = false
        f.pressed()
        try #require(pass).brings()
        here = true
        f.arrived()
        #expect(f.touches == before + 1, "that was the step")
        // Once they have pressed something there again, it is they.
        here = false
        f.pressed()
        here = true
        f.arrived()
        #expect(f.touches == before + 2)
        await s.close()
    }
    /// As the real keyboard does it: one task at a time has it, and a step that needs it before its turn does nothing.
    private struct Handed: Reach {
        let stage: Stage, pass: Pass
        func call(_ command: String, _ args: [String: Any]) throws -> [String: Any] {
            if ["key", "type", "click", "drag"].contains(command), !pass.mayTouch { throw NeedsHands() }
            return try stage.call(command, args)
        }
    }
    /// Two tasks in two apps: what goes without the keyboard goes on at the same time, and keys wait until the newer task is over. Two in one app go one after the other.
    @Test func twoAppsAndOneKeyboard() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        menus(b)
        var does: [String: (Session) async throws -> Void] = [:], desk: Desk!, scene: Scene!, behind: [String: Bool] = [:]
        desk = Desk(file: nil) { j, ask in
            var apps = Front.Apps(running: { [] }, open: { _ in })
            (apps.isAllowed, apps.inFront) = ({ true }, { nil })
            apps.work = { p, _, pass, isBehind in
                behind[j.goal] = isBehind
                return AppSurface(theirs: b.stand(), path: p, pass: pass, eyes: BackstageEyes(stage, b.last), hand: nil, reach: Handed(stage: stage, pass: pass))
            }
            let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, apps: apps, turn: { _, _ in false }, sure: { _, _ in false }, isBusy: { false }, accessibility: { _ in true }, scene: scene, id: j.id)
            let s = Session(askedByUser: true, front: f, check: { try await desk.gate(j.id) }, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only apps here") }; return w }, ask: { try await ask(.approve, $0, $1) }, login: { _, _, _ in true })
            s.wish = j.wish
            defer { scene.left(j.id) }
            do { try await does[j.goal]!(s) } catch { await s.close(); return .init(state: .stopped, answer: "\(error)") }
            await s.close()
            _ = await scene.ended(j.id)
            return .init(state: .done, answer: "")
        }
        desk.isFront = { _ in true }
        scene = Scene(desk: desk)
        func key(_ k: String) -> Action { Action(["do": "key", "text": k]) }
        func count(_ s: String) -> Int { b.calls.filter { $0 == s }.count }
        var isOpen = false, isOver = false, may = false
        does["TextEdit"] = { s in
            #expect(try await !s.open("TextEdit").failed)
            isOpen = true
            while !may { try await Task.sleep(for: .milliseconds(10)) }
            // Pressing a control directly takes nobody's keyboard.
            #expect(try await !s.act([Action(["do": "set", "id": 1, "text": "beside it"])]).failed)
            #expect(try await !s.act([key("cmd+b")]).failed)
            #expect(isOver, "the newer one was done with the keyboard")
        }
        does["Calculator"] = { s in
            #expect(try await !s.open("Calculator").failed)
            #expect(try await !s.act([key("cmd+i")]).failed)
            may = true
            while b.controls[2]?["value"] as? String != "beside it" { try await Task.sleep(for: .milliseconds(10)) }
            // However long the older one takes to get there, it waits then, and its key doesn't go out.
            for _ in 0..<500 where desk.job(1)?.why != "it goes on after “Calculator”" { try await Task.sleep(for: .milliseconds(10)) }
            #expect(desk.job(1)?.why == "it goes on after “Calculator”")
            try await Task.sleep(for: .milliseconds(500))
            #expect(count("key cmd+b") == 0)
            #expect(try await !s.act([key("cmd+u")]).failed)
            isOver = true
        }
        let a = desk.add("TextEdit", from: "You", byUser: true).id
        for _ in 0..<300 where !isOpen { try await Task.sleep(for: .milliseconds(10)) }
        let c = desk.add("Calculator", from: "You", byUser: true).id
        for i in [a, c] { #expect(await desk.wait(i, seconds: 10)?.state == .done, "\(desk.job(i)?.answer ?? "")") }
        #expect(b.calls.filter { $0.hasPrefix("key cmd") } == ["key cmd+i", "key cmd+u", "key cmd+b"] && behind == ["TextEdit": false, "Calculator": false])
        // The second of one breath in the same app: it waits for the first.
        var log: [String] = []
        for n in ["first", "second"] { does["\(n) in TextEdit"] = { s in _ = try await s.open("TextEdit"); log.append("\(n) begins"); try await Task.sleep(for: .milliseconds(200)); log.append("\(n) ends") } }
        let x = desk.add("first in TextEdit", from: "You", byUser: true).id, y = desk.add("second in TextEdit", from: "You", byUser: true, with: x).id
        for i in [x, y] { #expect(await desk.wait(i, seconds: 10)?.state == .done) }
        #expect(log == ["first begins", "first ends", "second begins", "second ends"])
    }
    /// One field that shows whichever note is open. A task that has its app back works in nothing that it hasn't looked at again, and a yes from before is gone.
    @Test func whatAnotherTaskHasOpenedIsLookedAtFirst() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls[6]!["title"] = "Delete"
        var does: [String: (Session) async throws -> Void] = [:], desk: Desk!, scene: Scene!
        desk = Desk(file: nil) { j, ask in
            var apps = Front.Apps(running: { [] }, open: { _ in })
            (apps.isAllowed, apps.inFront) = ({ true }, { nil })
            apps.work = { p, _, pass, _ in AppSurface(theirs: b.stand(), path: p, pass: pass, eyes: BackstageEyes(stage, b.last), hand: nil, reach: stage) }
            let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, apps: apps, turn: { _, _ in false }, sure: { _, _ in false }, isBusy: { false }, accessibility: { _ in true }, scene: scene, id: j.id)
            desk.cameBack[j.id] = { [weak f] in f?.cameBack() }
            let s = Session(askedByUser: true, front: f, check: { try await desk.gate(j.id) }, opener: { t in guard let w = try await f.surface(t) else { throw Failure("only apps here") }; return w }, ask: { try await ask(.approve, $0, $1) }, login: { _, _, _ in true })
            s.wish = j.wish
            defer { scene.left(j.id) }
            do { try await does[j.goal]!(s) } catch { await s.close(); return .init(state: .stopped, answer: "\(error)") }
            await s.close()
            _ = await scene.ended(j.id)
            return .init(state: .done, answer: "")
        }
        desk.isFront = { _ in true }
        scene = Scene(desk: desk)
        func note() -> String? { b.controls[2]?["value"] as? String }
        func act(_ s: Session, _ d: [String: Any]) async throws -> Session.Result { try await s.act([Action(d)]) }
        /// What the user asks for meanwhile: it opens another note in the same window.
        func asked() async throws {
            for _ in 0..<500 where desk.question == nil { try await Task.sleep(for: .milliseconds(10)) }
            try #require(desk.question != nil, "nothing was asked: \(desk.jobs.map { "\($0.id) \($0.state) \($0.doing) \($0.why)" })")
        }
        func meanwhile() async { await desk.wait(desk.add("other in TextEdit", from: "You", byUser: true).id, seconds: 10) }
        does["other in TextEdit"] = { s in _ = try await s.open("TextEdit"); b.controls[2]!["value"] = "Shopping" }
        does["first in TextEdit"] = { s in
            let v = try await s.open("TextEdit").text
            let button = try #require(v.range(of: #"\[\d+ button "Delete""#, options: .regularExpression).flatMap { Int(v[$0].dropFirst().prefix { $0.isNumber }) }, "\(v)")
            for d in [["do": "set", "id": 1, "text": "mine"], ["do": "type", "id": 1, "text": "mine"], ["do": "click", "id": button], ["do": "key", "text": "cmd+b"], ["do": "menu", "text": "File > New"]] as [[String: Any]] {
                await meanwhile()
                let n = b.calls.count, r = try await act(s, d)
                #expect(r.failed && r.text.contains("another task of the user's") && r.text.contains("Shopping") && note() == "Shopping" && b.calls.dropFirst(n).allSatisfy { $0 == "status" || $0 == "windows" }, "\(d): \(r.text) \(b.calls.dropFirst(n))")
            }
            // It has seen what is there now, so it goes on.
            #expect(try await !act(s, ["do": "set", "id": 1, "text": "mine"]).failed && note() == "mine")
            // The yes was for the note that was open then.
            async let yes = s.askUser("Delete “mine”?", id: button)
            try await asked()
            await meanwhile()
            desk.answer(desk.question!.id, true)
            #expect(try await yes.yes == true)
            for _ in 0..<2 { #expect(try await act(s, ["do": "click", "id": button]).text.contains("NOT DONE") && !b.calls.contains("AXPress 6")) }
            #expect(note() == "Shopping")
            // Also when it has done something else first, or only looked.
            for first in [{ _ = try await act(s, ["do": "scroll", "dy": 1]) }, { _ = try await act(s, ["do": "wait", "seconds": 0.1]) }, { _ = try await s.look() }] as [() async throws -> Void] {
                b.controls[2]!["value"] = "mine"
                _ = try await s.look()
                async let yes = s.askUser("Delete “mine”?", id: button)
                try await asked()
                await meanwhile()
                desk.answer(desk.question!.id, true)
                #expect(try await yes.yes == true)
                try await first()
                for _ in 0..<2 { #expect(try await act(s, ["do": "click", "id": button]).text.contains("NOT DONE") && !b.calls.contains("AXPress 6")) }
                #expect(note() == "Shopping")
            }
        }
        let a = desk.add("first in TextEdit", from: "You", byUser: true).id
        #expect(await desk.wait(a, seconds: 20)?.state == .done, "\(desk.job(a)?.answer ?? "") \(desk.jobs.map { "\($0.id) \($0.goal) \($0.state) \($0.doing) \($0.why)" }) \(desk.question?.text ?? "-")")
    }
    /// Where a drag ends, and what is opened in the Finder.
    @Test func whatIsUnderneath() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        _ = b.stand()
        b.controls[6]!["title"] = "Trash"
        let drag = Action(["do": "drag", "x": 10, "y": 10, "to_x": 50, "to_y": 60])
        func surface(_ path: String) -> AppSurface { AppSurface(theirs: b.last, path: path, pass: Pass(), eyes: BackstageEyes(stage, b.last), hand: nil, reach: stage) }
        let finder = surface("/System/Library/CoreServices/Finder.app")
        _ = try await finder.view()
        let on = try #require(try await finder.under(drag))
        #expect(on.isDrop && on.text.contains("Trash"), "\(on)")
        b.controls[1]!["children"] = [2, 3, 30]
        b.controls[30] = ["role": "AXRow", "children": [31, 32], "frame": [100, 200, 400, 20]]
        b.controls[31] = ["role": "AXStaticText", "value": "Setup.pkg"]
        b.controls[32] = ["role": "AXStaticText", "value": "12 MB"]
        let v = try await finder.view().lines
        let row = try #require(v.compactMap { l in l.range(of: #"\[\d+ row"#, options: .regularExpression).flatMap { Int(l[$0].dropFirst().prefix { $0.isNumber }) } }.first, "\(v)")
        let what = try #require(try await finder.under(Action(["do": "double_click", "id": row])))
        #expect(!what.isDrop && what.text.contains("Setup.pkg") && Rules.start(what.text) == .ask(.install), "\(what)")
        #expect(try await finder.under(Action(["do": "click", "id": row])) == nil)
        #expect(try await surface(Self.editor).under(Action(["do": "double_click", "id": row])) == nil)
    }
    /// A picture named "Delete" in a row, and a field with something over it.
    @Test func aClickGoesWhereItWasMeant() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls[1]!["children"] = [2, 3, 30, 33]
        b.controls[30] = ["role": "AXRow", "children": [31], "frame": [100, 200, 400, 20]]
        b.controls[31] = ["role": "AXImage", "description": "Delete", "frame": [480, 200, 20, 20]]
        b.controls[33] = ["role": "AXCell", "description": "Song", "frame": [100, 300, 400, 20]]
        b.lies = 31
        let s = session(theirs(b, stage), "tidy up in TextEdit")
        let v = try await s.open("TextEdit").text
        func act(_ d: [String: Any]) async throws -> Session.Result { try await s.act([Action(d.merging(["harmless": true]) { x, _ in x })]) }
        #expect(try await act(["do": "click", "x": 385, "y": 155]).text.contains("deletes something"))
        // What lies in the field's place is something else.
        let count = b.calls.count
        for k in ["double_click", "right_click"] { let r = try await act(["do": k, "id": 1]); #expect(r.failed && r.text.contains("something lies over [1]") && b.calls.count == count, "\(k): \(r.text) \(v)") }
        #expect(try await act(["do": "drag", "id": 1, "to_x": 5, "to_y": 5]).text.contains("something lies over [1]") && b.calls.count == count)
        b.lies = 2
        #expect(try await !act(["do": "double_click", "id": 1]).text.contains("something lies over"))
        await s.close()
    }
    /// The question and the step have to mean the same, or the yes counts for nothing and they are asked again and again.
    @Test func aYesOpensAnInstallerInTheFinder() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls = [1: ["role": "AXWindow", "title": "Downloads", "frame": [0, 0, 800, 600], "children": [2]], 2: ["role": "AXOutline", "children": [3]],
                      3: ["role": "AXRow", "children": [4], "frame": [0, 0, 800, 20], "selected": true], 4: ["role": "AXStaticText", "value": "Setup.pkg"]]
        (b.focus, b.takesFocus, b.lies) = (3, [3], 4)
        var asked = 0
        let s = session(theirs(b, stage, inFront: { "/System/Library/CoreServices/Finder.app" }), "open this", ask: { _, _ in asked += 1; return true })
        #expect(try await !s.open("", tab: "").failed)
        let open = Action(["do": "key", "text": "cmd+o"])
        #expect(try await s.act([Action(["do": "double_click", "id": 1])]).text.contains("call ask_user with key cmd+o"))
        #expect(try await s.act([open]).text.contains("the user has to agree first"))
        #expect(try await s.askUser("Open Setup.pkg?", id: nil, action: open).yes == true && asked == 1)
        let r = try await s.act([open])
        #expect(!r.failed && b.calls.last == "key cmd+o", "\(r.text) \(b.calls)")
        await s.close()
    }
    /// A file goes into the Trash in three ways that aren't a click, a menu of the app or a shortcut.
    @Test func whatElseAYesCanBeFor() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls = [1: ["role": "AXWindow", "title": "Downloads", "frame": [0, 0, 800, 600], "children": [2, 5, 6]], 2: ["role": "AXOutline", "children": [3]],
                      3: ["role": "AXRow", "children": [4], "frame": [0, 0, 800, 20], "selected": true], 4: ["role": "AXStaticText", "value": "report.txt"],
                      5: ["role": "AXButton", "title": "Trash", "frame": [700, 500, 50, 50]], 6: ["role": "AXButton", "title": "Projects", "frame": [600, 500, 50, 50]]]
        (b.focus, b.takesFocus, b.lies) = (3, [3], 4)
        b.liesAt = { x, y in y > 450 ? x > 680 ? 5 : 6 : nil }
        var asked: [String] = []
        let s = session(theirs(b, stage, inFront: { "/System/Library/CoreServices/Finder.app" }), "put the report in the trash", ask: { _, d in asked.append(d); return true })
        let v = try await s.open("", tab: "").text
        let row = try #require(v.range(of: #"\[\d+ row"#, options: .regularExpression).flatMap { Int(v[$0].dropFirst().prefix { $0.isNumber }) }, "\(v)")
        let drag: [String: Any] = ["do": "drag", "id": row, "to_x": 725, "to_y": 525], pick: [String: Any] = ["do": "right_click", "id": row, "text": "Move to Trash"]
        for (d, say) in [(drag, "onto “Trash”"), (pick, "picks “Move to Trash” in the menu of")] {
            #expect(try await s.act([Action(d)]).text.contains("exactly this in action"))
            #expect(!b.calls.contains { $0.hasPrefix("drag") || $0.hasPrefix("click") })
            let a = try #require(Agent.planned(["question": "Move report.txt to the Trash?", "action": d]))
            #expect(try await s.askUser("Move report.txt to the Trash?", id: nil, action: a).yes == true)
            #expect(asked.last?.contains(say) == true && asked.last?.contains("report.txt") == true && asked.last?.hasSuffix("Finder") == (d["to_x"] == nil), "\(asked)")
        }
        // The yes was for the Trash, and by now something else is there.
        #expect(try await s.askUser("Move report.txt to the Trash?", id: nil, action: Action(drag)).yes == true)
        b.liesAt = { _, y in y > 450 ? 6 : nil }
        #expect(try await s.act([Action(drag)]).text.contains("NOT DONE"))
        b.liesAt = { _, y in y > 450 ? 5 : nil }
        #expect(try await s.askUser("Move report.txt to the Trash?", id: nil, action: Action(drag)).yes == true)
        let r = try await s.act([Action(drag)])
        #expect(!r.text.contains("NOT DONE"), "only the hand is missing here: \(r.text)")
        #expect(Agent.planned(["key": "return"])?.kind == "key" && Agent.planned(["menu": "File > Delete", "action": drag])?.kind == "menu" && Agent.planned(["id": 3]) == nil && Agent.planned(["key": "", "action": [:] as [String: Any]]) == nil)
        await s.close()
    }
    @Test func onlyWhatMayBeUsedIsListed() async throws {
        final class Open: NSRunningApplication, @unchecked Sendable {
            let place: String
            init(_ place: String) { self.place = place; super.init() }
            override var bundleURL: URL? { URL(fileURLWithPath: place) }
            override var localizedName: String? { ((place as NSString).lastPathComponent as NSString).deletingPathExtension }
            override var isActive: Bool { false }
        }
        let open = ["/Applications/Notes.app", "/Applications/Safari.app", "/Applications/1Password.app", "/System/Applications/Utilities/Terminal.app", "/Applications/PayPal.app", "/Applications/KeePassXC.app"].map(Open.init)
        let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: true, apps: .init(running: { open }, open: { _ in }), media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false }, accessibility: { _ in false })
        #expect(try await f.app("list", "", goal: "which apps are open").text == "Open apps, the front one first: Notes, Safari.")
    }
    /// A window with thousands of parts: what is on show is read, what has the keyboard first, and it says that this isn't all.
    @Test func aHugeWindowIsReadTheWayTheySeeIt() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        b.controls = [1: ["role": "AXWindow", "title": "Big", "frame": [0, 0, 800, 600], "children": [2, 3]], 2: ["role": "AXScrollArea", "frame": [0, 0, 400, 600], "children": Array(100..<1100)], 3: ["role": "AXGroup", "frame": [400, 0, 400, 600], "children": [4]], 4: ["role": "AXTextField", "description": "Search", "value": "", "frame": [410, 10, 200, 20]]]
        for i in 100..<1100 { b.controls[i] = ["role": "AXStaticText", "value": "line \(i)", "frame": [0, (i - 500) * 20, 400, 20]] }
        b.focus = 4
        let s = session(theirs(b, stage), "look for line 510 in TextEdit"), t = try await s.open("TextEdit").text
        #expect(t.contains("line 510") && t.contains("line 529") && !t.contains("line 499\n") && !t.contains("line 531") && t.contains("more than can be read at once"), "\(t.prefix(1500))")
        let field = try #require(t.range(of: "Search")), line = try #require(t.range(of: "line 510"))
        #expect(field.lowerBound < line.lowerBound)
        // A long chat that doesn't say what can be seen of it, and is scrolled to its end, or grows upwards.
        for isUp in [false, true] {
            for i in 100..<1100 { b.controls[i]!["frame"] = [0, (isUp ? 1090 - i : i - 1080) * 20, 400, 20] }
            let t = try await s.open("TextEdit").text
            #expect((isUp ? ["line 1062", "line 1090"] : ["line 1080", "line 1099"]).allSatisfy(t.contains) && !t.contains("line 500\n"), "\(isUp) \(t.prefix(900))")
        }
        // Rows without a size among them: a day between two messages, or what isn't loaded yet.
        for i in 100..<1100 { b.controls[i]!["frame"] = i % 7 == 0 || (500..<508).contains(i) ? [0, 0, 0, 0] : [0, (i - 510) * 20, 400, 20] }
        let some = try await s.open("TextEdit").text
        #expect(some.contains("line 510") && some.contains("line 529") && !some.contains("line 480\n") && !some.contains("line 545"), "\(some.prefix(900))")
        // None has a size, and each is made of several pieces: the newest is there.
        for i in 100..<1100 { b.controls[i] = ["role": "AXGroup", "frame": [0, 0, 0, 0], "children": [i * 10 + 20000, i * 10 + 20001, i * 10 + 20002]]; for k in 0..<3 { b.controls[i * 10 + 20000 + k] = ["role": "AXStaticText", "value": "row \(i) part \(k)", "frame": [0, 0, 400, 20]] } }
        let none = try await s.open("TextEdit").text
        #expect(none.contains("row 1099 part 0"), "\(none.suffix(900))")
        // The first, the middle and the last are small, and all the others large.
        for i in 100..<1100 where ![100, 600, 1099].contains(i) { b.controls[i]!["children"] = (0..<12).map { i * 20 + 40000 + $0 }; for k in 0..<12 { b.controls[i * 20 + 40000 + k] = ["role": "AXStaticText", "value": "row \(i) piece \(k)", "frame": [0, 0, 400, 20]] } }
        let uneven = try await s.open("TextEdit").text
        #expect(uneven.contains("row 1099 part 0") && uneven.contains("row 1098 piece 11"), "\(uneven.suffix(900))")
        // Only what is in sight is loaded, somewhere in the middle.
        for i in 100..<1100 { b.controls[i] = (700..<730).contains(i) ? ["role": "AXStaticText", "value": "line \(i)", "frame": [0, (i - 700) * 20, 400, 20]] : ["role": "AXGroup", "frame": [0, 0, 0, 0]] }
        let middle = try await s.open("TextEdit").text
        #expect(middle.contains("line 700") && middle.contains("line 729"), "\(middle.prefix(900))")
        await s.close()
    }
    @Test func waitsForTheSwitchForApps() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        var isOn = false, asked = 0, starts = 0, does = false
        let f = theirs(b, stage, isAllowed: { isOn }, turnOn: { now in asked += 1; #expect(await !now()); isOn = does; return does })
        f.startsInApps = { starts += 1 }
        let s = session(f, "write in TextEdit")
        #expect(try await s.open("TextEdit").text.contains("isn’t switched on yet") && asked == 1 && starts == 0)
        does = true
        #expect(try await !s.open("TextEdit").failed && asked == 2 && starts == 1)
        await s.close()
    }
    /// "do it in TextEdit": no question. Mail once in a task, unless they have asked for it.
    @Test func onlyMailTheyHaventNamed() async throws {
        var asked: [Question.Kind] = []
        func login(_ wish: String) -> Session.Login {
            let f = Front(safari: PretendSafari { _ in nil }, knowsPrivate: false, turn: { _, _ in false }, sure: { _, _ in false }), s = Session(askedByUser: true, front: f, opener: { _ in throw Failure("nothing opens here") }, ask: { _, _ in false })
            s.wish = wish
            return Front.login(isMeant: { s.isMeant($0, $1) }) { k, _, _ in asked.append(k); return true }
        }
        let one = login("make a note of it")
        #expect(try await one("Notes", "to write", "") && asked.isEmpty)
        for _ in 0..<2 { #expect(try await one("Mail", "to read", "") && asked == [.appOnce]) }
        #expect(try await login("find my newest email")("Mail", "to read", "") && asked.count == 1)
    }
    @Test func whatIsRiskyInTheirApps() {
        for a in ["PayPal", "My Bank", "Robinhood"] { #expect(Rules.theirApp(a)?.contains("banking") == true, "\(a)") }
        for a in ["Cursor", "Visual Studio Code", "IntelliJ IDEA", "PyCharm CE", "Android Studio", "Zed", "T3 Code", "Codex", "1Password 7", "KeePassXC", "TeamViewer", "Ledger Live", "NordPass"] { #expect(Rules.theirApp(a)?.contains("off limits") == true, "\(a)") }
        for a in ["Notes", "Banktivity Guide to Burbank", "Discover", "Roblox Studio", "Codecademy", "Numbers", "Cursory Notes"] { #expect(Rules.theirApp(a) == nil, "\(a)") }
        func judge(_ d: [String: Any], _ c: Control? = nil) -> Rules.Verdict { Rules.judge(Action(d), c, app: true, theirs: true, place: "Finder") }
        for t in ["File > Move to Trash", "Finder > Empty Trash…", "File > Delete Immediately…", "Message > Send", "Edit > Delete > All of Them", "File > Move “a.txt” to Trash", "File > Revert To > Last Saved", "File > Close Without Saving", "Share > AirDrop", "Source Control > Push…", "File > Open With", "Message > Move to > Trash", "Window > Close Anyway"] { if case .ask = judge(["do": "menu", "text": t]) { continue }; Issue.record("\(t): \(judge(["do": "menu", "text": t]))") }
        for t in ["File > Save", "File", "", "Edit > Copy", "Window > Minimize"] { if case .ask = judge(["do": "menu", "text": t]) { Issue.record("\(t)") }; if case .never = judge(["do": "menu", "text": t]) { Issue.record("\(t)") } }
        #expect(judge(["do": "key", "text": "cmd+m"], Control(role: "row", name: "a")) == .fine)
        // Nothing of theirs is lost or thrown away without a question.
        var inDialog = Control(role: "field", name: "Save As")
        inDialog.isInDialog = true
        #expect(judge(["do": "key", "text": "cmd+d"], inDialog) == .ask(.other) && judge(["do": "key", "text": "cmd+d"], Control(role: "row", name: "a")) != .ask(.other))
        for n in ["Don’t Save", "Don't Save", "Revert Changes", "Force Quit", "Discard"] { if case .ask = judge(["do": "click", "id": 1], Control(role: "button", name: n)) { continue }; Issue.record("\(n)") }
        #expect(judge(["do": "key", "text": "delete"], Control(role: "row", name: "a")) == .ask(.delete) && judge(["do": "key", "text": "delete"], Control(role: "field", name: "a")) == .fine)
        for c in [nil, Control(role: "window", name: "Untitled"), Control(role: "", name: "")] { if case .fine = judge(["do": "click", "x": 1, "y": 1], c) { Issue.record("\(String(describing: c))") } }
        #expect(judge(["do": "click", "id": 1], Control(role: "window", name: "Taxes")) == .fine && judge(["do": "drag", "x": 1, "y": 1, "to_x": 2, "to_y": 2], Control(role: "row", name: "a")) != .fine)
        // What isn't known as a control can have a name that says it all.
        for n in ["Send", "Pay now", "Install", "Empty Trash"] { if case .ask = judge(["do": "click", "x": 1, "y": 1, "harmless": true], Control(role: "", name: n)) { continue }; Issue.record("\(n)") }
        #expect(judge(["do": "click", "x": 1, "y": 1], Control(role: "", name: "Clouds")) == .unsure(.other))
        #expect(Rules.drop(on: "Trash") == .ask(.delete) && Rules.drop(on: "Projects") == .unsure(.other))
        for t in ["Setup.pkg 12 MB", "run.command", "Game Application", "a.sh"] { #expect(Rules.start(t) == .ask(.install), "\(t)") }
        for t in ["letter.pdf", "photo.jpg 2 MB"] { #expect(Rules.start(t) == .unsure(.install), "\(t)") }
        for d in [["do": "double_click", "id": 1], ["do": "key", "text": "cmd+o"], ["do": "key", "text": "cmd+down"], ["do": "menu", "text": "File > Open"], ["do": "right_click", "id": 1, "text": "Open"]] as [[String: Any]] { #expect(Rules.opens(Action(d)), "\(d)") }
        for d in [["do": "click", "id": 1], ["do": "key", "text": "down"], ["do": "menu", "text": "File > New Folder"]] as [[String: Any]] { #expect(!Rules.opens(Action(d)), "\(d)") }
        for k in ["cmd+q", "cmd+alt+escape", "ctrl+cmd+q", "cmd+shift+q"] { if case .never = judge(["do": "key", "text": k], Control(role: "row", name: "a")) { continue }; Issue.record("\(k)") }
    }
    /// The model gets the menus only where there are some.
    @Test func theToolsFitWhatThereIs() throws {
        for apps in [false, true] {
            let t = Agent.toolsInFront(apps: apps)
            #expect(t.prefix(4).map { $0["name"] as? String } == ["open", "act", "look", "ask_user"])
            let json = String(decoding: try JSONSerialization.data(withJSONObject: t), as: UTF8.self)
            #expect(json.contains(#""menu""#) == apps && json.contains("right_click") == apps)
            #expect(Agent.inFront(apps: apps).contains("hidden copy") == !apps)
        }
        #expect(!String(decoding: try JSONSerialization.data(withJSONObject: Agent.tools), as: UTF8.self).contains("right_click"))
    }

    // MARK: Roblox Studio

    @Test func studioReachesLiveGamesOnlyAfterAYes() {
        func judge(_ d: [String: Any], _ c: Control? = nil, _ place: String = "Roblox Studio") -> Rules.Verdict { Rules.judge(Action(d), c, app: true, place: place) }
        for k in ["alt+p", "option+p", "Option + Shift + P", "alt+shift+p"] { #expect(judge(["do": "key", "text": k]) == .ask(.release), "\(k)") }
        if case .never = judge(["do": "key", "text": "cmd+shift+o"]) {} else { Issue.record("a place in the cloud could be opened") }
        for (n, k) in [("Publish to Roblox…", Rules.Kind.release), ("Save to Roblox As…", .release), ("Publish as Package", .release), ("Collaborate", .account), ("Log Out", .account), ("Game Settings", .account), ("Buy for 100 Robux", .pay)] {
            #expect(judge(["do": "click"], Control(role: "button", name: n)) == .ask(k), "\(n)")
            #expect(judge(["do": "right_click", "text": n], Control(role: "row", name: "Part")) == .ask(k), "\(n) from a menu")
        }
        let sheet = Control(role: "button", name: "Save", around: "Publish Game  Name  Description  Creator")
        #expect(judge(["do": "click"], sheet) == .ask(.release), "a dialog about publishing, whatever its button says")
        var cancel = sheet; cancel.name = "Cancel"
        #expect(judge(["do": "click"], cancel) == .fine)
        let bar = Control(role: "field", name: "Run a command")
        #expect(judge(["do": "type", "text": "game:GetService('AssetService'):SavePlaceAsync()"], bar) == .ask(.release))
        #expect(judge(["do": "type", "text": "Instance.new('Part', workspace)"], bar) == .fine && judge(["do": "key", "text": "cmd+s"], bar) == .fine)
        #expect(judge(["do": "click"], Control(role: "button", name: "Play")) == .fine)
    }

    /// Whatever way a name is written, it is the same app.
    @Test func noOtherNameGetsAroundARule() throws {
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("Notes \(UUID()).app").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/System/Applications/Utilities/Terminal.app")
        defer { unlink(link) }
        for n in ["terminal", "TERMINAL.APP", "/system/applications/utilities/terminal.app", "/System/Applications/../Applications/Utilities/Terminal.app", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", "com.apple.Terminal", link] { #expect(Rules.app(n, askedByUser: true) != nil, "\(n)") }
        for n in ["Safari", "/Applications/Safari.app", "com.apple.Safari"] { #expect(Rules.app(n, askedByUser: true)?.contains("web browser") == true, "\(n)") }
        // A file would be opened by whatever program is set for it, and past the rules for that program.
        let files = try ["a.command", "Place.rbxlx", "page.html", "b.app"].map { n in
            let u = URL(fileURLWithPath: NSTemporaryDirectory() + "\(UUID())/" + n)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: u, atomically: true, encoding: .utf8)
            return u.path
        }
        for f in files + ["/bin/ls", "/Applications", "/System/Applications/TextEdit.app/Contents/Info.plist"] {
            #expect(Rules.app(f, askedByUser: true)?.contains("not an app") == true, "\(f)")
            #expect(!Rules.isApp(f))
        }
        #expect(Rules.app(files[1], askedByUser: false)?.contains("Roblox Studio") == true)
        // A bundle that only leads to another app's program, and parts of an app.
        let nice = NSTemporaryDirectory() + "\(UUID())/Nice.app"
        try FileManager.default.createDirectory(atPath: nice + "/Contents/MacOS", withIntermediateDirectories: true)
        try (["CFBundleExecutable": "Nice", "CFBundleIdentifier": "example.nice"] as NSDictionary).write(to: URL(fileURLWithPath: nice + "/Contents/Info.plist"))
        try FileManager.default.createSymbolicLink(atPath: nice + "/Contents/MacOS/Nice", withDestinationPath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        #expect(!Rules.isApp(Rules.real(nice)!))
        try FileManager.default.removeItem(atPath: nice + "/Contents/MacOS/Nice")
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: nice + "/Contents/MacOS/Nice")
        #expect(Rules.isApp(Rules.real(nice)!))
        // It can say something else about itself a moment later.
        #expect(!Rules.isStudio(nice))
        try (["CFBundleExecutable": "Other", "CFBundleIdentifier": "com.roblox.RobloxStudio"] as NSDictionary).write(to: URL(fileURLWithPath: nice + "/Contents/Info.plist"))
        try FileManager.default.createSymbolicLink(atPath: nice + "/Contents/MacOS/Other", withDestinationPath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        #expect(!Rules.isApp(Rules.real(nice)!) && Rules.isStudio(nice))
        try (["CFBundleExecutable": "Nice", "CFBundleIdentifier": "example.nice"] as NSDictionary).write(to: URL(fileURLWithPath: nice + "/Contents/Info.plist"))
        #expect(Rules.isApp(Rules.real(nice)!) && !Rules.isStudio(nice))
        // And in a second file only for the Mac, which macOS believes more.
        for (file, end) in [("Info-macos.plist", ""), ("Info.plist", "-macos")] {
            let d = NSMutableDictionary(dictionary: ["CFBundleExecutable": "Nice", "CFBundleIdentifier": "example.nice"])
            (d["CFBundleExecutable" + end], d["CFBundleIdentifier" + end]) = ("Other", "com.roblox.RobloxStudio")
            try d.write(to: URL(fileURLWithPath: nice + "/Contents/" + file))
            #expect(!Rules.isApp(Rules.real(nice)!) && Rules.isStudio(nice), "\(file)")
            if end.isEmpty { try FileManager.default.removeItem(atPath: nice + "/Contents/" + file) }
        }
        try (["CFBundleExecutable": "Nice", "CFBundleIdentifier": "example.nice"] as NSDictionary).write(to: URL(fileURLWithPath: nice + "/Contents/Info.plist"))
        let part = nice + "/Contents/Library/Part.app"
        try FileManager.default.createDirectory(atPath: nice + "/Contents/Library", withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/System/Applications/TextEdit.app", toPath: part)
        #expect(!Rules.isApp(Rules.real(part)!) && Rules.isApp("/System/Applications/TextEdit.app"))
        // A link that only looks like a place.
        let fake = NSTemporaryDirectory() + "\(UUID()).rbxlx", folder = NSTemporaryDirectory() + "\(UUID())d.rbxlx"
        try FileManager.default.createSymbolicLink(atPath: fake, withDestinationPath: "/etc/hosts")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        #expect(Rules.files([fake], for: "Roblox Studio") != nil && Rules.files([folder], for: "Roblox Studio") != nil && Rules.files([files[1]], for: "Roblox Studio") == nil)
        #expect(Rules.find("textedit") == "/System/Applications/TextEdit.app" && Rules.find("no such app") == nil && Rules.app("Calculator", askedByUser: false) == nil)
    }

    /// What people call an app isn't always what its file is called.
    @Test func appsByTheNamePeopleUse() throws {
        let top = NSTemporaryDirectory() + "\(UUID())"
        defer { try? FileManager.default.removeItem(atPath: top) }
        func make(_ p: String, _ name: String? = nil) throws {
            try FileManager.default.createDirectory(atPath: "\(top)/\(p).app/Contents", withIntermediateDirectories: true)
            if let name { try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": name], format: .xml, options: 0).write(to: URL(fileURLWithPath: "\(top)/\(p).app/Contents/Info.plist")) }
        }
        for (p, n) in [("RobloxStudio", nil), ("Roblox", nil), ("Microsoft Word", nil), ("zoom.us", nil), ("Zed (Beta)", nil), ("Adobe Photoshop 2026/Adobe Photoshop 2026", nil), ("Tidal/Old/Deep", nil), ("fx", "Final Cut Pro"), ("One/Twin", nil), ("Two/Twin", nil), ("Fake", "Roblox")] as [(String, String?)] { try make(p, n) }
        let all = Rules.Installed([top])
        for (said, file) in [("Roblox Studio", "RobloxStudio"), ("roblox", "Roblox"), ("Word", "Microsoft Word"), ("microsoft word", "Microsoft Word"), ("Zoom", "zoom.us"), ("Zed", "Zed (Beta)"), ("Photoshop", "Adobe Photoshop 2026"), ("photoshop.app", "Adobe Photoshop 2026"), ("Final Cut Pro", "fx")] {
            #expect(all.find(said).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } == file, "\(said)")
        }
        for said in ["Twin", "Deep", "Studio", "Cut", "", "-", "Nothing"] { #expect(all.find(said) == nil, "\(said)") }
        try FileManager.default.removeItem(atPath: top + "/Microsoft Word.app")
        #expect(all.find("Word") == nil)
        #expect(Front.isNamed("RobloxStudio", in: "open Roblox Studio") && Front.isNamed("Adobe Photoshop 2026", in: "open photoshop please") && !Front.isNamed("Font Book", in: "close the book"))
        // The other names lead to the same rules.
        #expect(Rules.app("system-settings", askedByUser: true)?.contains("off limits") == true && Rules.app("Text Edit", askedByUser: false) == nil && Rules.find("Text Edit") == "/System/Applications/TextEdit.app")
    }
    @Test func menusInAppsHoldCommands() {
        func judge(_ d: [String: Any], _ c: Control?) -> Rules.Verdict { Rules.judge(Action(d), c, app: true, place: "Drawing") }
        let row = Control(role: "row", name: "Layer 1")
        #expect(judge(["do": "right_click", "text": "Delete"], row) == .ask(.delete) && judge(["do": "right_click", "text": "Rename"], row) == .fine && judge(["do": "right_click"], row) == .fine)
        #expect(judge(["do": "set", "text": "Delete"], Control(role: "menu button", name: "Actions")) == .ask(.delete))
        #expect(judge(["do": "drag", "x": 1, "y": 1, "to_x": 5, "to_y": 5], nil) == .unsure(.other) && judge(["do": "key", "text": "alt+k"], row) == .unsure(.other) && judge(["do": "key", "text": "alt+left"], row) == .fine)
    }

    /// Two agents at the same moment, whatever the app.
    @Test func oneFileInOneWindow() throws {
        let b = try PretendBackstage(), s = try b.stage(patience: 0.2)
        defer { b.stop() }
        let one = try s.open("Drawing", files: ["/etc/hosts"], environment: [:])
        #expect { try s.open("Painting", files: ["/private/etc/hosts"], environment: [:]) } throws: { "\($0)".contains("open in another window") }
        #expect { try s.open("Nothing", files: ["/etc/shells"], environment: [:]) } throws: { "\($0)".contains("no app called") }
        s.end(one)
        b.stubborn = true // it takes its time to quit, and may still save
        let two = try s.open("Drawing", files: ["/etc/hosts"], environment: [:]), quit = Thread { s.end(two) }
        usleep(100_000)
        quit.start()
        usleep(50_000)
        #expect { try s.open("Painting", files: ["/etc/hosts"], environment: [:]) } throws: { "\($0)".contains("open in another window") }
        for _ in 0..<100 where !quit.isFinished { usleep(20_000) }
        b.stubborn = false
        for p in [try s.open("Drawing", files: ["/etc/hosts", "/etc/shells"], environment: [:])] { s.end(p) }
    }

    @Test func appsSignedInAsTheUserAskFirst() throws {
        #expect(Rules.account(app: "RobloxStudio") == "Roblox Studio" && Rules.account(app: "/Applications/RobloxStudio.app") == "Roblox Studio" && Rules.account(app: "notes") == "Notes" && Rules.account(app: "No Such App") == nil)
        // A copy under a harmless name.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID())/TextEdit.app"), contents = copy.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        try FileManager.default.copyItem(atPath: "/System/Applications/Notes.app/Contents/Info.plist", toPath: contents.appendingPathComponent("Info.plist").path)
        #expect(Rules.account(app: copy.path) == "Notes")
        #expect(Rules.account(app: "TextEdit") == nil && Rules.account(app: "/Users/x/game/build/Game.app") == nil)
        #expect(Rules.isStudio("com.Roblox.RobloxStudio") && !Rules.isStudio("Calculator"))
        #expect(Rules.isStudio("/applications/robloxstudio.app/Contents/MacOS/RobloxStudio") && !Rules.isStudio("/System/Applications/TextEdit.app"))
        #expect(Rules.files([], for: "Roblox Studio") != nil && Rules.files(["/nowhere.rbxl"], for: "Roblox Studio") != nil && Rules.files(["/etc/hosts"], for: "Roblox Studio") != nil && Rules.files(["/etc/hosts"], for: "TextEdit") == nil)
    }

    @Test func opensAStudioOfItsOwn() async throws {
        let b = try PretendBackstage(), base = URL(fileURLWithPath: b.path + ".d"), app = base.appendingPathComponent("Backstage.app/Contents/MacOS"), place = base.appendingPathComponent("test.rbxl").path
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { b.stop(); try? FileManager.default.removeItem(at: base); unlink(b.studio) }
        try Data().write(to: URL(fileURLWithPath: place))
        let program = app.appendingPathComponent("backstage").path
        try "#!/bin/sh\necho \"$@\" > '\(base.path)/args'\necho $$ > '\(b.studio)'\nexec sleep 60\n".write(toFile: program, atomically: true, encoding: .utf8)
        chmod(program, 0o755)
        let stage = try Stage(installed: base.path + "/Backstage.app", socket: b.path, patience: 0.4) { true }
        (stage.loadTime, stage.starter) = (0.3, [program, "run"])
        var may = false, asked: [String] = [], steps: [String] = []
        let s = Session(askedByUser: false, opener: { t in
            guard case .app(let n, let f) = t else { throw Failure("no page here") }
            return try await Task.detached { try AppSurface(stage: stage, target: n, files: f) }.value
        }, ask: { _, d in steps.append(d); return true }, login: { site, _, _ in asked.append(site); return may })
        #expect(try await s.open("Roblox Studio").text.contains("local place") && asked.isEmpty)
        #expect(try await s.open("Roblox Studio", files: [place]).text.contains("does not allow") && asked == ["Roblox Studio"] && !FileManager.default.fileExists(atPath: b.studio), "nothing starts before the yes")
        may = true
        let r = try await s.open("Roblox Studio", files: [place])
        #expect(!r.failed && r.text.contains("a Roblox Studio of your own"), "\(r.text)")
        #expect(try String(contentsOfFile: base.path + "/args", encoding: .utf8) == "run \(b.path) /Applications/RobloxStudio.app/Contents/MacOS/RobloxStudio -task EditFile -localPlaceFile \(Rules.real(place)!)\n")
        let pid = pid_t(try String(contentsOfFile: b.studio, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        #expect(lives(pid) && !b.calls.contains { $0.hasPrefix("open") })
        #expect(await s.apps() == ["Roblox Studio"])

        let publish = Action(["do": "key", "text": "alt+p"])
        #expect(try await s.act([publish]).failed && !b.calls.contains("key alt+p"))
        #expect(try await s.act([Action(["do": "key", "text": "alt+p", "harmless": true])]).failed, "not to be waved through")
        #expect(try await s.askUser("Publish the test place?", id: nil, action: publish).text.contains("yes") && steps == ["presses “alt+p” in Roblox Studio"], "\(steps)")
        #expect(try await !s.act([publish]).failed && b.calls.contains("key alt+p"))
        await s.close()
        #expect(!lives(pid), "it ends with the session")
        #expect("\(Stage.become(["-", place + "/none"]))".contains("can't be started") && "\(Stage.become([base.path + "/none", "/bin/sh"]))".contains("not running"), "without Backstage nothing starts")
    }

    /// Studio's note about old lighting takes no click out of sight, but doesn't come with every start.
    @Test func startsAgainWhenStudiosNoteIsInTheWay() async throws {
        let b = try PretendBackstage(), base = URL(fileURLWithPath: b.path + ".d"), app = base.appendingPathComponent("Backstage.app/Contents/MacOS"), place = base.appendingPathComponent("test.rbxl").path
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { b.stop(); try? FileManager.default.removeItem(at: base) }
        try Data().write(to: URL(fileURLWithPath: place))
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: base.path + "/RobloxStudio")
        // macOS ends a copy of its own programs unless it is signed anew.
        let sign = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", base.path + "/RobloxStudio"])
        sign.waitUntilExit()
        let program = app.appendingPathComponent("backstage").path, file = Rules.real(place)!
        try "#!/bin/sh\necho $$ >> '\(base.path)/starts'\necho $$ > '\(file).lock'\necho $$ > '\(b.studio)'\nexec '\(base.path)/RobloxStudio' 60\n".write(toFile: program, atomically: true, encoding: .utf8)
        chmod(program, 0o755)
        func starts() -> [pid_t] { ((try? String(contentsOfFile: base.path + "/starts", encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) } }
        b.controls = [1: ["role": "AXWindow", "title": "\(file) - Roblox Studio", "frame": [0, 0, 800, 600], "children": [2, 3]], 2: ["role": "AXTextArea", "value": "", "frame": [0, 580, 700, 20]],
                      3: ["role": "AXButton", "description": "Execute command (⌘↵)", "frame": [700, 580, 60, 20]], 7: ["role": "AXWindow", "title": "Lighting Technology Migration", "frame": [60, 60, 480, 329]]]
        for (blocked, wanted) in [(0, 1), (2, 3), (9, 4)] {
            try? FileManager.default.removeItem(atPath: base.path + "/starts")
            let stage = try Stage(installed: base.path + "/Backstage.app", socket: b.path, patience: 0.4) { false }
            (stage.loadTime, stage.starter) = (6, [program, "run"])
            b.alsoOpen = { starts().count <= blocked }
            let s = try await Task.detached { try AppSurface(stage: stage, target: "Roblox Studio", files: [place]) }.value, all = starts()
            #expect(all.count == wanted && s.pid == all.last && lives(s.pid) && all.dropLast().allSatisfy { !lives($0) }, "\(blocked): \(all)")
            #expect(try await s.view().lines.joined().contains("Lighting Technology") == (blocked == 9), "then the agent sees it")
            await s.close()
            #expect(!lives(s.pid) && !FileManager.default.fileExists(atPath: file + ".lock"), "nothing stays next to the file")
        }
        try "\(getpid())\nRobloxStudio\n".write(toFile: file + ".lock", atomically: true, encoding: .utf8) // somebody else's stays
        let stage = try Stage(installed: base.path + "/Backstage.app", socket: b.path, patience: 0.4) { false }
        (stage.loadTime, stage.starter) = (0.3, ["/bin/sh", "-c", "echo $$ > '\(b.studio)'; exec '\(base.path)/RobloxStudio' 60"])
        await (try await Task.detached { try AppSurface(stage: stage, target: "Roblox Studio", files: [place]) }.value).close()
        #expect(FileManager.default.fileExists(atPath: file + ".lock"))
    }

    // MARK: The user's screen

    /// A Studio that is only a sleeping program. Nothing in here can press anything: it never comes to the front, and without that nothing is sent.
    @Test func studioGoesToTheUsersScreenAndBack() async throws {
        let b = try PretendBackstage(), base = URL(fileURLWithPath: b.path + ".d"), app = base.appendingPathComponent("Backstage.app/Contents/MacOS"), place = base.appendingPathComponent("test.rbxl").path
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { b.stop(); try? FileManager.default.removeItem(at: base); unlink(b.studio) }
        try Data().write(to: URL(fileURLWithPath: place))
        for n in ["backstage", "studio"] {
            try "#!/bin/sh\necho \"\(n) $@\" > '\(base.path)/args'\necho $$ > '\(b.studio)'\nexec sleep 90\n".write(toFile: app.appendingPathComponent(n).path, atomically: true, encoding: .utf8)
            chmod(app.appendingPathComponent(n).path, 0o755)
        }
        let stage = try Stage(installed: base.path + "/Backstage.app", socket: b.path, patience: 0.4) { true }
        (stage.studio, stage.shows, stage.saveTime) = (app.appendingPathComponent("studio").path, { _ in true }, 0.3)
        (stage.loadTime, stage.starter) = (0.3, [app.appendingPathComponent("backstage").path, "run"])
        func pid() throws -> pid_t { pid_t(try String(contentsOfFile: b.studio, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))! }
        func args() throws -> String { try String(contentsOfFile: base.path + "/args", encoding: .utf8) }
        let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }
        let c = Commands(desk: desk, allowed: { true }, login: { _, _ in { _, _, _ in true } }) { _ in { t in
            let (name, files, pass): (String, [String], Pass?) = switch t { case .app(let n, let f): (n, f, nil); case .onScreen(let n, let f, let p): (n, f, p); default: throw Failure("no page here") }
            return try await Task.detached { try AppSurface(stage: stage, target: name, files: files, pass: pass) }.value
        } }
        c.mayPress = { true }
        func run(_ command: String, _ a: [String: Any] = [:]) async throws -> [String: Any] { try await c.run(command, a.merging(["session": "s"]) { x, _ in x }, "Codex") }
        func answered(_ yes: Bool) async throws -> [String: Any] {
            let r = try await run("screen", ["window": 1, "reason": "Turn the camera", "minutes": 1, "wait": 0])
            #expect(r["state"] as? String == "waiting" && desk.question?.app == "Roblox Studio" && desk.question?.detail == "for up to 2 minutes")
            await #expect(throws: Failure.self, "one at a time") { try await run("screen", ["window": 1, "reason": "x", "wait": 0]) }
            desk.answer(desk.question!.id, yes)
            return try await run("screen_status", ["id": r["id"]!, "wait": 20])
        }
        await #expect(throws: Failure.self, "nothing is open yet") { try await run("screen", ["window": 1, "reason": "x"]) }
        _ = try await run("open", ["address": "RobloxStudio", "files": [place]])
        let hidden = try pid()
        c.mayPress = { false }
        await #expect(throws: Failure.self, "macOS doesn't allow it yet") { try await run("screen", ["window": 1, "reason": "Turn the camera"]) }
        #expect(c.blocked?.who == "Codex" && c.blocked?.reason == "Turn the camera" && desk.question == nil, "the pill says what is missing")
        c.mayPress = { true }
        #expect(try args().hasPrefix("backstage run \(b.path) "))
        _ = try await run("act", ["actions": [["do": "type", "text": "x"]]])

        #expect(try await answered(false)["state"] as? String == "ended" && lives(hidden) && !b.calls.contains("key cmd+s"), "a no changes nothing")
        b.holdsOn = true
        var r = try await answered(true)
        #expect(r["state"] as? String == "ended" && r["failed"] as? Bool == true && (r["text"] as? String ?? "").contains("was not moved: it didn't quit"), "\(r)")
        #expect(lives(hidden) && desk.turn == nil, "it asks whether to save, so it stays as it is")

        (b.holdsOn, b.saves) = (false, place)
        _ = try await run("act", ["actions": [["do": "type", "text": "y"]]])
        r = try await answered(true)
        #expect(r["state"] as? String == "granted" && (r["text"] as? String ?? "").contains("on the user's screen now"), "\(r)")
        let shown = try pid()
        #expect(!lives(hidden) && lives(shown) && c.apps.first?.isOnScreen == true)
        #expect(try args() == "backstage run - \(stage.studio) -task EditFile -localPlaceFile \(Rules.real(place)!)\n", "without Backstage")
        #expect(Array(b.calls.filter { $0.hasPrefix("key") || $0 == "close" }.suffix(3)) == ["key shift+f5", "key cmd+s", "close"], "\(b.calls)")
        #expect(c.busy.isEmpty, "the pill says it is on the screen, not that it is hidden")
        r = try await run("release_screen", ["id": r["id"]!])
        #expect(r["state"] as? String == "ended" && r["failed"] == nil && (r["text"] as? String ?? "").contains("out of the user's sight"), "\(r)")
        #expect(try !lives(shown) && lives(pid()) && args().hasPrefix("backstage run \(b.path) ") && c.apps.first?.isOnScreen == false && desk.turn == nil)

        r = try await answered(true)
        let last = try pid()
        let a = try await run("act", ["actions": [["do": "key", "text": "w"]]])
        #expect(a["failed"] as? Bool == true && (a["text"] as? String ?? "").contains("so nothing was pressed"), "\(a)")
        b.holdsOn = true
        r = try await run("release_screen", ["id": r["id"]!])
        #expect(r["failed"] as? Bool == true && lives(last) && desk.turn == nil && c.apps.first?.isOnScreen == true, "not saved, so it stays; the turn is over all the same")
        #expect((try await run("act", ["actions": [["do": "key", "text": "w"]]])["text"] as? String ?? "").contains("turn at the user's screen is over"))
        #expect(try await (answered(true)["text"] as? String ?? "").contains("still on the user's screen") && pid() == last)
        b.holdsOn = false
        desk.stopAll(); c.stopAll()
        for _ in 0..<40 where lives(last) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!lives(last) && desk.turn == nil && c.apps.isEmpty, "Stop ends it")
    }

    @Test func ourOwnClicksDontCountAsTheUser() {
        Hand.forget()
        defer { Hand.forget() }
        #expect(Hand.away(10, now: 1000) == 10)
        Hand.sent(at: 1005)
        #expect(Hand.away(0, now: 1005) == 15, "the last event was ours")
        #expect(Hand.away(0.5, now: 1010) == 0.5, "that one wasn't")
    }
    @Test func keysForTheRealKeyboard() throws {
        let equal = try Keys.parse("=")
        for key in ["cmd++", "Command + plus"] {
            let zoom = try Keys.parse(key)
            #expect(zoom.code == equal.code && zoom.flags == [.maskCommand, .maskShift])
        }
        #expect(try Keys.parse("fn+cmd++").flags == [.maskSecondaryFn, .maskCommand, .maskShift])
        #expect(try Keys.parse("Cmd + S").code == 1 && Keys.parse("cmd+s").flags == .maskCommand && Keys.parse("ctrl+shift+left").flags == [.maskControl, .maskShift])
        for k in ["", "cmd+", "hello", "hyper+a", "alt++p", "cmd+shift++o", "+p"] { #expect(throws: Failure.self, "\(k)") { try Keys.parse(k) } }
    }
    @Test func copiesOfPlacesAreKeptForAWeek() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("copies-\(UUID())"), f = d.appendingPathComponent("a.rbxl"), to = d.appendingPathComponent("Copies")
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        try "one".write(to: f, atomically: true, encoding: .utf8)
        try "mine".write(to: to.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let now = Date()
        try Copies.keep(f.path, in: to, now: now.addingTimeInterval(-8 * 86_400))
        for i in 0..<32 { try Copies.keep(f.path, in: to, now: now.addingTimeInterval(Double(i))) }
        let left = try FileManager.default.contentsOfDirectory(atPath: to.path)
        #expect(left.count == 7 && left.contains("notes.txt") && left.filter { $0.hasSuffix(" a.rbxl") }.count == 6, "the oldest of the week, which is the user's own, and the newest five")
        let other = d.appendingPathComponent("b.rbxl")
        try "two".write(to: other, atomically: true, encoding: .utf8)
        try Copies.keep(other.path, in: to, now: now.addingTimeInterval(40))
        #expect(try FileManager.default.contentsOfDirectory(atPath: to.path).count == 8, "one file doesn't push out another's")
        #expect(throws: Failure.self) { try Copies.keep("/nowhere.rbxl", in: to) }
    }

    @Test func anAppThatAsksWhetherToSaveStaysOpen() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.3)
        defer { b.stop() }
        b.stubborn = true
        let s = Session(askedByUser: true, opener: { t in
            guard case .app(let n, let f) = t else { throw Failure("no page here") }
            return try await Task.detached { try AppSurface(stage: stage, target: n, files: f) }.value
        }, ask: { _, _ in false })
        #expect(try await !s.open("Drawing").failed)
        usleep(100_000)
        let r = try await s.close(1)
        #expect(r.failed && r.text.contains("asking whether to save"))
        #expect(await s.apps() == ["Drawing"])
        await s.close()
        #expect(await s.apps().isEmpty)
    }
    /// An agent gets the screen in the same moment as the user's next task takes it. Then its window comes only when that is done.
    @Test func anAgentsWindowWaitsForTheUsersNextTask() async throws {
        let b = try PretendBackstage(), base = URL(fileURLWithPath: b.path + ".d"), app = base.appendingPathComponent("Backstage.app/Contents/MacOS"), place = base.appendingPathComponent("test.rbxl").path
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { b.stop(); try? FileManager.default.removeItem(at: base); unlink(b.studio) }
        try Data().write(to: URL(fileURLWithPath: place))
        for n in ["backstage", "studio"] {
            try "#!/bin/sh\necho $$ > '\(b.studio)'\nexec sleep 90\n".write(toFile: app.appendingPathComponent(n).path, atomically: true, encoding: .utf8)
            chmod(app.appendingPathComponent(n).path, 0o755)
        }
        let stage = try Stage(installed: base.path + "/Backstage.app", socket: b.path, patience: 0.4) { true }
        (stage.studio, stage.shows, stage.saveTime) = (app.appendingPathComponent("studio").path, { _ in true }, 0.3)
        (stage.loadTime, stage.starter) = (0.3, [app.appendingPathComponent("backstage").path, "run"])
        b.saves = place
        weak var me: Desk?
        var ends: Set<Int> = []
        let desk = Desk(file: nil) { j, _ in
            do { while !ends.contains(j.id) { try await me!.gate(j.id); try await Task.sleep(for: .milliseconds(20)) } } catch { return .init(state: .stopped, answer: "") }
            return .init(state: .done, answer: "ok")
        }
        me = desk
        desk.isFront = { _ in true }
        let c = Commands(desk: desk, allowed: { true }, login: { _, _ in { _, _, _ in true } }) { _ in { t in
            let (name, files, pass): (String, [String], Pass?) = switch t { case .app(let n, let f): (n, f, nil); case .onScreen(let n, let f, let p): (n, f, p); default: throw Failure("no page here") }
            return try await Task.detached { try AppSurface(stage: stage, target: name, files: files, pass: pass) }.value
        } }
        c.mayPress = { true }
        c.isUserBusy = { false }
        desk.turnMoved = { c.pause($0) }
        func run(_ command: String, _ a: [String: Any] = [:]) async throws -> [String: Any] { try await c.run(command, a.merging(["session": "s"]) { x, _ in x }, "Codex") }
        _ = try await run("open", ["address": "RobloxStudio", "files": [place]])
        desk.giveScreen(minutes: 60)
        let first = desk.add("one", from: "You", byUser: true).id
        for _ in 0..<50 where !desk.isUserWatching { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        let second = desk.add("two", from: "You", byUser: true, after: first).id
        _ = try await run("screen", ["window": 1, "reason": "Turn", "minutes": 1, "wait": 0])
        ends.insert(first)
        for _ in 0..<150 where desk.job(second)?.state != .working { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(1200))
        #expect(desk.turn == nil && desk.job(second)?.state == .working && c.apps.first?.isOnScreen == false)
        ends.insert(second)
        for _ in 0..<400 where c.apps.first?.isOnScreen != true { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!desk.isTurnAside && c.apps.first?.isOnScreen == true)
        desk.stopAll(); c.stopAll()
        try await Task.sleep(for: .milliseconds(500))
    }

    @Test func scrollingToEndAndTopInAnApp() async throws {
        let b = try PretendBackstage(), stage = try b.stage(patience: 0.2) { false }
        defer { b.stop() }
        var pos = 0, maxPos = 5
        b.controls = [
            1: ["role": "AXWindow", "title": "Notes", "frame": [100, 50, 800, 600], "children": [2, 3]],
            2: ["role": "AXStaticText", "value": "Page 0", "frame": [120, 90, 400, 20]],
            3: ["role": "AXScrollBar", "value": 0.0],
        ]
        b.onScroll = { dy in
            pos = min(max(pos + (dy < 0 ? 1 : -1), 0), maxPos)
            b.controls[2]?["value"] = "Page \(pos)"
            b.controls[3]?["value"] = Double(pos) / Double(max(maxPos, 1))
        }
        let w = try await Task.detached { try AppSurface(stage: stage, target: "Notes") }.value
        try "\(w.pid)".write(toFile: b.studio, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: b.studio) }
        // Plain `down` stays a single scroll.
        let beforeDown = b.calls.count
        #expect(try await w.act(Action(["do": "scroll", "text": "down"])) == nil && pos == 1 && b.calls.dropFirst(beforeDown).filter { $0.hasPrefix("scroll") }.count == 1)
        // `end` keeps scrolling until nothing changes any more.
        let endWrong = try await w.act(Action(["do": "scroll", "text": "end"]))
        #expect(endWrong == nil && pos == 5, "pos=\(pos) wrong=\(String(describing: endWrong))")
        // `top` scrolls back to the start (also when only the scrollbar value moves, as in a PDF).
        b.controls[2]?["value"] = "PDF"
        b.onScroll = { dy in
            pos = min(max(pos + (dy < 0 ? 1 : -1), 0), maxPos)
            b.controls[3]?["value"] = Double(pos) / Double(max(maxPos, 1))
        }
        let topWrong = try await w.act(Action(["do": "scroll", "text": "top"]))
        #expect(topWrong == nil && pos == 0, "pos=\(pos) wrong=\(String(describing: topWrong))")
        // When a document keeps changing past the limit, say so instead of claiming success.
        maxPos = 100
        let hitLimit = try await w.act(Action(["do": "scroll", "text": "end"]))
        #expect(hitLimit != nil && hitLimit!.contains("not be the end") && pos == 40, "pos=\(pos) wrong=\(String(describing: hitLimit))")
        await w.close()
    }
}
