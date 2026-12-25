@testable import AgentCore
@testable import understudy
import AppKit
import Testing

@MainActor @Suite struct WindowTests {
    private let ask = Card(kind: .ask, title: "Codex needs your OK", text: "Send it?", detail: "Allow presses “Send now”.", buttons: [.init(title: "Allow", tag: .yes(7), strong: true), .init(title: "Don’t allow", tag: .no(7))])
    private func all<T: NSView>(_ v: NSView, _: T.Type = T.self) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap { all($0, T.self) } }
    private func button(_ t: String, _ v: NSView) -> ShapeButton? { all(v, ShapeButton.self).first { $0.title == t } }
    private func make(_ p: Page, _ run: @escaping (Page.Tag) -> Void = { _ in }) -> PageView {
        _ = NSApplication.shared
        let v = PageView(run)
        v.frame = NSRect(x: 0, y: 0, width: 780, height: 680)
        v.show(p)
        v.layoutSubtreeIfNeeded()
        return v
    }

    @Test func aYesWaitsWhenItAppearsAndWhenItMoves() async throws {
        var pressed: [Page.Tag] = []
        let v = make(Page(title: "One thing needs you", asks: [ask])) { pressed.append($0) }, yes = try #require(button("Allow", v))
        #expect(yes.isYes && !yes.isEnabled && button("Don’t allow", v)?.isEnabled == true, "only the yes waits")
        #expect(yes.refusesFirstResponder && yes.keyEquivalent.isEmpty && !yes.acceptsFirstMouse(for: nil), "no key and no click that brings the window forward")
        try press(yes)
        #expect(pressed.isEmpty)
        try await Task.sleep(for: .seconds(0.9))
        #expect(yes.isEnabled)
        v.show(Page(title: "One thing needs you", asks: [ask], parts: [.init(title: "Now", rows: [.init(id: "a", title: "x")])]))
        #expect(button("Allow", v) === yes && yes.isEnabled, "something below it changes nothing")
        var other = ask
        other = Card(kind: .ask, title: other.title, text: "Another one?", buttons: [.init(title: "Allow", tag: .yes(8), strong: true)])
        v.show(Page(title: "2 things need you", asks: [other, ask]))
        #expect(all(v, ShapeButton.self).filter(\.isYes).allSatisfy { !$0.isEnabled }, "the new one, and the old one has moved")
        try await Task.sleep(for: .seconds(0.9))
        yes.performClick(nil)
        #expect(pressed.isEmpty, "a program that presses it")
        try press(yes)
        #expect(pressed == [.card(.yes(7))])
        v.hold()
        #expect(!yes.isEnabled, "the window came to the front")
    }
    @Test func aQuestionComesWithItsPicture() throws {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        var c = ask
        c.picture = image.tiffRepresentation
        #expect(all(make(Page(title: "x", asks: [c])), NSImageView.self).contains { $0.accessibilityLabel()?.contains("hidden page") == true })
    }
    /// What is shown changes in place, so that nothing jumps away under the pointer or loses the keyboard.
    @Test func rowsStay() throws {
        var pressed: [Page.Tag] = []
        func page(_ status: String, _ acts: [Page.Act]) -> Page { Page(title: "x", parts: [.init(title: "Now", rows: [.init(id: "task 1", mark: .working, title: "Compare", text: status, acts: acts, whole: "All of it")])]) }
        let stop = Page.Act(title: "Stop", tag: .card(.stop(1))), v = make(page("one", [stop])) { pressed.append($0) }, b = try #require(button("Stop", v))
        let w = NSWindow(contentRect: v.frame, styleMask: [.titled], backing: .buffered, defer: true) // never shown
        w.isReleasedWhenClosed = false
        w.contentView = v
        #expect(w.makeFirstResponder(b))
        v.show(page("two", [stop]))
        #expect(w.firstResponder === b, "the keyboard stays where it is")
        #expect(button("Stop", v) === b && all(v, NSTextField.self).contains { $0.stringValue == "two" })
        b.performClick(nil)
        #expect(pressed == [.card(.stop(1))])
        func whole() -> Bool { all(v, NSTextField.self).contains { $0.stringValue == "All of it" && !$0.isHiddenOrHasHiddenAncestor } }
        #expect(!whole())
        button("Details", v)?.performClick(nil)
        #expect(whole() && button("Less", v) != nil)
        v.show(page("three", [stop]))
        #expect(whole(), "stays open")
    }
    @Test func aChoiceOnlyRunsTheOther() throws {
        var pressed: [Page.Tag] = []
        let v = make(Page(title: "x", parts: [.init(title: "y", rows: [.init(id: "m", title: "Microphone", choice: [.init(title: "Allow", tag: .microphone(true)), .init(title: "Off", tag: .microphone(false))], chosen: 0)])])) { pressed.append($0) }
        button("Allow", v)?.performClick(nil)
        #expect(pressed.isEmpty)
        button("Off", v)?.performClick(nil)
        #expect(pressed == [.microphone(false)])
    }
    /// Less can be allowed by whoever presses, more only by the user's own hand.
    @Test func whatGivesMoreNeedsTheirHand() throws {
        var pressed: [Page.Tag] = []
        let v = make(Page(title: "x", parts: [.init(title: "y", rows: [.init(id: "a", title: "Away", choice: [.init(title: "Allow", tag: .away(true)), .init(title: "Wait for me", tag: .away(false))], chosen: 1)])])) { pressed.append($0) }
        button("Allow", v)?.performClick(nil)
        try press(button("Allow", v), from: 4711)
        #expect(pressed.isEmpty)
        try press(button("Allow", v), isHeld: false)
        #expect(pressed == [.away(true)], "the keyboard is fine here")
        #expect([.apps(true), .agents(true), .microphone(true), .screen(5), .listensFor(60), .key].allSatisfy { Page.Act(title: "", tag: $0).gives } && [.apps(false), .screen(0), .away(false), .again(1)].allSatisfy { !Page.Act(title: "", tag: $0).gives })
    }
    @Test func conversations() throws {
        let r = try #require(Conversations.row("Talk Back, Thursday\n\n10:02:13  Person 1: What is it: a dog?\n10:02:15  Understudy (Claude Haiku): A cat.\n10:02:16  (Task: find a dog)\n10:02:22  (End of the call)\n", "2026-01-23 10.02.11.txt"))
        #expect(r.title == "What is it: a dog?" && r.whole == "You: What is it: a dog?\n\(Home.name): A cat." && r.text.contains("23") && !r.text.contains("people"))
        #expect(Conversations.row("Talk Back\n\n10:02:13  Person 1: a\n10:02:14  Someone: b\n10:02:15  Talk Back (this Mac): c", "x")?.whole == "Person 1: a\nSomeone: b\n\(Home.name): c")
        #expect(Conversations.row("Talk Back\n\n10:02:13  (End of the call)\n", "x") == nil)
        let f = FileManager.default.temporaryDirectory.appending(path: "us-talks-\(UUID().uuidString)/in")
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
        try "Talk Back\n\n10:02:13  Person 1: hello\n".write(to: f.appending(path: "2026-01-23 10.02.11.txt"), atomically: true, encoding: .utf8)
        let out = f.deletingLastPathComponent().appending(path: "other.txt")
        try "x".write(to: out, atomically: true, encoding: .utf8)
        let c = Conversations(f)
        #expect(c.page().parts[0].rows.map(\.title) == ["hello"])
        c.delete("../other.txt")
        #expect(FileManager.default.fileExists(atPath: out.path))
        // A pipe would hold up everything, and a link could lead anywhere.
        #expect(mkfifo(f.appending(path: "2026-01-23 11.00.00.txt").path, 0o600) == 0)
        try FileManager.default.createSymbolicLink(at: f.appending(path: "2026-01-23 12.00.00.txt"), withDestinationURL: URL(fileURLWithPath: "/dev/zero"))
        #expect(c.page().parts[0].rows.count == 1)
    }
    /// Saving a key clears the clipboard only while it still holds that key.
    @Test func clipboardClearedOnlyWhenHoldingSavedKey() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let key = "sk-" + "ant-" + String(repeating: "x", count: 24)
        pb.clearContents(); pb.setString("  \(key)\n", forType: .string)
        Engine.clearClipboard(holding: key, on: pb)
        #expect(pb.string(forType: .string) == nil)
        pb.clearContents(); pb.setString("something else", forType: .string)
        Engine.clearClipboard(holding: key, on: pb)
        #expect(pb.string(forType: .string) == "something else")
    }
    /// With a folder of its own, because the engine would otherwise be the user's.
    @Test(.enabled(if: Home.test != nil)) func takingEverythingBack() throws {
        let e = Engine()
        e.logins.allow("Notes" + Logins.app)
        e.desk.giveScreen(minutes: 60)
        e.settings.apps = true
        #expect(e.desk.isScreenOpen)
        e.takeEverythingBack()
        #expect(e.logins.sites.isEmpty && !e.desk.isScreenOpen && e.settings.apps, "asked for again, and not switched off")
        let done = e.home([]), access = e.access()
        #expect(done.title == "Nothing is going on" && access.parts.count == 4 && access.parts[0].rows.map(\.id).prefix(2) == ["microphone", "screen"])
        #expect(e.home([ask]).title == "One thing needs you")
        var j = Job(id: 1, goal: "x", from: "You", byUser: true)
        (j.state, j.answer) = (.failed, "It didn't work: no page.")
        #expect(Engine.over(j).text == "It didn't work: no page.")
        j.answer = "The page is gone."
        #expect(Engine.over(j).text == "Didn’t work. The page is gone.")
    }
    @Test(.enabled(if: Home.test != nil)) func whatWasCutOffIsOneCard() throws {
        let f = Home.file("tasks.json")
        defer { try? FileManager.default.removeItem(at: f) }
        for n in 1...2 {
            try JSONEncoder().encode((1...n).map { i in var j = Job(id: i, goal: "find a train to City \(i)", from: "You", byUser: true); (j.state, j.started) = (.working, Date()); return j }).write(to: f)
            let e = Engine(), c = try #require(e.cards(unread: [Out.cutOff]).first)
            #expect(c.title == (n == 1 ? "A task was cut off" : "2 tasks were cut off") && c.text.contains("City \(n)") && c.buttons.map(\.tag) == [.furtherCutOff, .dismiss(Out.cutOff)])
            #expect(e.cards(unread: []).isEmpty, "✕, a click elsewhere, or its time is over")
        }
    }
    @Test(.enabled(if: Home.test != nil)) func whatItMayCost() async throws {
        // What is spent here would count on in the next run of the same day.
        let f = Home.file("spending.json")
        try? FileManager.default.removeItem(at: f)
        defer { try? FileManager.default.removeItem(at: f) }
        let e = Engine()
        func rows() -> [Page.Row] { e.options(shortcutWorks: true, spent: .init(month: 3.2, day: 0.5)).parts.first!.rows }
        e.settings.dayLimit = 2
        // A private copy has no key, and then that is the first thing to do.
        #expect(rows().map(\.id) == ["claude key", "spent", "day", "month"] && rows()[0].acts.map(\.tag) == [.key] && rows()[1].title == "$3.20 so far this month, $0.50 of it today")
        let list = try #require(rows()[2].list)
        #expect(list.title == "$2" && list.acts[list.now!].tag == .dayLimit(2) && list.acts.allSatisfy(\.gives), "an agent's click raises no limit")
        // One that was written into the file by hand is in the list too.
        e.settings.monthLimit = 77
        #expect(rows()[3].list?.title == "$77" && rows()[3].list?.now == 3 && Settings.load().monthLimit == 77)
        await e.purse.add(2.5)
        for _ in 0..<50 { if (try? await e.purse.check()) == nil { break }; try await Task.sleep(for: .milliseconds(20)) }
        await #expect(throws: Failure.self) { try await e.purse.check() }
        (e.settings.dayLimit, e.settings.monthLimit) = (10, 150)
        for _ in 0..<50 { if (try? await e.purse.check()) != nil { break }; try await Task.sleep(for: .milliseconds(20)) }
        try await e.purse.check()
    }
}
