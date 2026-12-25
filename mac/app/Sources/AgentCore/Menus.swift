import AppKit
import ScreenCaptureKit

/// The menus of an app on the user's screen.
enum Menus {
    /// "Export as PDF..." and "Export as PDF…" are the same.
    private static func bare(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces) }
    static func parts(_ way: String) -> [String] { way.replacingOccurrences(of: "→", with: ">").split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// Picks what the way leads to. Otherwise says what there is, or why not. nil when it was picked.
    static func pick(_ way: String, _ eyes: Eyes) -> String? {
        guard let bar = eyes.get(nil, "AXMenuBar") as? Piece else { return "this app's menus can't be read" }
        func items(_ p: Piece) -> [(Piece, Node)] {
            let all = eyes.read(p).children.map { ($0, eyes.read($0)) }
            return all.flatMap { $0.1.role == "AXMenu" ? items($0.0) : [$0] }.filter { !$0.1.title.isEmpty }
        }
        // The first is Apple's: shut down, log out, lock, force apps to quit. That is for the whole Mac.
        var here = Array(items(bar).dropFirst()), done: [String] = [], left = parts(way)
        let own = here.first?.1.title ?? ""
        guard !left.isEmpty else { return "nothing picked yet. The menus: " + here.map(\.1.title).joined(separator: ", ") }
        while let part = left.first {
            let there = done.isEmpty ? "the menus" : Words.quote(done.joined(separator: " > "))
            guard let (p, n) = here.first(where: { bare($0.1.title) == bare(part) }) else { return "there is no \(Words.quote(part)) in \(there). There is: " + here.prefix(60).map(\.1.title).joined(separator: ", ") }
            left.removeFirst()
            done.append(n.title)
            // By its shortcut too, whatever the language.
            if done.count == 2, done[0] == own, let no = forTheMac((eyes.get(p, "AXMenuItemCmdChar") as? String)?.uppercased() == "Q" ? "quit" : n.title) { return no }
            let more = items(p)
            if left.isEmpty, !more.isEmpty { return "nothing picked yet. In \(Words.quote(done.joined(separator: " > "))) there is: " + more.prefix(60).map { $0.1.title + ($0.1.enabled ? "" : " (greyed out)") }.joined(separator: ", ") }
            guard n.enabled else { return "\(Words.quote(done.joined(separator: " > "))) is greyed out right now" }
            if left.isEmpty {
                guard done.count > 1 else { return "\(Words.quote(n.title)) is empty right now" }
                let r = eyes.press(p, kAXPressAction)
                return r == .success || r == .cannotComplete ? nil : "\(Words.quote(done.joined(separator: " > "))) can't be picked" // one that opens a dialog answers only once that is closed
            }
            guard !more.isEmpty else { return "\(Words.quote(done.joined(separator: " > "))) has nothing further in it" }
            here = more
        }
        return nil
    }
    /// In the menu with the app's own name.
    private static func forTheMac(_ t: String) -> String? {
        let t = t.lowercased()
        if t.hasPrefix("quit") { return "NOT DONE: use the tool app with quit for that, and only when the user has asked for it" }
        return t == "services" || t.hasPrefix("hide others") ? "NOT DONE: that is for other apps, and not for this one" : nil
    }
}

/// Pictures of the user's screen, only of the one app a task works in.
enum Screen {
    /// A test never asks for the real screen.
    nonisolated(unsafe) static var isAllowed: () -> Bool = { CGPreflightScreenCaptureAccess() }
    /// The window that starts at this place, with the app's other windows that lie over it. macOS has to allow that ("Screen & System Audio Recording"), and is never made to ask here.
    static func picture(of pid: pid_t, at p: CGPoint) async throws -> CGImage {
        guard isAllowed() else { throw Failure("macOS doesn't let \(Home.name) take pictures of the screen yet; use the text") }
        let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true), mine = all.windows.filter { $0.owningApplication?.processID == pid && $0.frame.width > 40 && $0.frame.height > 20 }
        guard let main = mine.first(where: { abs($0.frame.minX - p.x) < 2 && abs($0.frame.minY - p.y) < 2 }) ?? mine.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
              let screen = all.displays.first(where: { $0.frame.intersects(main.frame) }) else { throw Failure("the window isn't on the screen") }
        // Only this app's windows are drawn, so nothing else of the user's gets into it.
        let f = SCContentFilter(display: screen, including: mine), c = SCStreamConfiguration(), part = main.frame.intersection(screen.frame)
        c.sourceRect = part.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        // One pixel for each point, so that a place in the picture is the place to click.
        (c.width, c.height, c.showsCursor) = (Int(part.width), Int(part.height), false)
        guard part.origin == main.frame.origin else { throw Failure("the window lies partly beside the screen; use the text") }
        return try await SCScreenshotManager.captureImage(contentFilter: f, configuration: c)
    }
}
