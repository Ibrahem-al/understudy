import AgentCore
import AppKit

/// Draws the app's windows into files, so their looks can be checked without putting anything on the screen.
@MainActor
enum Render {
    static func run(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stop = Card.Button(title: "Stop", tag: .stop(1))
        func ask(_ k: Question.Kind, _ text: String, _ detail: String, _ w: Switch? = nil) -> Question { Question(sample: k, who: Home.name, text, detail, needs: w) }
        let sets: [(String, [Card])] = [
            ("working", [Card(kind: .hidden, title: "Understudy is working, hidden", text: "Find the opening hours of the city library", buttons: [stop], count: 2)]),
            ("paused", [Card(kind: .hidden, title: "Paused", text: "Codex: Place the new door in the test map", buttons: [.init(title: "Go on", tag: .resume), stop])]),
            ("ask", [Card(kind: .ask, title: "Codex needs your OK", text: "Send the winter schedule to all 1,870 customers?", detail: "Allow presses “Send now” on mail.example.com.", buttons: [.init(title: "Allow", tag: .yes(1), strong: true), .init(title: "Don’t allow", tag: .no(1))], picture: page()),
                     Card(kind: .hidden, title: "Claude is working, hidden", text: "Download the October invoice", buttons: [stop], count: 2)]),
            ("ask-plain", [Card(kind: .ask, title: "Codex needs your OK", text: "Send the winter schedule to all 1,870 customers?", detail: "Allow presses “Send now” on mail.example.com.", buttons: [.init(title: "Allow", tag: .yes(1), strong: true), .init(title: "Don’t allow", tag: .no(1))])]),
            ("screen-ask", [Card(kind: .ask, title: "Claude would like to use your screen", text: "Record a short demo of the new settings window", detail: "It lasts for up to 2 minutes, and you can stop it at any time.", buttons: [.init(title: "Allow", tag: .yes(1), strong: true), .init(title: "Allow for 1 hour", tag: .giveHour(1)), .init(title: "Not now", tag: .no(1))])]),
            ("studio-ask", [Card(kind: .ask, title: "Claude would like to use your screen and cursor", text: "Turn the camera in the running game to check the new door", detail: "Its own Roblox Studio comes to the front and moves your cursor, for up to 3 minutes. It is saved and reopened for this, so its undo history and a running play test are lost. Stop ends it at any time.", buttons: [.init(title: "Allow", tag: .yes(1), strong: true), .init(title: "Allow for 1 hour", tag: .giveHour(1)), .init(title: "Not now", tag: .no(1))])]),
            ("cursor-missing", [Card(kind: .ask, title: "Claude needs your cursor, but macOS doesn’t allow it yet", text: "Turn the camera in the running game to check the new door", detail: "Switch on Understudy under \(Access.pageName) once. After that, every turn at your screen is still asked for here.", buttons: [.init(title: "Open Settings", tag: .settings, strong: true), .init(title: "Not now", tag: .later)])]),
            ("help-ask", [Card(kind: .ask, title: "Codex needs you", text: "Sign in to the hosting console, so that I can read why the last deployment failed. I will only look at the log.", detail: "It waits for you. Never give a password to an agent: only type one into the site or app itself.", buttons: [.init(title: "Open console.example.com", tag: .link(1), strong: true), .init(title: "I’ve done it", tag: .yes(1)), .init(title: "Not now", tag: .no(1))])]),
            ("login-ask", [Card(kind: .ask, title: "May Claude use your github.com login?", text: "To see which pull requests wait for your review", detail: "In your Safari. Asked once; you can take it back under Access. Risky steps are still asked every time.", buttons: [.init(title: "Allow", tag: .yes(1), strong: true), .init(title: "Don’t allow", tag: .no(1))])]),
            ("front-mail", [Engine.front(ask(.safariOnce, "Read out the newest mail from Sam", "mail.google.com"))!]),
            ("front-app", [Engine.front(ask(.appOnce, "Read what Sam wrote", "Messages"))!]),
            ("front-turn", [Engine.front(ask(.yourTurn, "I’ll go on once you’re in.", "university.example"))!, Card(kind: .hidden, title: "Claude is working, hidden", text: "Download the October invoice", buttons: [stop], count: 1)]),
            ("front-prove", [Engine.front(ask(.prove, "I’ll go on once it lets you through.", "shop.example"))!]),
            ("front-switch-safari", [Engine.front(ask(.turnOn, Switch.automation.reason, Switch.automation.place, .automation))!]),
            ("front-switch-pages", [Engine.front(ask(.turnOn, Switch.javascript.reason, Switch.javascript.place, .javascript))!]),
            ("front-switch-apps", [Engine.front(ask(.turnOn, Switch.accessibility.reason, Switch.accessibility.place, .accessibility))!]),
            ("front-working", [Card(kind: .hidden, title: "Understudy is working", text: "Find the opening hours of the city library", buttons: [stop], count: 1)]),
            ("folded-ask", [Card(kind: .waits, title: "Waits for your answer", text: "Codex needs your OK", count: 1)]),
            ("folded-paused", [Card(kind: .held, title: "Paused", text: "Codex: Place the new door in the test map", count: 2)]),
            ("folded-call", [Card(kind: .call, title: "Listening", text: "Microphone on", buttons: [.init(title: "End", tag: .hangUp)]), Card(kind: .waits, title: "Waits for your answer", text: "Codex needs your OK", count: 1)]),
            ("signin-first", [SignIns.first("github.com", "Claude", "To see which pull requests wait for your review", 1)]),
            ("signin-mine", [SignIns.first("canvas.university.example", nil, "Check which assignments are due this week", 1)]),
            ("signin-ended", [SignIns.ended("github.com", "Codex", "To see which pull requests wait for your review", 1)]),
            ("signin-waiting", [SignIns.waiting("github.com", 1), Card(kind: .hidden, title: "Claude is working, hidden", text: "Download the October invoice", buttons: [stop], count: 1)]),
            ("signin-spoken", [SignIns.once("google.com", "Read out the newest mail from Sam", 1)]),
            ("signin-spoken-first", [SignIns.onceFirst("google.com", "Read out the newest mail from Sam", 1)]),
            ("screen", [Card(kind: .screen, title: "Claude is using your screen", text: "Record a short demo", buttons: [stop])]),
            ("call", [Card(kind: .call, title: "Listening", text: "Microphone on", buttons: [.init(title: "End", tag: .hangUp)]), Card(kind: .hidden, title: "Understudy is working, hidden", text: "Find the opening hours of the city library", buttons: [stop], count: 1)]),
            ("done", [Card(kind: .good, title: "Which Python version added dirs_exist_ok to shutil.copytree?", text: "Python 3.8 added the dirs_exist_ok parameter to shutil.copytree.", buttons: [.init(title: "Copy", tag: .copy(1)), .init(title: "Open page", tag: .page(1)), .init(title: "", tag: .dismiss(1))])]),
            ("done-long", [Card(kind: .good, title: "List the opening hours of all the city's libraries", text: (1...24).map { "\($0). Library number \($0): 9:00 to 18:00" }.joined(separator: "\n"), buttons: [.init(title: "Copy", tag: .copy(1)), .init(title: "", tag: .dismiss(1))])]),
            ("failed", [Card(kind: .bad, title: "Tell me how much storage my account uses", text: "The page asks for a sign-in, and I can't sign in for you. Once your logins are connected I can try again. Until then, the number is shown on the Settings page after you sign in, under Storage. " + String(repeating: "This sentence only makes the text long. ", count: 9), buttons: [.init(title: "Copy", tag: .copy(1)), .init(title: "", tag: .dismiss(1))])]),
        ]
        for (name, cards) in sets { let p = Pill(flat: true), v = p.build(cards); try onScreen(v, neck: cards.allSatisfy(\.isQuiet) ? 0 : Neck.flare, folder.appendingPathComponent("\(name).png")) }
        // One under the open box.
        let some = [
            TaskLine(id: 1, title: "Compare three hotels in Lisbon under 120 euros for the second week of March, with breakfast", status: "reading a booking site", state: .working, byUser: true),
            TaskLine(id: 2, title: "Place the new door in the test map", status: "Codex: working in Roblox Studio", state: .working, byUser: false),
            TaskLine(id: 3, title: "Cancel the old test key", status: "waiting for your answer", state: .asking, byUser: true),
            TaskLine(id: 4, title: "Put the cheapest one in my notes", status: "waiting: it comes after “Compare three hotels in Lisbon”", state: .waiting, byUser: true, canGoDown: true),
            TaskLine(id: 5, title: "Check the export window", status: "Claude Code: number 2 in line", state: .paused, byUser: false, canGoUp: true),
        ]
        let calls: [(String, Call?, String, [TaskLine])] = [
            ("box", nil, "", []), ("tasks", nil, "", some), ("box-problem", nil, "The voice isn’t answering. You can type.", []),
            ("box-starting", Call(number: 1, state: .starting), "", []),
            ("box-asking", Call(number: 1, state: .starting), "", []),
            ("box-listening", Call(number: 1, state: .listening, heard: "Find the cheapest train to Lisbon on Friday morning and add it to my"), "", []),
            ("box-listening-tasks", Call(number: 1, state: .listening, heard: "Find the cheapest train"), "", some),
            ("box-resting", Call(number: 1, state: .resting), "", some),
            ("box-resting-speaking", Call(number: 1, state: .resting, said: "The 7:09 is the cheapest, at 19 euros. I opened it in your browser."), "", Array(some.prefix(1))),
            ("box-listening-problem", Call(number: 1, state: .listening, heard: "Find the cheapest train to Lisbon", problem: "There is no connection to the internet right now. I’ll go on as soon as it is back."), "", []),
            ("box-thinking", Call(number: 1, state: .thinking, heard: "Find the cheapest train to Lisbon on Friday morning"), "", []),
            ("box-speaking", Call(number: 1, state: .speaking, heard: "Find the cheapest train to Lisbon on Friday morning", said: "The 7:09 is the cheapest, at 19 euros. I opened it in your browser."), "", []),
            ("box-speaking-long", Call(number: 1, state: .speaking, heard: "What did they decide at the meeting?", said: String(repeating: "They agreed to move the release to March, because the tests on older Macs aren’t done. ", count: 3)), "", some),
        ]
        for (name, c, why, lines) in calls {
            let b = CommandBox(flat: true)
            b.lines = { lines }
            b.talkKey = { "⌥Space" }
            b.canTalk = { true }
            b.asks = { name == "box-asking" }
            let v = b.build()
            b.sit(under: 45)
            b.show(c, why)
            // How loud a sentence was in the last second and a half.
            if name == "box-listening" { for l in [0.1, 0.3, 0.6, 0.35, 0.15, 0.5, 0.8, 0.6, 0.3, 0.1, 0.05, 0.4, 0.7, 0.5, 0.25, 0.6, 0.45, 0.2] { b.hear(l) } }
            try onScreen(v, neck: nil, folder.appendingPathComponent("\(name).png"))
        }
        // The window, with the tasks and conversations of a private copy.
        if Home.test != nil {
            let e = Engine(), talks = Conversations(Home.file("Transcripts"))
            func window(_ asks: [Card], _ now: [TaskLine]) -> MainWindow {
                MainWindow(page: { s in
                    switch s {
                    case .home: var p = e.home(asks); (p.parts[0].rows, p.parts[1].rows) = (now.filter { $0.state != .waiting }.map(Engine.line), now.filter { $0.state == .waiting }.map(Engine.line)); return p
                    case .conversations: return talks.page()
                    case .access: return e.access()
                    case .settings: return e.options(shortcutWorks: true, spent: .init(month: 0.42, day: 0.1))
                    }
                }, hint: { "⌥Space" }) { _ in }
            }
            let ask = sets.first { $0.0 == "ask" }!.1.filter { $0.kind == .ask }
            for (name, dark) in [("light", false), ("dark", true)] {
                let look = NSAppearance(named: dark ? .darkAqua : .aqua)!
                for s in MainWindow.Section.allCases { try save(window(ask, some).sample(s, NSSize(width: 1000, height: 680)), look, folder.appendingPathComponent("window-\(s)-\(name).png"), size: NSSize(width: 1000, height: s == .access ? 900 : 680)) }
            }
            // Open, allowed and signed in: what Access shows then.
            e.logins.allow("Notes" + Logins.app)
            e.desk.giveScreen(minutes: 60)
            try save(window([], []).sample(.access, NSSize(width: 1000, height: 680)), NSAppearance(named: .aqua)!, folder.appendingPathComponent("window-given-light.png"), size: NSSize(width: 1000, height: 680))
            e.takeEverythingBack()
            try save(window([], []).sample(.home, NSSize(width: 760, height: 480)), NSAppearance(named: .darkAqua)!, folder.appendingPathComponent("window-quiet-dark.png"), size: NSSize(width: 760, height: 480))
        }
        for dark in [false, true] {
            let look = NSAppearance(named: dark ? .darkAqua : .aqua)!
            for main in [true, false] {
                try save(SignInWindow.sample(site: "github.com", host: main ? "github.com" : "accounts.google.com", main: main), look, folder.appendingPathComponent("signin-window-\(main ? "main" : "popup")-\(dark ? "dark" : "light").png"), size: main ? NSSize(width: 900, height: 400) : NSSize(width: 560, height: 300))
            }
        }
    }

    /// A page as it comes with a question.
    private static func page() -> Data? {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1200, height: 800).fill()
        NSAttributedString(string: "Winter schedule 2027", attributes: [.font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.black]).draw(at: NSPoint(x: 80, y: 560))
        NSAttributedString(string: "To: all customers (1,870)\nThe new times are valid from January 4.", attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.darkGray]).draw(at: NSPoint(x: 80, y: 505))
        NSColor(srgbRed: 0.18, green: 0.44, blue: 0.87, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 80, y: 440, width: 104, height: 36), xRadius: 7, yRadius: 7).fill()
        NSAttributedString(string: "Send now", attributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: 97, y: 449))
        NSGraphicsContext.restoreGraphicsState()
        return r.cgImage.flatMap { Picture.about(CGRect(x: 80, y: 324, width: 104, height: 36), in: $0) }
    }

    /// The shape where it hangs: under a menu bar of 45 points, at a notch 59 points wide.
    private static func onScreen(_ v: NSView, neck: CGFloat?, _ file: URL) throws {
        let desk = NSRect(x: 0, y: 0, width: 880, height: 560), p = Perch(frame: desk, visible: NSRect(x: 0, y: 0, width: 880, height: 515), left: NSRect(x: 0, y: 520, width: 410.5, height: 40), right: NSRect(x: 469.5, y: 520, width: 410.5, height: 40))
        let fit = v.fittingSize, size = neck == 0 ? NSSize(width: max(fit.width, p.notch), height: fit.height) : fit
        if neck == nil || neck == 0 { (v as? Shape)?.top = 0 }
        let shape = try picture(v, NSAppearance(named: .darkAqua)!, size: size)
        let all = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1760, pixelsHigh: 1120, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        all.size = desk.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: all)
        NSColor(srgbRed: 0.37, green: 0.53, blue: 0.66, alpha: 1).setFill()
        desk.fill()
        NSColor(srgbRed: 0.3, green: 0.43, blue: 0.54, alpha: 1).setFill()
        NSRect(x: 0, y: 515, width: 880, height: 45).fill()
        for (t, x) in [("Notes   File   Edit   Format   View   Window", 16.0), ("a  b  c  d  e  f  g  h  i  j     Mon 5 Jan", 590)] { NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]).draw(at: NSPoint(x: x, y: 529)) }
        if let neck {
            let r = Neck.frame(p, flare: neck), d = Neck.Drawing(frame: NSRect(origin: .zero, size: r.size))
            d.flare = neck
            over(try picture(d, NSAppearance(named: .darkAqua)!, size: r.size), r)
        }
        over(shape, neck == nil ? p.hanging(size) : p.below(size))
        // Last and a little lighter, so that one sees what it hides.
        NSColor(white: 0.12, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 410.5, y: 520, width: 59, height: 50), xRadius: 9, yRadius: 9).fill()
        NSGraphicsContext.restoreGraphicsState()
        try all.representation(using: .png, properties: [:])?.write(to: file)
    }

    private static func over(_ r: NSBitmapImageRep, _ to: NSRect) { r.draw(in: to, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil) }
    private static func save(_ v: NSView, _ look: NSAppearance, _ file: URL, size: NSSize? = nil) throws { try picture(v, look, size: size).representation(using: .png, properties: [:])?.write(to: file) }
    private static func picture(_ v: NSView, _ look: NSAppearance, size wanted: NSSize? = nil) throws -> NSBitmapImageRep {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.borderless], backing: .buffered, defer: true) // never ordered in
        w.isReleasedWhenClosed = false
        w.appearance = look
        let size = wanted ?? (v.fittingSize.width > 0 ? v.fittingSize : v.frame.size)
        w.setContentSize(size)
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(v.bounds.width * 2)), pixelsHigh: Int(ceil(v.bounds.height * 2)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw Failure("no picture") }
        r.size = v.bounds.size
        look.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: r) }
        return r
    }
}
