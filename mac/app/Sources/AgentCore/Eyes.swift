import ApplicationServices
import os

/// A control of an app: macOS's own handle, or the number Backstage gave it.
struct Piece: Hashable {
    let ax: AXUIElement?, number: Int
    init(_ e: AXUIElement) { (ax, number) = (e, 0) }
    init(_ n: Int) { (ax, number) = (nil, n) }
    static func == (a: Piece, b: Piece) -> Bool { if let x = a.ax, let y = b.ax { CFEqual(x, y) } else { a.ax == nil && b.ax == nil && a.number == b.number } }
    func hash(into h: inout Hasher) { if let ax { h.combine(CFHash(ax)) } else { h.combine(number) } }
}

struct Node { var role = "", subrole = "", title = "", detail = "", help = "", value: Any?, enabled = true, selected = false, frame = CGRect.zero, children: [Piece] = [] }

/// Reads and presses an app's controls. macOS allows that only with the user's permission, Accessibility. The user gave it to Backstage for the apps
/// it keeps out of sight, so those can be reached through it. Everything else needs the permission for this app.
protocol Eyes: Sendable {
    /// The app's windows, and how to read what is in them as it is right now.
    func look() throws -> (windows: [Piece], read: (Piece) -> Node)
    func read(_ e: Piece) -> Node
    /// Text, a number, a control or a list of controls. Without `e`, of the app itself.
    func get(_ e: Piece?, _ name: String) -> Any?
    func set(_ e: Piece, _ name: String, _ v: Any) -> Bool
    func select(_ e: Piece, _ range: CFRange) -> Bool
    func press(_ e: Piece, _ action: String) -> AXError
    func actions(_ e: Piece) -> [String]
    func at(_ p: CGPoint) -> Piece?
}

/// An app that takes too long to say what is in its window. That passes, so it isn't the end of a task.
struct Busy: Error, CustomStringConvertible {
    let name: String
    var description: String { "\(name) isn't answering right now" }
}

/// Their app isn't open any more. A task can go on without it, or open it again.
struct Quit: Error, CustomStringConvertible {
    let name: String
    var description: String { "\(name) isn't open any more" }
}

/// With this app's own permission.
final class OwnEyes: Eyes, @unchecked Sendable {
    private let app: AXUIElement
    /// How many questions since the last look have taken it a second.
    private let slow = OSAllocatedUnfairLock(initialState: 0)
    init(_ pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        // For its controls too, and not only for the app itself.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        AXUIElementSetMessagingTimeout(app, 1)
    }
    /// It hangs. Each further question would take another second.
    var isStuck: Bool { slow.withLock { $0 >= 3 } }

    private static let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute, kAXEnabledAttribute, kAXSelectedAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray

    func read(_ e: Piece) -> Node {
        var out: CFArray?, n = Node()
        let start = Date()
        defer { let isSlow = start.timeIntervalSinceNow < -0.9; if isSlow { slow.withLock { $0 += 1 } } }
        guard !isStuck, let x = e.ax, AXUIElementCopyMultipleAttributeValues(x, Self.names, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success, let a = out as? [AnyObject], a.count == 11 else { return n }
        func s(_ i: Int) -> String { (a[i] as? String ?? "").replacingOccurrences(of: "\u{200E}", with: "") }
        (n.role, n.subrole, n.title, n.detail, n.help) = (s(0), s(1), s(2), s(3), s(4))
        if CFGetTypeID(a[5]) != AXValueGetTypeID() { n.value = a[5] }
        n.enabled = a[6] as? Bool ?? true
        n.selected = a[7] as? Bool ?? false
        if CFGetTypeID(a[8]) == AXValueGetTypeID(), CFGetTypeID(a[9]) == AXValueGetTypeID() {
            AXValueGetValue(a[8] as! AXValue, .cgPoint, &n.frame.origin)
            AXValueGetValue(a[9] as! AXValue, .cgSize, &n.frame.size)
        }
        n.children = (a[10] as? [AXUIElement] ?? []).map(Piece.init)
        return n
    }
    func look() -> (windows: [Piece], read: (Piece) -> Node) { slow.withLock { $0 = 0 }; return (get(nil, kAXWindowsAttribute) as? [Piece] ?? [], read) }
    func get(_ e: Piece?, _ name: String) -> Any? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(e?.ax ?? app, name as CFString, &v) == .success, let v else { return nil }
        if CFGetTypeID(v) == AXUIElementGetTypeID() { return Piece(v as! AXUIElement) }
        if let list = v as? [AXUIElement] { return list.map(Piece.init) }
        return v
    }
    func set(_ e: Piece, _ name: String, _ v: Any) -> Bool { e.ax.map { AXUIElementSetAttributeValue($0, name as CFString, v as CFTypeRef) == .success } ?? false }
    func select(_ e: Piece, _ range: CFRange) -> Bool { var r = range; return set(e, kAXSelectedTextRangeAttribute, AXValueCreate(.cfRange, &r)!) }
    func press(_ e: Piece, _ action: String) -> AXError { e.ax.map { AXUIElementPerformAction($0, action as CFString) } ?? .invalidUIElement }
    func actions(_ e: Piece) -> [String] { var a: CFArray?; if let x = e.ax { AXUIElementCopyActionNames(x, &a) }; return a as? [String] ?? [] }
    func at(_ p: CGPoint) -> Piece? { var f: AXUIElement?; return AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &f) == .success ? f.map(Piece.init) : nil }
}

/// Apps built with Electron, such as Slack and Discord, tell what is in their windows only once they are asked to. That costs them some work, so it is
/// taken back at the end.
enum Electron {
    private static let name = "AXManualAccessibility" as CFString
    /// Whether this app had to be asked.
    static func wake(_ pid: pid_t, _ path: String) async -> Bool {
        guard FileManager.default.fileExists(atPath: path + "/Contents/Frameworks/Electron Framework.framework") else { return false }
        let app = AXUIElementCreateApplication(pid)
        var was: AnyObject?
        AXUIElementSetMessagingTimeout(app, 1)
        guard AXUIElementCopyAttributeValue(app, name, &was) != .success || was as? Bool != true else { return false }
        // One that answers too late has got it all the same.
        guard [.success, .cannotComplete].contains(AXUIElementSetAttributeValue(app, name, kCFBooleanTrue)) else { return false }
        try? await Task.sleep(for: .milliseconds(500))
        return true
    }
    static func rest(_ pid: pid_t) { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), name, kCFBooleanFalse) }
}

/// Through Backstage, for an app that it opened and keeps out of sight.
final class BackstageEyes: Eyes, @unchecked Sendable {
    private let stage: Reach, pid: pid_t
    init(_ s: Reach, _ p: pid_t) { (stage, pid) = (s, p) }
    private func ask(_ op: String, _ a: [String: Any] = [:]) -> [String: Any] { (try? stage.call("ax", a.merging(["op": op, "pid": Int(pid)]) { $1 })) ?? [:] }

    private static func node(_ d: [String: Any]) -> Node {
        func s(_ k: String) -> String { (d[k] as? String ?? "").replacingOccurrences(of: "\u{200E}", with: "") }
        let f = (d["frame"] as? [NSNumber] ?? []).map { CGFloat($0.doubleValue) }
        return Node(role: s("role"), subrole: s("subrole"), title: s("title"), detail: s("description"), help: s("help"), value: d["value"], enabled: d["enabled"] as? Bool ?? true, selected: d["selected"] as? Bool ?? false,
                    frame: f.count == 4 ? CGRect(x: f[0], y: f[1], width: f[2], height: f[3]) : .zero, children: (d["children"] as? [Int] ?? []).map { Piece($0) })
    }
    func look() throws -> (windows: [Piece], read: (Piece) -> Node) {
        // An app that can't be read must not look like one without a window.
        let t = try stage.call("ax", ["op": "tree", "pid": Int(pid), "limit": 700, "depth": 40]), all = Dictionary((t["nodes"] as? [[String: Any]] ?? []).map { ($0["id"] as? Int ?? -1, Self.node($0)) }) { a, _ in a }
        return ((t["windows"] as? [Int] ?? []).map { Piece($0) }, { all[$0.number] ?? Node() })
    }
    func read(_ e: Piece) -> Node { Self.node(ask("read", ["element": e.number])["node"] as? [String: Any] ?? [:]) }
    func get(_ e: Piece?, _ name: String) -> Any? {
        let r = ask("get", ["element": e?.number ?? 0, "name": name])
        return (r["element"] as? Int).map { Piece($0) } ?? (r["elements"] as? [Int]).map { $0.map { Piece($0) } } ?? r["value"]
    }
    func set(_ e: Piece, _ name: String, _ v: Any) -> Bool { ask("set", ["element": e.number, "name": name, "value": v])["ok"] as? Bool ?? false }
    func select(_ e: Piece, _ range: CFRange) -> Bool { ask("set", ["element": e.number, "name": kAXSelectedTextRangeAttribute, "range": [range.location, range.length]])["ok"] as? Bool ?? false }
    func press(_ e: Piece, _ action: String) -> AXError {
        let r = ask("do", ["element": e.number, "action": action])
        return r["ok"] as? Bool == true ? .success : (r["code"] as? Int).flatMap { AXError(rawValue: Int32($0)) } ?? .failure
    }
    func actions(_ e: Piece) -> [String] { ask("actions", ["element": e.number])["actions"] as? [String] ?? [] }
    func at(_ p: CGPoint) -> Piece? { (ask("at", ["x": p.x, "y": p.y])["element"] as? Int).map { Piece($0) } }
}
