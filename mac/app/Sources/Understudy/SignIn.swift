import AgentCore
import AppKit

/// Where the user signs in to one site by themselves. Opened only by their own click, on the pill or in the menu.
@MainActor
final class SignInWindow: NSObject, NSWindowDelegate {
    /// Without a menu bar of its own, the app has to pass on the everyday shortcuts. Pasting from a password manager depends on it.
    final class Window: NSWindow {
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            let edit: [String: Selector] = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:")), "w": #selector(performClose(_:))]
            if e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, let s = e.charactersIgnoringModifiers.flatMap({ edit[$0.lowercased()] }), NSApp.sendAction(s, to: nil, from: self) { return true }
            return super.performKeyEquivalent(with: e)
        }
    }
    /// A window with the bar that says whose page it is.
    private struct Shown { let window: Window, page: SignInPage, lock: NSImageView, host: NSTextField, note: NSTextField }

    let site: String
    private let accounts: Accounts, ended: (Bool) -> Void
    private var all: [Shown] = [], over = false, done: NSButton?

    /// `ended` is told once whether a login was saved.
    init(_ a: Accounts, _ site: String, ended: @escaping (Bool) -> Void) { (accounts, self.site, self.ended) = (a, site, ended) }

    func open() {
        let clickedIn = NSWorkspace.shared.frontmostApplication
        Task {
            let store = await accounts.draft(site), start = await accounts.start(site)
            guard !over else { return }
            let p = SignInPage(store)
            add(p, main: true)
            // Some sites answer only with "www." in front.
            if let h = start.host(), h == site { p.other = URL(string: "https://www.\(h)/") }
            p.go(start)
            // Reading the saved login can take a moment. If the user has gone elsewhere since the click, the window must not take the keyboard there;
            // the pill has "Show Window".
            if NSApp.isActive || NSWorkspace.shared.frontmostApplication == clickedIn { show() } else { all.forEach { $0.window.orderFront(nil) } }
        }
    }
    /// Only after the user's own click. Without "ignoring" macOS leaves an app that has no Dock icon behind the others: the window opened, but
    /// the keyboard stayed with the app in front.
    static func front() {
        if let f = NSWorkspace.shared.frontmostApplication, f != .current { (before, earlier) = (f, f) }
        // They may go to other apps from the window, such as for a code, and then come from there.
        watcher = watcher ?? NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                // One that is there for a moment only wasn't the user: a hidden app that came forward by itself, and that Backstage sent back.
                if a == .current { if since.timeIntervalSinceNow > -0.5 { before = earlier } }
                else if let a, a.activationPolicy == .regular { (earlier, before, since) = (since.timeIntervalSinceNow > -0.5 ? earlier : before, a, Date()) }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    /// The app the user was in gets the keyboard back. Otherwise it would stay here, where no window is left. Not when they have gone elsewhere.
    static func giveBack() {
        guard !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        defer { if let watcher { NSWorkspace.shared.notificationCenter.removeObserver(watcher) }; (watcher, before, earlier) = (nil, nil, nil) }
        guard NSApp.isActive, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey }) else { return }
        // It may have quit meanwhile. Then the one whose window lies in front, or the Finder.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let next = list.lazy.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { ($0[kCGWindowOwnerPID as String] as? pid_t).flatMap(NSRunningApplication.init(processIdentifier:)) }.first { $0 != .current && $0.activationPolicy == .regular }
        guard let b = before.flatMap({ $0.isTerminated ? nil : $0 }) ?? next ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return }
        NSApp.yieldActivation(to: b)
        b.activate()
    }
    private static var before: NSRunningApplication?, earlier: NSRunningApplication?, since = Date.distantPast, watcher: NSObjectProtocol?
    func show() {
        Self.front()
        all.forEach { $0.window.makeKeyAndOrderFront(nil); $0.window.orderFrontRegardless() }
    }

    private func add(_ p: SignInPage, main: Bool) {
        let s = Self.build(p, site: site, main: main)
        for (b, f) in [(s.done, #selector(finish)), (s.cancel, #selector(cancel))] { b?.target = self; b?.action = f }
        if main { done = s.done }
        let shown = s.shown
        shown.window.delegate = self
        p.changed = { Self.update(shown) }
        p.closed = { [weak self] in if !main { self?.drop(shown.window) } }
        p.opened = { [weak self] q in
            guard let self, !over, all.count < 4 else { return false }
            add(q, main: false)
            all.last?.window.makeKeyAndOrderFront(nil)
            return true
        }
        all.append(shown)
        Self.update(shown)
        shown.window.center()
    }
    private func drop(_ w: NSWindow) {
        guard let i = all.firstIndex(where: { $0.window === w }) else { return }
        let s = all.remove(at: i)
        s.page.stop()
        s.window.orderOut(nil)
    }

    @objc private func finish() {
        guard !over, let first = all.first else { return }
        done?.isEnabled = false
        Task {
            do {
                if try await accounts.keep(first.page.web.configuration.websiteDataStore, for: site, host: first.page.host, while: { [weak self] in self?.over == false }) { return end(true) }
                say("\(site) hasn’t saved a login yet. Finish signing in first, or cancel.")
            } catch { say("It could not be saved: \(error).") }
            done?.isEnabled = true
        }
    }
    private func say(_ t: String) { if let s = all.first { (s.note.stringValue, s.note.textColor) = (t, .systemOrange) } }
    @objc func cancel() { end(false) }
    private func end(_ saved: Bool) {
        guard !over else { return }
        over = true
        for s in all { drop(s.window) }
        Self.giveBack()
        ended(saved)
    }
    func windowShouldClose(_ w: NSWindow) -> Bool {
        if w === all.first?.window { end(false) } else { drop(w) }
        return false
    }

    // MARK: Looks

    private static func update(_ s: Shown) {
        say(s, host: s.page.host, isSecure: s.page.isSecure)
        if !s.page.note.isEmpty { (s.note.stringValue, s.note.textColor) = (s.page.note, .systemOrange) }
    }
    private static func say(_ s: Shown, host: String, isSecure: Bool) {
        s.host.stringValue = host.isEmpty ? "No address" : host + (isSecure ? "" : " (not encrypted)")
        s.host.textColor = isSecure ? .labelColor : .systemOrange
        s.lock.image = NSImage(systemSymbolName: isSecure ? "lock.fill" : "lock.open.fill", accessibilityDescription: isSecure ? "Encrypted" : "Not encrypted")
        s.lock.contentTintColor = isSecure ? .secondaryLabelColor : .systemOrange
    }

    private static func label(_ t: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(labelWithString: t)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    private static func build(_ p: SignInPage, site: String, main: Bool) -> (shown: Shown, done: NSButton?, cancel: NSButton?) {
        let lock = NSImageView(), host = label("", 13, .semibold), top = NSStackView(views: [lock, host])
        host.lineBreakMode = .byTruncatingHead // the end of the name is what tells whose it is
        top.spacing = 6
        top.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        let note = label(main ? "Sign in to \(site), then click Done. What you type here is not passed on to any agent." : "This window was opened by the page. Check the address above.", 11)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let cancel = main ? NSButton(title: "Cancel", target: nil, action: nil) : nil, done = main ? NSButton(title: "Done", target: nil, action: nil) : nil
        done?.bezelColor = .controlAccentColor // no Return, which belongs to the page
        for b in [cancel, done] { b?.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let bottom = NSStackView(views: [note, gap] + [cancel, done].compactMap { $0 })
        bottom.spacing = 8
        bottom.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        func line() -> NSBox { let b = NSBox(); b.boxType = .separator; return b }
        let stack = NSStackView(views: [top, line(), p.web, line(), bottom])
        stack.orientation = .vertical
        stack.spacing = 0
        for v in stack.views { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([top.heightAnchor.constraint(equalToConstant: 34), bottom.heightAnchor.constraint(equalToConstant: 44)])
        let size = main ? NSSize(width: 900, height: 720) : NSSize(width: 560, height: 680)
        let w = Window(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        w.title = main ? "Sign in to \(site)" : "Sign in"
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 420, height: 420)
        w.contentView = stack
        w.setContentSize(size)
        return (Shown(window: w, page: p, lock: lock, host: host, note: note), done, cancel)
    }

    /// For pictures of it, with an empty page.
    static func sample(site: String, host: String, main: Bool) -> NSView {
        let s = build(SignInPage(.nonPersistent()), site: site, main: main).shown
        say(s, host: host, isSecure: !host.isEmpty)
        let back = NSBox() // which the window draws otherwise
        (back.boxType, back.borderWidth, back.fillColor, back.contentViewMargins) = (.custom, 0, .windowBackgroundColor, .zero)
        back.contentView = s.window.contentView
        return back
    }
}

/// The logins behind the pill and the menu.
@MainActor
final class SignIns {
    let accounts: Accounts
    private let desk: () -> Desk
    /// With the question each was opened from.
    private var windows: [String: (window: SignInWindow, question: Int?)] = [:]
    init(desk: @escaping () -> Desk) { (accounts, self.desk) = (Accounts(vault: .own), desk) }
    func isOpen(_ site: String) -> Bool { windows[site] != nil }

    func open(_ site: String, from question: Int? = nil) {
        if let w = windows[site]?.window { return w.show() }
        let w = SignInWindow(accounts, site) { [weak self] saved in
            guard let self else { return }
            windows[site] = nil
            // Whoever waits for this login goes on now.
            desk().closedSignIn(site, saved: saved, from: question)
            desk().changed()
        }
        windows[site] = (w, question)
        w.open()
        desk().changed()
    }
    /// A click on the strong button of a question. Signing in is answered later, by the window.
    func yes(_ id: Int) { if let q = question(id) { open(q.detail, from: id) } else { desk().answer(id, true) } }
    func no(_ id: Int) { if let w = question(id).flatMap({ windows[$0.detail]?.window }) { w.cancel() } else { desk().answer(id, false) } }
    private func question(_ id: Int) -> Question? { desk().questions.first { $0.id == id && $0.kind.isSigningIn } }

    func forget(_ site: String) {
        windows[site]?.window.cancel()
        Self.tell(site) { try accounts.forget(site) }
        desk().changed()
    }
    /// The user must not believe that something was forgotten when it wasn't. They have just clicked, so a window is no surprise.
    static func tell(_ site: String, _ forget: () throws -> Void) {
        do { try forget() } catch {
            let a = NSAlert()
            (a.alertStyle, a.messageText, a.informativeText) = (.warning, "\(site) could not be forgotten completely", "No task can use it until \(Home.name) is opened again, but it is still on the disk (\(error)). Try again.")
            SignInWindow.front()
            a.runModal()
            SignInWindow.giveBack()
        }
    }

    /// nil for questions about something else. `name` is who asks, or nil when it is for the user's own task.
    func card(_ q: Question, for name: String?) -> Card? {
        switch q.kind {
        case .signIn where windows[q.detail] != nil, .signInOnce where windows[q.detail] != nil: Self.waiting(q.detail, q.id)
        case .signInOnce: Self.onceFirst(q.detail, q.text, q.id)
        case .signIn: accounts.logins.allows(q.detail) ? Self.ended(q.detail, name, q.text, q.id) : Self.first(q.detail, name, q.text, q.id)
        case .loginOnce: Self.once(q.detail, q.text, q.id)
        default: nil
        }
    }
    private static func buttons(_ yes: String, _ no: String, _ id: Int) -> [Card.Button] { [.init(title: yes, tag: .yes(id), strong: true), .init(title: no, tag: .no(id))] }
    static func first(_ site: String, _ name: String?, _ why: String, _ id: Int) -> Card {
        Card(kind: .ask, title: "May \(name ?? "I") use your \(site) login?", text: why, detail: "You sign in to it yourself first, in a window of \(Home.name). Agents don’t get your password. Asked once, for all agents; you can take it back under Access.", buttons: buttons("Sign In…", "Don’t allow", id))
    }
    static func ended(_ site: String, _ name: String?, _ why: String, _ id: Int) -> Card {
        Card(kind: .ask, title: "Please sign in to \(site) again", text: why, detail: "Your login there seems to have ended. \(name ?? "Your task") waits until you are done.", buttons: buttons("Sign In…", "Not now", id))
    }
    static func waiting(_ site: String, _ id: Int) -> Card {
        Card(kind: .ask, title: "Waiting for you to sign in to \(site)", text: "Sign in there, then click Done in the window.", buttons: [.init(title: "Show Window", tag: .yes(id)), .init(title: "Cancel", tag: .no(id))])
    }
    static func onceFirst(_ site: String, _ why: String, _ id: Int) -> Card {
        Card(kind: .ask, title: "May I use your \(site) login for this task?", text: why, detail: "You sign in to it yourself first, in a window of \(Home.name). The task was spoken, and this login also opens your messages. So this is asked every time.", buttons: buttons("Sign In…", "Don’t allow", id))
    }
    static func once(_ site: String, _ why: String, _ id: Int) -> Card {
        Card(kind: .ask, title: "May I use your \(site) login for this task?", text: why, detail: "It was spoken, and this login also opens your messages. So this is asked every time.", buttons: buttons("Allow", "Don’t allow", id))
    }
}
