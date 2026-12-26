import AppKit
import Carbon.HIToolbox

/// How an app's windows are reached: through Backstage out of sight, or on the user's screen with their cursor. Both take the same commands.
protocol Reach: Sendable { func call(_ command: String, _ args: [String: Any]) throws -> [String: Any] }
extension Stage: Reach {}

/// Whether an agent may use the user's screen right now. Asked before every single event, so an end also stops a drag halfway.
package final class Pass: @unchecked Sendable {
    private enum State { case on, paused, over }
    private let lock = NSLock()
    private var state = State.over
    package init() {}
    package var lasts: Bool { lock.withLock { state == .on } }
    package var isOver: Bool { lock.withLock { state == .over } }
    package func begin() { lock.withLock { state = .on } }
    package func end() { lock.withLock { state = .over } }
    /// The user touched the Mac. Only `resume` goes on, and never after an end.
    package func pause() { lock.withLock { if state == .on { state = .paused } } }
    package func resume() { lock.withLock { if state == .paused { state = .on } } }
    /// For a task of the user's own: whether it is its turn at their cursor and keyboard. Others may work beside it.
    private var hasHands = false
    package func hands(_ isOn: Bool) { lock.withLock { hasHands = isOn } }
    var mayTouch: Bool { lock.withLock { hasHands } }
    /// When a step of ours has last brought an app to the front that wasn't there. That isn't the user who comes back to it.
    private var brought = -Double.infinity
    var broughtAt: Double { lock.withLock { brought } }
    func brings() { lock.withLock { brought = Awake.now } }
    /// Why nothing may be pressed now, or nil.
    var refusal: String? {
        lock.withLock { switch state {
        case .on: nil
        case .paused: "the user is using the Mac themselves right now, so nothing more was pressed. Wait with screen_status until they let you go on"
        case .over: "the turn at the user's screen is over. If you still need it, ask for another with use_screen"
        } }
    }
}

/// This step needs the user's cursor, keyboard or the front, and another task has them. Nothing was done.
struct NeedsHands: Error {}

/// The user's real cursor and keyboard, for one app that they let onto their screen for a moment.
///
/// Every click checks first that this app's window is what is under the cursor, and keys go only to this app. So if the user puts something else
/// in front, nothing lands there.
package final class Hand: Reach, @unchecked Sendable {
    let pid: pid_t
    private let pass: Pass, before: Before
    /// For a task of the user's own, and not for an agent's turn.
    private let isTheirs: Bool
    init(pid: pid_t, pass: Pass, before: Before, isTheirs: Bool = false) { (self.pid, self.pass, self.before, self.isTheirs) = (pid, pass, before, isTheirs) }

    /// What the user had in front of them, to give it back.
    struct Before: Sendable {
        let front: pid_t?, cursor: CGPoint?
        static var now: Before { .init(front: NSWorkspace.shared.frontmostApplication?.processIdentifier, cursor: CGEvent(source: nil)?.location) }
    }
    var refusal: String? { isTheirs ? pass.isOver ? "it was stopped" : pass.lasts ? nil : "the user used the mouse or the keyboard at that moment, so it stopped there. Look what is done already, and go on from that" : pass.refusal }
    /// Brings the app to the front, if it isn't there.
    func show() throws { if isTheirs, !pass.mayTouch, !isInFront { throw NeedsHands() }; _ = Self.bringForward(pid, for: pass) }
    var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    /// After the app has gone from the screen: the app from before comes back to the front, and the cursor to its place. Not if the user has gone on meanwhile.
    func giveBack() {
        if let f = before.front { _ = Self.bringForward(f) }
        if let c = before.cursor, Self.isReal, Self.isLatestOurs { CGWarpMouseCursorPosition(c) }
    }

    /// The only way out for our events. The tests switch it off: macOS counts even a key for one process as use of the Mac, and then nobody can tell
    /// how long the user has been away.
    nonisolated(unsafe) static var isReal = true
    private static func put(_ e: CGEvent, to pid: pid_t? = nil) {
        guard isReal else { return }
        if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
    }

    // MARK: Whose input it was

    /// macOS counts our own events as use of the Mac, so the user would seem to be back as soon as we click. The last event of ours, and the last
    /// one that wasn't.
    nonisolated(unsafe) private static var latest = 0.0, theirs = 0.0
    private static let lock = NSLock()
    private static var idle: Double { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) }
    /// Seconds since the user themselves touched the Mac. `idle` is how long macOS has seen nothing at all.
    /// Seconds since the user last pressed, dragged or scrolled something. Moving the mouse along doesn't count.
    package static func pressed() -> Double {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }
    /// macOS shows nobody the keys that go into a password field. So while one has the keyboard, any sign of use counts, and for longer. A button that is held down counts too.
    package static var isBusy: Bool { IsSecureEventInputEnabled() && away() < 2 || NSEvent.pressedMouseButtons != 0 }
    package static func away(_ idle: Double? = nil, now: Double = ProcessInfo.processInfo.systemUptime) -> Double {
        let last = now - (idle ?? Self.idle)
        return lock.withLock {
            if last > latest + 0.05 { theirs = last }
            return max(0, now - theirs)
        }
    }
    static func sent(at t: Double = ProcessInfo.processInfo.systemUptime) { lock.withLock { latest = max(latest, t) } }
    static func forget() { lock.withLock { (latest, theirs) = (0, 0) } }
    private static var isLatestOurs: Bool { let last = ProcessInfo.processInfo.systemUptime - idle; return lock.withLock { latest > 0 && last <= latest + 0.05 } }

    private func post(_ e: CGEvent, keyboard: Bool = false) throws {
        if let no = refusal { throw Failure(no) }
        Self.put(e, to: keyboard ? pid : nil)
        Self.sent()
    }

    // MARK: Windows

    private struct Window { let id: Int, pid: pid_t, frame: CGRect, layer: Int, alpha: Double
        var described: [String: Any] { ["window": id, "pid": Int(pid), "visible": true, "width": Int(frame.width), "height": Int(frame.height)] }
    }
    /// Everything on the screen, front to back.
    private static func onScreen() -> [Window] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
            guard let n = (w[kCGWindowNumber as String] as? NSNumber)?.intValue, let p = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return nil }
            return Window(id: n, pid: p, frame: b, layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0, alpha: (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1)
        }
    }
    private var mine: [Window] { Self.onScreen().filter { $0.pid == pid && $0.alpha > 0 && $0.frame.width > 40 && $0.frame.height > 20 } }
    /// Whether the app shows a window of a size to work in. A smaller one may be what it shows while it starts.
    static func shows(_ pid: pid_t) -> Bool { onScreen().contains { $0.pid == pid && $0.layer == 0 && $0.alpha > 0 && $0.frame.width >= 600 && $0.frame.height >= 400 } }

    /// Whether it has any window that one can see.
    package static func hasWindow(_ pid: pid_t) -> Bool { onScreen().contains { $0.pid == pid && $0.layer == 0 && $0.alpha > 0 && $0.frame.width > 40 && $0.frame.height > 40 } }

    /// The user let this app to the front when they said yes to the turn.
    static func bringForward(_ pid: pid_t, for pass: Pass? = nil) -> Bool {
        for n in 0..<40 {
            guard pass?.lasts != false else { return false }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return true }
            if n == 0 { pass?.brings() }
            if n % 10 == 0, isReal { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue) }
            usleep(50_000)
        }
        return false
    }
    private func inFront() throws {
        if let no = refusal { throw Failure(no) }
        if isTheirs, !pass.mayTouch { throw NeedsHands() }
        _ = Self.away() // so that what the user did before our first event isn't forgotten
        guard Self.bringForward(pid, for: pass) else { throw Failure(refusal ?? "the window can't be brought to the front, so nothing was pressed") }
    }

    private func window(_ a: [String: Any]) throws -> Window {
        let all = mine
        let found = (a["window"] as? NSNumber).map { n in all.first { $0.id == n.intValue } } ?? all.filter { $0.layer == 0 }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        guard let w = found else { throw Failure("the window is no longer on the screen") }
        return w
    }
    /// The point on the screen, if this app is what is there.
    private func point(_ a: [String: Any], _ x: String, _ y: String) throws -> CGPoint {
        guard let px = (a[x] as? NSNumber)?.doubleValue, let py = (a[y] as? NSNumber)?.doubleValue else { throw Failure("no point") }
        let w = try window(a), p = CGPoint(x: w.frame.minX + px, y: w.frame.minY + py)
        guard w.frame.contains(p) else { throw Failure("that point is outside the window") }
        if Self.onScreen().first(where: { $0.alpha > 0 && $0.frame.contains(p) })?.pid == pid { return p }
        // What lies above may only be drawn there, and let clicks through.
        var e: AXUIElement?, owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e) == .success, let e, AXUIElementGetPid(e, &owner) == .success, owner == pid else { throw Failure("something else covers the window there, so nothing was pressed") }
        return p
    }

    // MARK: Events

    private static let source = CGEventSource(stateID: .hidSystemState)
    private func mouse(_ t: CGEventType, _ p: CGPoint, right: Bool = false, clicks: Int = 1, by d: CGVector = .zero) throws {
        guard let e = CGEvent(mouseEventSource: Self.source, mouseType: t, mouseCursorPosition: p, mouseButton: right ? .right : .left) else { throw Failure("macOS made no event") }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        // A game that holds the cursor in place goes by these and not by where it is.
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(d.dx.rounded()))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(d.dy.rounded()))
        try post(e)
    }
    private func glide(from a: CGPoint, to b: CGPoint, seconds: Double, _ t: CGEventType, right: Bool = false) throws {
        let n = max(2, Int(seconds * 120))
        var last = a
        for i in 1...n {
            let f = Double(i) / Double(n), p = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
            try mouse(t, p, right: right, by: CGVector(dx: p.x - last.x, dy: p.y - last.y))
            last = p
            usleep(useconds_t(seconds / Double(n) * 1_000_000))
        }
    }
    private func press(_ p: CGPoint, right: Bool, clicks: Int = 1, _ held: () throws -> CGPoint) throws {
        try mouse(right ? .rightMouseDown : .leftMouseDown, p, right: right, clicks: clicks)
        var end: CGPoint?
        // A button that went down always comes up, also when the turn ends in between. Then where the cursor is, because the user has it.
        defer {
            let up = end ?? CGEvent(source: nil)?.location ?? p
            if let e = CGEvent(mouseEventSource: Self.source, mouseType: right ? .rightMouseUp : .leftMouseUp, mouseCursorPosition: up, mouseButton: right ? .right : .left) {
                e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
                Self.put(e)
                Self.sent()
            }
        }
        end = try held()
    }

    package func call(_ command: String, _ a: [String: Any]) throws -> [String: Any] { try run(command, a); return command == "windows" ? ["windows": mine.sorted { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }.map(\.described)] : [:] }
    private func run(_ command: String, _ a: [String: Any]) throws {
        func number(_ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue }
        let right = a["button"] as? String == "right"
        switch command {
        case "windows": break
        case "click":
            try inFront()
            let p = try point(a, "x", "y")
            try glide(from: CGEvent(source: nil)?.location ?? p, to: p, seconds: 0.08, .mouseMoved)
            usleep(30_000)
            guard try point(a, "x", "y") == p else { throw Failure("the window has moved, so nothing was pressed. Look again") }
            for n in 1...max(1, min(Int(number("count") ?? 1), 3)) { try press(p, right: right, clicks: n) { usleep(50_000); return p }; usleep(40_000) }
        case "drag":
            try inFront()
            let p = try point(a, "x", "y"), q = try point(a, "toX", "toY")
            try glide(from: CGEvent(source: nil)?.location ?? p, to: p, seconds: 0.08, .mouseMoved)
            usleep(30_000)
            guard try point(a, "x", "y") == p else { throw Failure("the window has moved, so nothing was pressed. Look again") }
            try press(p, right: right) { usleep(60_000); try glide(from: p, to: q, seconds: min(max(number("seconds") ?? 0.4, 0.1), 5), right ? .rightMouseDragged : .leftMouseDragged, right: right); usleep(60_000); return q }
        case "scroll":
            try inFront()
            let p = try point(a, "x", "y")
            try mouse(.mouseMoved, p)
            guard let e = CGEvent(scrollWheelEvent2Source: Self.source, units: .line, wheelCount: 1, wheel1: Int32(min(max(number("dy") ?? 0, -100), 100)), wheel2: 0, wheel3: 0) else { throw Failure("macOS made no event") }
            e.location = p
            try post(e)
        case "key":
            let k = try Keys.parse(a["key"] as? String ?? "")
            // Our own save after a turn. The user has their screen back, so nothing comes to the front for it.
            if a["ours"] != nil { return try stroke(k.code, k.flags, hold: 0.03, ours: true) }
            try inFront()
            try stroke(k.code, k.flags, hold: min(max(number("hold") ?? 0.03, 0.03), 10))
        case "type":
            try inFront()
            for c in a["text"] as? String ?? "" {
                if c.isNewline { try stroke(CGKeyCode(kVK_Return), []); continue }
                if c == "\t" { try stroke(CGKeyCode(kVK_Tab), []); continue }
                try stroke(0, [], text: Array(String(c).utf16))
            }
        default: throw Failure("\"\(command)\" doesn't work on the user's screen")
        }
    }

    private func stroke(_ code: CGKeyCode, _ flags: CGEventFlags, hold: Double = 0.004, text: [UniChar]? = nil, ours: Bool = false) throws {
        func event(_ down: Bool) throws -> CGEvent {
            guard let e = CGEvent(keyboardEventSource: Self.source, virtualKey: code, keyDown: down) else { throw Failure("macOS made no event") }
            e.flags = flags
            if let text { e.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            return e
        }
        let up = try event(false)
        let down = try event(true)
        if ours { Self.put(down, to: pid) } else { try post(down, keyboard: true) }
        // In small pieces, so a key doesn't stay down after the user has taken over.
        let end = ProcessInfo.processInfo.systemUptime + hold
        repeat { usleep(useconds_t(max(0, min(end - ProcessInfo.processInfo.systemUptime, 0.02)) * 1_000_000)) } while ProcessInfo.processInfo.systemUptime < end && (ours || pass.lasts)
        Self.put(up, to: pid) // always, or the key would stay down
        Self.sent()
        usleep(4_000)
    }

    /// The main window, for a picture. Only whoever may record the screen can take it, and that is the agent's own app, not this one.
    var main: (window: Int, size: CGSize)? { (try? window([:])).map { ($0.id, $0.frame.size) } }
}

/// "cmd+s" as a key and what is held with it.
enum Keys {
    static func parse(_ s: String) throws -> (code: CGKeyCode, flags: CGEventFlags) {
        // Nothing may be pressed that the rules have read differently.
        let key = Rules.keys(s)
        guard key.isKnown else { throw Failure("\"\(s.prefix(40))\" is no shortcut that is known here; use cmd, shift, alt, ctrl and a key") }
        var text = s.lowercased().replacingOccurrences(of: " ", with: "")
        if text.hasSuffix("++") { text = text.dropLast() + "plus" }
        var parts = text.split(separator: "+").map(String.init), flags: CGEventFlags = []
        guard let last = parts.popLast(), let code = codes[key.key == "+" ? "=" : last] else { throw Failure("unknown key \"\(s.prefix(40))\"; to enter text use type") }
        if key.key == "+" { flags.insert(.maskShift) }
        for m in parts {
            switch m {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: throw Failure("unknown key \"\(m)\"")
            }
        }
        return (code, flags)
    }
    private static let codes: [String: CGKeyCode] = {
        var k: [String: Int] = [
            "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete, "backspace": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
            "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow, "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            "shift": kVK_Shift, "ctrl": kVK_Control, "control": kVK_Control, "alt": kVK_Option, "option": kVK_Option,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
        ]
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M,
                       kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        for (c, code) in zip("abcdefghijklmnopqrstuvwxyz", letters) { k[String(c)] = code }
        for (i, code) in [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9].enumerated() { k["\(i)"] = code }
        for (i, code) in [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].enumerated() { k["f\(i + 1)"] = code }
        return k.mapValues { CGKeyCode($0) }
    }()
}
