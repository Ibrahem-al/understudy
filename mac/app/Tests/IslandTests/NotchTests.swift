@testable import understudy
import AgentCore
import AppKit
import Testing

/// Nothing here is ever put on the screen.
@MainActor @Suite struct NotchTests {
    /// A Mac with a notch 59 points wide and 40 high, and a menu bar of 45.
    private let mac = Perch(frame: NSRect(x: 0, y: 0, width: 1736, height: 1133), visible: NSRect(x: 0, y: 93, width: 1736, height: 995), left: NSRect(x: 0, y: 1093, width: 838.5, height: 40), right: NSRect(x: 897.5, y: 1093, width: 838.5, height: 40))

    @Test func whatComesByItselfCoversNoMenu() {
        #expect(mac.notch == 59 && mac.middle == 868 && mac.bar == 45)
        let r = mac.below(NSSize(width: 560, height: 200))
        #expect(r.maxY == 1088 && r.midX == 868, "it begins where the menu bar ends")
        for flare in [0, Neck.flare] { let n = Neck.frame(mac, flare: flare); #expect(n.minY == 1088 && n.maxY == 1133 && n.midX == 868 && n.width == 59 + 2 * flare) }
        #expect(mac.hanging(NSSize(width: 560, height: 200)).maxY == 1133)
    }
    @Test func aScreenWithoutANotch() {
        let p = Perch(frame: NSRect(x: 1736, y: 200, width: 1920, height: 1080), visible: NSRect(x: 1736, y: 200, width: 1920, height: 1050))
        #expect(p.notch == 0 && p.bar == 30 && p.middle == 2696 && p.below(NSSize(width: 100, height: 24)).maxY == 1250)
        #expect(Perch(frame: NSRect(x: 0, y: 0, width: 800, height: 600), visible: NSRect(x: 0, y: 0, width: 800, height: 600)).bar == 0, "the menu bar hides itself")
    }
    private func buttons(_ v: NSView) -> [NSButton] { (v as? NSButton).map { [$0] } ?? v.subviews.flatMap(buttons) }
    private let ask = Card(kind: .ask, title: "Codex needs your OK", text: "Send it?", detail: "Allow presses “Send” on a.example.", buttons: [.init(title: "Allow", tag: .yes(1), strong: true), .init(title: "Don’t allow", tag: .no(1))])

    /// A click that was on its way when the question came up isn't a yes, and something new next to the question doesn't swallow one.
    @Test func allowWorksAfterAMoment() async throws {
        _ = NSApplication.shared
        let p = Pill(), v = p.build([ask]), allow = try #require(buttons(v).first { $0.title == "Allow" }), no = try #require(buttons(v).first { $0.title == "Don’t allow" })
        var pressed: [Card.Tag] = []
        p.pressed = { pressed.append($0) }
        #expect(!allow.isEnabled && no.isEnabled && allow.acceptsFirstMouse(for: nil) && allow.refusesFirstResponder)
        try press(allow)
        #expect(pressed.isEmpty)
        try await Task.sleep(for: .milliseconds(900))
        let both = p.build([ask, Card(kind: .hidden, title: "Claude is working, hidden", text: "x", count: 2)])
        #expect(buttons(both).contains { $0 === allow } && allow.isEnabled)
        // A program that presses it, by a click or through Accessibility, says nothing for the user.
        allow.performClick(nil)
        try press(allow, from: 4711)
        try press(allow, isHeld: false)
        #expect(!allow.accessibilityPerformPress() || pressed.isEmpty)
        #expect(pressed.isEmpty)
        try press(allow)
        #expect(pressed == [.yes(1)])
        var other = ask
        other.picture = Data()
        #expect(try #require(buttons(p.build([other])).first { $0.title == "Allow" }).isEnabled == false, "another question waits again")
    }
    /// The box closes or changes its size, and the question moves under the pointer.
    @Test func aYesThatMovesWaitsAgain() async throws {
        _ = NSApplication.shared
        let p = Pill(), v = p.build([ask]), allow = try #require(buttons(v).first { $0.title == "Allow" }), no = try #require(buttons(v).first { $0.title == "Don’t allow" })
        v.frame.size = v.fittingSize
        p.settle(v, at: NSPoint(x: 588, y: 400))
        try await Task.sleep(for: .milliseconds(900))
        p.settle(v, at: NSPoint(x: 588, y: 400))
        #expect(allow.isEnabled, "it is where it was")
        p.settle(v, at: NSPoint(x: 588, y: 740))
        #expect(!allow.isEnabled && no.isEnabled)
        try await Task.sleep(for: .milliseconds(400))
        p.settle(v, at: NSPoint(x: 588, y: 700))
        try await Task.sleep(for: .milliseconds(500))
        #expect(!allow.isEnabled, "from the last time it moved")
        try await Task.sleep(for: .milliseconds(500))
        #expect(allow.isEnabled)
    }
    /// The open box can be high, but the buttons are at the lower end of the question.
    @Test func theButtonsStayOnTheScreen() {
        let size = NSSize(width: 560, height: 420)
        #expect(mac.under(NSRect(x: 588, y: 933, width: 560, height: 200), size) == NSRect(x: 588, y: 505, width: 560, height: 420))
        #expect(mac.under(NSRect(x: 588, y: 373, width: 560, height: 760), size).minY == 8, "over a part of the box")
        #expect(mac.under(NSRect(x: 588, y: 373, width: 560, height: 760), NSSize(width: 560, height: 1200)).maxY == 1088, "who asks comes first")
    }
    /// Return in the box must never press anything here, and the shape never takes the keyboard.
    @Test func nothingInItIsPressedByKey() {
        _ = NSApplication.shared
        for b in buttons(Pill().build([ask])) { #expect(b.keyEquivalent.isEmpty && b.refusesFirstResponder) }
    }
    @Test func workOutOfSightIsNoWiderThanTheNotch() {
        _ = NSApplication.shared
        for n in [1, 12] { let s = Pill().build([Card(kind: .hidden, title: "Claude is working, hidden", text: "x", count: n)]).fittingSize; #expect(s.width <= 59 && s.height == 24, "\(n): \(s)") }
    }
    /// However long it is, a question is shown whole.
    @Test func aLongQuestionIsWhole() throws {
        _ = NSApplication.shared
        let long = (0..<70).map { "word\($0)" }.joined(separator: " "), v = Pill().build([Card(kind: .ask, title: ask.title, text: long, detail: long, buttons: ask.buttons, picture: Data())])
        v.frame.size = v.fittingSize
        v.layoutSubtreeIfNeeded()
        func texts(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { [$0] } ?? v.subviews.flatMap(texts) }
        for t in texts(v) where t.stringValue == long { #expect(t.maximumNumberOfLines == 0 && t.frame.height + 1 >= t.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: t.frame.width, height: 10_000)).height) }
        #expect(texts(v).filter { $0.stringValue == long }.count == 2)
    }
    // MARK: Closing what came out

    private func done(_ i: Int) -> Card { Card(kind: .good, title: "task \(i)", text: "ready", buttons: [.init(title: "Copy", tag: .copy(i)), .init(title: "", tag: .dismiss(i))]) }
    private let work = Card(kind: .hidden, title: "Claude is working, hidden", text: "x", count: 2), paused = Card(kind: .hidden, title: "Paused", text: "x", buttons: [.init(title: "Go on", tag: .resume)])
    private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }

    /// The same, so that what changes it can stand in a check.
    private final class Shown {
        private var out = Out()
        var results: [Int] { out.results }
        func add(_ i: Int, at d: Date) { out.add(i, at: d) }
        func drop(_ i: Int) { out.drop(i) }
        func close() { out.close() }
        func click(at d: Date) -> Bool { out.click(at: d) }
        func unfold() { out.unfold() }
        func arrange(_ c: [Card], _ w: Set<String>, at d: Date) -> [Card] { out.arrange(c, w, at: d) }
    }
    @Test func olderResultsAreOneClickAway() {
        let o = Shown()
        func links() -> Int {
            o.arrange(o.results.map(done), [], at: at(1)).flatMap(\.buttons).filter { $0.title == "All tasks" }.count
        }
        o.add(1, at: at(0)); o.add(2, at: at(0))
        #expect(links() == 0)
        o.add(3, at: at(0))
        #expect(o.results == [2, 3] && links() == 1)
        o.drop(2)
        #expect(links() == 1)
        o.drop(3)
        o.add(4, at: at(1))
        #expect(links() == 0)
        o.add(5, at: at(1)); o.add(6, at: at(1))
        o.close()
        o.add(7, at: at(2))
        #expect(links() == 0)
    }
    /// Closing one result must not bring up older ones.
    @Test func nothingOlderMovesUp() {
        let o = Shown()
        for i in 1...4 { o.add(i, at: at(0)) }
        #expect(o.results == [3, 4], "two at most, and nobody waits behind them")
        o.drop(4) // its time is over
        #expect(o.results == [3])
        o.add(5, at: at(10))
        o.close() // ✕ on one of them, or the box closes
        #expect(o.results.isEmpty)
        o.add(6, at: at(20))
        #expect(o.results == [6], "only what ends afterwards, once")
        #expect(o.click(at: at(20.3)) == false && o.results == [6], "that click was on its way to something else")
        #expect(o.click(at: at(21)) && o.results.isEmpty)
    }
    /// Our own shortcut does nothing in the app that is in front.
    @Test func ourShortcutIsKnown() throws {
        let e = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        e.flags = .maskAlternate
        #expect(Hotkey.isIt("option+space", e) && !Hotkey.isIt("option+shift+space", e) && !Hotkey.isIt("option+return", e))
        e.flags = [.maskAlternate, .maskShift]
        #expect(Hotkey.isIt("option+shift+space", e) && !Hotkey.isIt("option+space", e))
        e.flags = []
        #expect(Hotkey.choices.allSatisfy { !Hotkey.isIt($0, e) })
    }
    /// Two long results and a question under them were taller than the screen, with the buttons off it.
    @Test func theShapeFitsOnTheScreen() throws {
        _ = NSApplication.shared
        func long(_ i: Int) -> Card { Card(kind: .good, title: "task \(i)", text: (1...40).map { "Line number \($0) of what was found" }.joined(separator: "\n"), buttons: [.init(title: "Copy", tag: .copy(i))]) }
        let p = Pill(), free = p.build([ask, long(1), long(2)], within: .infinity).fittingSize.height, allow = try #require(buttons(p.build([ask, long(1), long(2)], within: 700)).first { $0.title == "Allow" }), v = p.build([ask, long(1), long(2)], within: 700)
        #expect(free > 900 && v.fittingSize.height <= 700)
        #expect(texts(v).contains("Send it?") && texts(v).filter { $0.hasPrefix("Shortened here") }.count == 2 && buttons(v).contains { $0 === allow }, "the question is there whole, and its button stays the same one")
        #expect(p.build([ask, long(1)], within: 100).fittingSize.height > 100, "never less than the question")
        #expect(!texts(p.build([done(1)], within: 700)).contains { $0.hasPrefix("Shortened") })
    }
    private func texts(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts) }
    @Test func theFoldedListSaysWhoNeedsYou() {
        _ = NSApplication.shared
        let b = CommandBox(flat: true), v = b.build()
        b.lines = { [Job.State.working, .asking, .waiting, .paused].enumerated().map {
            TaskLine(id: $0.offset, title: "Train", status: "", state: $0.element, byUser: true)
        } + [TaskLine(id: 4, title: "Train", status: TaskLine.kept, state: .paused, byUser: true)] }
        b.show(Call(number: 1, state: .listening), "")
        #expect(texts(v).contains("1 running, 1 needs you, 1 waiting, 1 paused, 1 for later  Show"))
    }
    /// Listening, working and done are three different things to see.
    @Test func theBoxShowsWhetherTheMicrophoneIsOn() throws {
        _ = NSApplication.shared
        let b = CommandBox(flat: true)
        var all = [TaskLine(id: 1, title: "find a train", status: "reading", state: .working, byUser: true)]
        b.lines = { all }
        (b.canTalk, b.talkKey) = ({ true }, { "⌥Space" })
        let v = b.build()
        func isThere(_ words: String) -> Bool { func find(_ v: NSView) -> Bool { !v.isHidden && (v.accessibilityLabel() == words || (v as? NSTextField)?.stringValue == words || v.subviews.contains(where: find)) }; return find(v) }
        b.show(Call(number: 1, state: .listening, heard: "find a train"), "")
        #expect(isThere("Listening") && isThere("Microphone") && isThere("ends it") && !isThere("Talk"))
        b.show(Call(number: 1, state: .thinking), "")
        #expect(isThere("mic off") && !isThere("ends it"))
        b.show(Call(number: 1, state: .resting), "")
        #expect(isThere("Working") && !isThere("Microphone") && isThere("to talk") && isThere("Talk") && isThere("find a train"))
        b.show(Call(number: 1, state: .resting, said: "The 7:09 is the cheapest."), "")
        #expect(isThere("Speaking") && !isThere("Microphone") && isThere("The 7:09 is the cheapest."))
        all = []
        b.show(Call(number: 1, state: .resting), "")
        #expect(isThere("Done") && !isThere("Microphone"))
        b.show(nil, "The voice isn’t answering. You can type.")
        #expect(isThere("to close") && !isThere("to talk"), "the key does nothing else then")
        b.show(Call(number: 1, state: .listening, heard: "find a train", problem: "There is no connection to the internet."), "")
        #expect(isThere("find a train") && isThere("There is no connection to the internet."))
    }
    @Test func aQuestionOnlyFolds() throws {
        _ = NSApplication.shared
        let o = Shown()
        #expect(o.arrange([ask, work, done(1)], ["question 1"], at: at(0)) == [ask, work, done(1)])
        #expect(!o.click(at: at(0.5)) && o.arrange([ask, work], ["question 1"], at: at(0.5)) == [ask, work])
        #expect(o.click(at: at(5)))
        let sign = Card(kind: .waits, title: "Waits for your answer", text: ask.title, count: 1)
        #expect(o.arrange([ask, work], ["question 1"], at: at(5)) == [sign], "it is never gone")
        #expect(o.arrange([ask, work], ["question 1"], at: at(500)) == [sign], "and doesn't come back by itself")
        // The sign is no wider than the notch, has nothing in it that could say yes, and opens the question again.
        var pressed: [Card.Tag] = []
        let p = Pill()
        p.pressed = { pressed.append($0) }
        let v = p.build([sign])
        #expect(v.fittingSize.width <= 59 && buttons(v).isEmpty)
        func taps(_ v: NSView) -> [TapView] { (v as? TapView).map { [$0] } ?? v.subviews.flatMap(taps) }
        #expect(try #require(taps(v).first).accessibilityPerformPress() && pressed == [.unfold])
        o.unfold()
        #expect(o.arrange([ask, work], ["question 1"], at: at(501)) == [ask, work])
        // Something new comes out, also when it is another question behind this one. One that was answered brings nothing back.
        #expect(o.click(at: at(510)) && o.arrange([ask], ["question 1"], at: at(510)) == [sign])
        #expect(o.arrange([ask], ["question 1", "question 2"], at: at(511)) == [ask])
        #expect(o.click(at: at(520)) && o.arrange([ask], ["question 1", "question 2"], at: at(520)).first?.count == 2 && o.arrange([ask], ["question 2"], at: at(521)) == [sign])
    }
    /// An agent that works has no paused task, however it is folded.
    @Test func anAgentThatWorksIsntPaused() {
        let o = Shown(), agent = Card(kind: .hidden, title: "Codex is using a hidden window", text: "", buttons: [.init(title: "Stop", tag: .stopAgent("a"))], count: 1)
        _ = o.arrange([agent], [], at: at(0))
        #expect(o.click(at: at(5)) && o.arrange([agent], [], at: at(5)) == [agent])
    }
    @Test func pausedWorkFoldsAndACallStays() {
        let o = Shown()
        _ = o.arrange([paused], ["paused 1", "paused 2"], at: at(0))
        #expect(o.click(at: at(5)))
        let held = Card(kind: .held, title: "Paused", text: "x", count: 2)
        #expect(o.arrange([paused], ["paused 1", "paused 2"], at: at(5)) == [held])
        let call = Card(kind: .call, title: "Listening", text: "Microphone on", buttons: [.init(title: "End", tag: .hangUp)]), screen = Card(kind: .screen, title: "Claude is using your screen", text: "x")
        #expect(o.arrange([call, screen, paused], ["paused 1", "paused 2"], at: at(6)) == [call, screen, held], "that the microphone is on, or that somebody has the screen, always shows")
        #expect(!call.goesAway && !screen.goesAway && !work.goesAway && !held.goesAway && paused.goesAway && ask.goesAway && done(1).goesAway)
        #expect(o.arrange([paused], ["paused 1", "paused 3"], at: at(7)) == [paused])
    }
    /// The app's own hand and an agent's clicks aren't the user, and neither is a click on what is out.
    @Test func onlyTheUsersOwnClickElsewhere() throws {
        _ = NSApplication.shared
        let o = Outside(), mine = NSPanel(), other = NSPanel()
        var n = 0
        o.isInside = { $0 === mine }
        o.clicked = { n += 1 }
        func click(from pid: Int64) throws -> NSEvent {
            let c = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
            c.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            return try #require(NSEvent(cgEvent: c))
        }
        try o.hear(click(from: 4711), in: nil)
        try o.hear(click(from: Int64(getpid())), in: other)
        try o.hear(click(from: 0), in: mine)
        #expect(n == 0)
        try o.hear(click(from: 0), in: nil)
        try o.hear(click(from: 0), in: other)
        #expect(n == 2)
        #expect(!o.isListening, "only while something is out")
        o.listen(true)
        #expect(o.isListening)
        o.listen(false)
        #expect(!o.isListening)
    }
    /// A program can't switch the microphone on by clicking.
    @Test func onlyAFingerPressesTalk() throws {
        _ = NSApplication.shared
        var times = 0
        let b = TalkButton { times += 1 }
        b.frame = NSRect(x: 0, y: 0, width: 32, height: 32)
        func press(from pid: Int64) throws {
            for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                let c = try #require(CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: 10, y: (NSScreen.screens.first?.frame.maxY ?? 0) - 10), mouseButton: .left))
                c.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
                let e = try #require(NSEvent(cgEvent: c))
                t == .leftMouseDown ? b.mouseDown(with: e) : b.mouseUp(with: e)
            }
        }
        try press(from: 4711)
        #expect(times == 0)
        try press(from: 0)
        #expect(times == 1)
        #expect(!b.accessibilityPerformPress() && times == 1)
        b.hold(60)
        try press(from: 0)
        #expect(times == 1, "the box has only just opened")
    }
    @Test func theShapeKeepsItsRadiusSmallEnough() {
        for (w, h) in [(59.0, 24.0), (560, 200), (40, 1)] { let b = Shape.path(CGRect(x: 0, y: 0, width: w, height: h), 22, 26).boundingBox; #expect(abs(b.width - w) < 0.01 && abs(b.height - h) < 0.01) }
    }

    @Test func typedEditStaysWithItsTaskAndShowsWhichOne() async throws {
        _ = NSApplication.shared
        let box = CommandBox(flat: true)
        let panel = try #require(Mirror(reflecting: box).children.first { $0.label == "panel" }?.value as? NSPanel)
        let root = try #require(panel.contentView)
        func input(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? v.subviews.lazy.compactMap(input).first }
        let field = try #require(input(root))
        var lines = [TaskLine(id: 8, title: "Find a table", status: "", state: .working, byUser: true), TaskLine(id: 9, title: "Write to Tom", status: "", state: .working, byUser: true)]
        var sent: [(String, Int?)] = []
        box.lines = { lines }
        box.entered = { sent.append(($0, $1)) }
        func reopen() { panel.makeFirstResponder(nil); box.prepare(); panel.makeFirstResponder(field) }
        func type(_ s: String) throws { let e = try #require(field.currentEditor() as? NSTextView); for c in s { e.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        func enter() throws { try #require(field.currentEditor() as? NSTextView).doCommand(by: #selector(NSResponder.insertNewline(_:))) }

        // 1. Box stays open while the target task finishes: label tells whether Return goes on with it or starts a new task, and Return sends with that task's ID.
        var continuable: Set<Int> = [8]
        box.canContinue = { continuable.contains($0) }
        reopen()
        box.add(to: lines[0])
        try type("only direct flights")
        #expect(texts(root).contains { $0 == "For: Find a table" })
        lines = []
        box.update()
        #expect(field.stringValue == "only direct flights" && texts(root).contains { $0 == "“Find a table” ended. Return goes on with it." })
        try enter()
        #expect(sent.count == 1 && sent[0] == ("only direct flights", 8) && field.stringValue.isEmpty)
        // When the ended task cannot be continued (e.g. stopped), the label says Return starts a new task.
        continuable = []
        lines = [TaskLine(id: 8, title: "Find a table", status: "", state: .working, byUser: true)]
        reopen()
        box.add(to: lines[0])
        try type("open it")
        lines = []
        box.update()
        #expect(texts(root).contains { $0 == "“Find a table” ended. Return starts a new task." })
        try enter()
        #expect(sent.count == 2 && sent[1] == ("open it", 8) && field.stringValue.isEmpty)
        sent = []
        try type("Open a map")
        try enter()
        #expect(sent.count == 1 && sent[0] == ("Open a map", nil))

        // 2. Typing over a selected old correction after reopening starts a new task, while appending keeps the target.
        lines = [TaskLine(id: 8, title: "Find a table", status: "", state: .working, byUser: true)]
        reopen()
        box.add(to: lines[0])
        try type("make it seven")
        reopen()
        try type("play some music")
        try enter()
        #expect(sent.last?.0 == "play some music" && sent.last?.1 == nil)
        // Same when the task ended before reopening.
        reopen()
        box.add(to: lines[0])
        try type("make it seven")
        lines = []
        reopen()
        try type("play jazz now")
        try enter()
        #expect(sent.last?.0 == "play jazz now" && sent.last?.1 == nil)
        lines = [TaskLine(id: 8, title: "Find a table", status: "", state: .working, byUser: true)]
        reopen()
        box.add(to: lines[0])
        try type("make it seven")
        reopen()
        try #require(field.currentEditor() as? NSTextView).moveToEndOfDocument(nil)
        try type(" thirty")
        try enter()
        #expect(sent.last?.0 == "make it seven thirty" && sent.last?.1 == 8)

        // 3. Rewriting in the same opening keeps the target; empty field when task ends clears it; switching rows switches target.
        reopen()
        box.add(to: lines[0])
        try type("make it eight")
        field.currentEditor()!.selectAll(nil)
        try type("make it nine")
        try enter()
        #expect(sent.last?.0 == "make it nine" && sent.last?.1 == 8)
        reopen()
        box.add(to: lines[0])
        lines = []
        box.update()
        try type("play jazz")
        try enter()
        #expect(sent.last?.0 == "play jazz" && sent.last?.1 == nil)
        lines = [TaskLine(id: 8, title: "Find a table", status: "", state: .working, byUser: true), TaskLine(id: 9, title: "Write to Tom", status: "", state: .working, byUser: true)]
        reopen()
        box.add(to: lines[0])
        try type("say Friday")
        box.add(to: lines[1])
        #expect(texts(root).contains { $0 == "For: Write to Tom" })
        try enter()
        #expect(sent.last?.0 == "say Friday" && sent.last?.1 == 9)

        // 4. Desk.canAnswer and Desk.answer match the fallback: finished tasks continue the same task, stopped ones never touch another.
        let d = Desk(file: nil) { j, _ in
            if j.goal == "Find a table" { return .init(state: .done, answer: "Which time?") }
            try? await Task.sleep(for: .seconds(5))
            return .init(state: .stopped, answer: "Stopped.")
        }
        defer { d.stopAll() }
        let doneJob = d.add("Find a table", from: "You", byUser: true)
        let stoppedJob = d.add("Write to Tom", from: "You", byUser: true)
        d.stop(stoppedJob.id)
        for _ in 0..<200 where d.job(doneJob.id)?.state != .done { try await Task.sleep(for: .milliseconds(10)) }
        #expect(d.canAnswer(doneJob.id) && !d.canAnswer(stoppedJob.id))
        let continued = try #require(d.answer(doneJob.id, "only direct flights"))
        #expect(continued.follows == doneJob.id && continued.goal == "Find a table" && continued.added == ["only direct flights"])
        #expect(d.answer(stoppedJob.id, "open it") == nil)
    }
}
