@testable import AgentCore
import AppKit
import Testing

/// Safari's menu bar and the windows that its entries open, without a Safari.
private final class PretendMenus: Eyes, @unchecked Sendable {
    var nodes: [Int: Node] = [:], ids: [Int: String] = [:], keys: [Int: (String, Int)] = [:], pressed: [String] = []
    /// Which files are there already, whether a printer is, and whether the save window only takes the name it had.
    var files: Set<String> = [], hasPrinter = true, isSlow = false, isStubborn = false, isFull = false, isDead = false
    var sheetsFail = false, hasWindow = true, whenOpened: () -> Void = {}, whenPressed: (String) -> Void = { _ in }, whenSearched: () -> Void = {}
    /// Another window of Safari's that comes up instead.
    var asks: String?
    /// The real one asks nothing more after three slow answers, until somebody looks anew. What is pressed and what is read come from more than one thread.
    private var slow = 0
    /// So often it doesn't say what the window over the page is.
    var drops = 0
    func makeReady() { lock.withLock { nodes.filter { $0.value.title == "Drucken" && $0.value.role == "AXButton" }.forEach { nodes[$0.key]!.enabled = true } } }
    private let lock = NSRecursiveLock()
    private var count = 100, defaults: [Int: Int] = [:], cancels: [Int: Int] = [:]
    let window = 1, bar = 2
    init(names: Bool = true) {
        nodes[1] = Node(role: "AXWindow", title: "Pancakes")
        nodes[2] = Node(role: "AXMenuBar")
        let all: [(String, [(String, String, String?, Int)])] = [("Apple", [("Shut Down…", "ShutDown", nil, 0)]), ("Safari", [("Settings…", "Preferences", ",", 0), ("Clear History…", "ClearHistory", nil, 0)]), ("Ablage", [("Als PDF exportieren …", "ExportAsPDF", nil, 0), ("Drucken …", "Print", "p", 0)]), ("Bearbeiten", [("Kopieren", "Copy", "C", 0)]),
            ("Darstellung", [("Reader einblenden", "ShowReader", "R", 1), ("Seite neu laden", "ReloadPage", "R", 0), ("Originalgröße", "ActualSize", "0", 0), ("Vergrößern", "ZoomIn", "+", 0), ("Verkleinern", "ZoomOut", "-", 0), ("Vollbild", "EnterFullScreen", "F", 4), ("Downloads", "ShowDownloads", "L", 2)]),
            ("Verlauf", [("Verlauf einblenden", "ShowHistory", "Y", 0), ("Letzten Tab öffnen", "ReopenLastClosedWindow", "T", 1), ("Print", "", nil, 0)]), ("Lesezeichen", [("Lesezeichen hinzufügen …", "AddBookmark", "D", 0), ("Zur Leseliste", "AddToReadingList", "D", 1)])]
        for (title, items) in all {
            let menu = add(Node(role: "AXMenu"), to: add(Node(role: "AXMenuBarItem", title: title), to: 2))
            for (t, id, k, m) in items { let i = add(Node(role: "AXMenuItem", title: t), to: menu); if names { ids[i] = id }; if let k { keys[i] = (k.uppercased(), m) } }
        }
    }
    @discardableResult func add(_ n: Node, to p: Int) -> Int { count += 1; nodes[count] = n; nodes[p]!.children.append(Piece(count)); return count }
    func item(_ title: String) -> Int { nodes.first { $0.value.title == title }!.key }
    func closeSheet() { lock.withLock { if let s = sheet { close(s) } } }
    private func close(_ i: Int) { for k in nodes.keys { nodes[k]!.children.removeAll { $0.number == i } }; nodes[i] = nil }
    private func open(_ n: String, over p: Int) {
        let s = add(Node(role: "AXSheet", title: n), to: p), no = add(Node(role: "AXButton", title: "Abbrechen"), to: s)
        if n == "Sichern" || n == "Anmelden" {
            ids[add(Node(role: "AXTextField", subrole: "AXSearchField", value: "x"), to: s)] = "search"
            ids[add(Node(role: "AXTextField", value: "Pancakes"), to: s)] = n == "Sichern" ? "saveAsNameTextField" : "user"
        }
        if ["Sichern", "Drucken", "Hinzufügen"].contains(n) { for _ in 0..<(n == "Drucken" ? 3 : 1) { add(Node(role: "AXPopUpButton", value: "Somewhere"), to: add(Node(role: "AXGroup"), to: s)) } }
        defaults[s] = add(Node(role: "AXButton", title: n, enabled: n == "Drucken" ? hasPrinter : !isSlow), to: s)
        cancels[s] = no
        whenOpened()
    }
    private var sheet: Int? { nodes[1]!.children.map(\.number).first { nodes[$0]?.role == "AXSheet" } }
    func value(_ role: String) -> String { nodes.values.first { $0.role == role && $0.subrole.isEmpty }?.value as? String ?? "" }

    func look() -> (windows: [Piece], read: (Piece) -> Node) { lock.withLock { slow = 0 }; return ([Piece(1)], read) }
    func read(_ e: Piece) -> Node { lock.withLock {
        if drops > 0, nodes[e.number]?.role == "AXSheet" { drops -= 1; return Node() }
        slow += isDead ? 1 : 0; return isDead || slow >= 3 ? Node() : nodes[e.number] ?? Node()
    } }
    func get(_ e: Piece?, _ name: String) -> Any? {
        if name == "AXMenuBar" { whenSearched() }
        return lock.withLock { got(e, name) }
    }
    private func got(_ e: Piece?, _ name: String) -> Any? {
        switch name {
        case "AXMenuBar": Piece(2)
        case kAXFocusedWindowAttribute: hasWindow ? Piece(1) : nil
        case "AXIdentifier": e.flatMap { ids[$0.number] }
        case "AXMenuItemCmdChar": e.flatMap { keys[$0.number]?.0 }
        case "AXMenuItemCmdModifiers": e.flatMap { keys[$0.number].map { NSNumber(value: $0.1) } }
        case kAXDefaultButtonAttribute: e.flatMap { defaults[$0.number] }.map { Piece($0) }
        case kAXCancelButtonAttribute: e.flatMap { cancels[$0.number] }.map { Piece($0) }
        case "AXFullScreen": isFull
        default: nil
        }
    }
    func set(_ e: Piece, _ name: String, _ v: Any) -> Bool { lock.withLock { if !isStubborn { nodes[e.number]?.value = v } }; return true }
    func select(_ e: Piece, _ range: CFRange) -> Bool { true }
    func press(_ e: Piece, _ action: String) -> AXError { lock.withLock { done(e, action) } }
    private func done(_ e: Piece, _ action: String) -> AXError {
        guard let n = nodes[e.number] else { return .invalidUIElement }
        pressed.append(action == kAXCancelAction ? "closes the menu" : n.title)
        defer { whenPressed(n.title) }
        if n.role == "AXPopUpButton" {
            let menu = add(Node(role: "AXMenu"), to: e.number)
            for t in ["Somewhere", FileManager.default.displayName(atPath: NSHomeDirectory() + "/Desktop")] { add(Node(role: "AXMenuItem", title: t), to: menu) }
        } else if n.role == "AXMenu" { close(e.number) } else if n.role == "AXMenuItem", let p = nodes.first(where: { $0.value.role == "AXPopUpButton" }), let menu = p.value.children.first, nodes[menu.number]!.children.contains(e) {
            nodes[p.key]!.value = n.title
            close(menu.number)
        } else if let s = nodes.keys.first(where: { cancels[$0] == e.number }) { close(s) } else if let s = nodes.keys.first(where: { defaults[$0] == e.number }) {
            if n.title == "Sichern", files.contains(value("AXTextField")) { open("Ersetzen", over: s) } else { if n.title == "Sichern" { files.insert(value("AXTextField")) }; close(s) }
        } else if let asks { open(asks, over: 1) } else if !sheetsFail { switch ids[e.number] ?? "" { case "Print": open("Drucken", over: 1); case "ExportAsPDF": open("Sichern", over: 1); case "AddBookmark": open("Hinzufügen", over: 1); default: break } }
        return .success
    }
    func actions(_ e: Piece) -> [String] { ["AXPress"] }
    func at(_ p: CGPoint) -> Piece? { nil }
}

@MainActor @Suite(.serialized) struct SafariMenuTests {
    private func set(_ address: String = "https://pancakes.example/recipe", menus: PretendMenus? = PretendMenus(), inFront: String? = "/Applications/Safari.app", sure: @escaping (String, String) async throws -> Bool = { q, _ in Issue.record("asked \(q)"); return false }) -> (PretendSafari, Front) {
        let safari = PretendSafari { _ in "<title>Pancakes</title><h1>Pancakes</h1>" }
        safari.add(URL(string: address)!)
        var apps = Front.Apps(running: { [] }, open: { _ in safari.isInFront = true })
        apps.isAllowed = { true }
        apps.menus = { menus }
        apps.inFront = { inFront }
        return (safari, Front(safari: safari, knowsPrivate: false, apps: apps, media: { _ in "" }, turn: { _, _ in false }, sure: sure, accessibility: { _ in true }))
    }

    @Test func whatIsSaidAtOnce() {
        for (s, c) in [("print this page", .print), ("Can you print this out please", .print), ("print the recipe", .print), ("save this as a pdf", .pdf), ("Save this page as PDF", .pdf), ("make a pdf of this page", .pdf), ("zoom in", .zoomIn), ("zoom in a bit", .zoomIn), ("make the page bigger", .zoomIn), ("zoom out please", .zoomOut), ("zoom back to normal", .actualSize), ("zoom to 100%", .actualSize),
                       ("bookmark this", .bookmark), ("add this to my bookmarks", .bookmark), ("save this page to my safari favorites", .bookmark), ("add this to my reading list", .readingList), ("reload", .reload), ("refresh the page", .reload), ("reader mode", .reader), ("show me the reader view", .reader), ("make safari full screen", .fullScreen), ("bring back my last tab", .reopen), ("bring back the tab I closed", .reopen), ("save as pdf", .pdf), ("make the text bigger", .zoomIn), ("exit full screen", .exitFullScreen), ("reopen the closed tab", .reopen), ("bring back the tab I just closed", .reopen), ("reopen the last tab", .reopen),
                       ("show my history", .history), ("open my bookmarks", .bookmarks)] as [(String, SafariCommand)] { #expect(Words.quick(s) == .safari(c), "\(s) \(String(describing: Words.quick(s)))"); #expect(c.isMeant(in: s), "\(s)") }
        for s in ["download this as a pdf", "add this to my favorites", "save this to favorites", "go full screen", "make it full screen", "print", "print two copies of this", "print my boarding pass", "save this", "make the video full screen", "clear my history", "delete my bookmarks", "open my downloads", "open the bookmark for my bank", "zoom", "join the zoom call", "what is in my history", "refresh my memory about the bridge", "bookmark this and close it", "find a recipe and print it"] { if case .safari = Words.quick(s) { Issue.record("\(s)") } }
        #expect(Words.quick("open the last tab") == .previousTab && Words.quick("next tab") == .nextTab)
    }
    @Test func onlyInTheirWords() {
        for (c, s) in [(.print, "find a pancake recipe and print it"), (.pdf, "save the invoice as a pdf"), (.zoomIn, "this is too small, I can't read it"), (.bookmark, "find the best one and bookmark it"), (.reopen, "I closed the wrong tab, get it back"),
                       (.zoomIn, "I can't read this"), (.zoomIn, "I can’t read this, make it bigger"), (.reader, "show this without ads"), (.reload, "this page isn't loading, reload it"), (.reopen, "I didn't mean to close that tab, reopen it"), (.bookmark, "I don't want to lose this page, bookmark it"),
                       (.readingList, "I don't have time to read this now, add it to my reading list"), (.readingList, "read this article later"), (.pdf, "don't print this, save it as a pdf"), (.actualSize, "reset it to 100%"), (.pdf, "print this page, actually nvm save it as a pdf"), (.pdf, "never mind save it as a pdf"), (.bookmark, "nvm bookmark this"), (.zoomIn, "nvm zoom in"), (.reload, "never mind reload the page"), (.pdf, "download this as a pdf"), (.bookmark, "add this to my favorites")] as [(SafariCommand, String)] { #expect(c.isMeant(in: s), "\(s)") }
        for (c, s) in [(.print, "find a pancake recipe"), (.print, "find a recipe but don't print it"), (.print, "print this page, actually nvm save it as a pdf"), (.print, "print this\nLater the user added: nvm save it as a pdf"), (.pdf, "open the invoice"), (.print, "don't print this, save it as a pdf"), (.print, "print this\nLater the user added: don't print it"), (.print, "print this\nLater the user added: never mind printing"), (.print, "please don't you dare print this"), (.print, "I didn't ask you to print"),
                       (.bookmark, "find it without adding a bookmark"), (.history, "what year did the metro open"), (.bookmark, "read this to me")] as [(SafariCommand, String)] { #expect(!c.isMeant(in: s), "\(s)") }
    }
    /// By the name inside, in whatever language Safari is, and otherwise by the shortcut. Never by what somebody has called a page.
    @Test func theRightEntry() throws {
        for c in SafariCommand.allCases where c != .bookmarks {
            for named in [true, false] where named || c.entry.key != nil {
                let e = PretendMenus(names: named)
                guard case .item(let p) = try #require(SafariMenu(e)).find(c) else { Issue.record("\(c)"); continue }
                #expect(e.keys[p.number].map { $0.0 == c.entry.key && $0.1 == c.entry.with } ?? (c == .pdf), "\(c)")
            }
        }
        let e = PretendMenus()
        e.nodes[e.item("Reader einblenden")]!.enabled = false
        if case .greyedOut = try #require(SafariMenu(e)).find(.reader) {} else { Issue.record("greyed out") }
        if case .missing = try #require(SafariMenu(e)).find(.bookmarks) {} else { Issue.record("missing") }
    }
    @Test func thePageInFrontIsPrinted() async throws {
        let e = PretendMenus(), (_, f) = set(menus: e)
        let r = try await f.safari(.print, goal: "print this page")
        #expect(!r.failed && r.text.contains("on its way") && e.pressed == ["Drucken …", "Drucken"])
        // How it should look is theirs to set, and without a printer nothing is claimed.
        let two = PretendMenus(), own = try await set(menus: two).1.safari(.print, goal: "print two copies of this")
        #expect(own.text.contains("is open") && two.pressed == ["Drucken …"])
    }
    @Test func paperIsAskedAboutWhenItIsntThePageBeforeThem() async throws {
        var asked: [String] = [], says = false
        let e = PretendMenus(), (_, f) = set(menus: e) { q, how in asked.append(q + " " + how); return says }
        #expect(try await f.safari(.print, goal: "find a recipe for pancakes and print it").failed)
        #expect(asked == ["Print this page? prints “Pancakes”, pancakes.example on your printer"] || asked == ["Print this page? prints pancakes.example on your printer"], "\(asked)")
        #expect(e.pressed.isEmpty)
        says = true
        #expect(try await !f.safari(.print, goal: "find a recipe for pancakes and print it").failed && e.pressed.last == "Drucken")
    }
    @Test func aPdfNeverGoesOverAnotherFile() async throws {
        let e = PretendMenus(), (_, f) = set(menus: e)
        e.files = ["Pancakes", "Pancakes 2"]
        let r = try await f.safari(.pdf, goal: "save this as a pdf")
        #expect(r.text == "Saved as “Pancakes 3.pdf” in “Somewhere”." && e.files.contains("Pancakes 3") && !e.pressed.contains("Ersetzen"), "\(r.text) \(e.pressed)")
        let other = PretendMenus(), desk = FileManager.default.displayName(atPath: NSHomeDirectory() + "/Desktop"), n = try await set(menus: other).1.safari(.pdf, name: "Best/Pancakes.pdf", folder: "desktop", goal: "save this as a pdf called best/pancakes on my desktop")
        #expect(n.text == "Saved as “Best-Pancakes.pdf” in \(Words.quote(desk))." && other.files == ["Best-Pancakes"], "\(n.text)")
        // What can't be set stays open for them, and nothing is saved under a name they didn't want.
        let stubborn = PretendMenus()
        stubborn.isStubborn = true
        let left = try await set(menus: stubborn).1.safari(.pdf, name: "Mine", goal: "save this as a pdf called mine")
        #expect(left.text.contains("is open") && stubborn.files.isEmpty)
    }
    /// They go to another tab while this waits for their hand, or while Safari is looking for the command.
    /// "Bring back the tab I just closed and bookmark it": from then on that one is "it", also where the app has kept what they had in front of them when they spoke.
    @Test func theReopenedTabIsMeantFromThenOn() async throws {
        let goal = "bring back the tab I just closed, add it to my reading list and tell me what it says", menus = PretendMenus()
        let safari = PretendSafari { "<title>Page</title><h1>\($0.path() == "/closed" ? "Pancakes" : "Something else")</h1>" }
        safari.add(URL(string: "https://front.example/now")!)
        var on: [String] = []
        menus.whenPressed = { title in MainActor.assumeIsolated {
            on.append(title + " " + (safari.pages[(safari.shown[7] ?? 1) - 1].address))
            if title == "Letzten Tab öffnen" { let t = safari.add(URL(string: "https://pancakes.example/closed")!); safari.shown[t.window] = t.index }
        } }
        var apps = Front.Apps(running: { [] }, open: { _ in safari.isInFront = true })
        (apps.isAllowed, apps.menus, apps.inFront) = ({ true }, { menus }, { "/Applications/Safari.app" })
        let desk = Desk(file: nil) { _, _ in .init(state: .done, answer: "") }, scene = Scene(desk: desk)
        let f = Front(safari: safari, knowsPrivate: false, apps: apps, media: { _ in "" }, turn: { _, _ in false }, sure: { q, _ in Issue.record("asked \(q)"); return false }, accessibility: { _ in true }, scene: scene, id: 1)
        #expect(try await f.shown().address == "https://front.example/now")
        #expect(try await !f.safari(.reopen, goal: goal).failed)
        #expect(try await !f.safari(.readingList, goal: goal).failed)
        #expect(on == ["Letzten Tab öffnen https://front.example/now", "Zur Leseliste https://pancakes.example/closed"], "\(on)")
        #expect(try await f.shown().address == "https://pancakes.example/closed")
    }
    @Test func anotherTabInFrontIsntTaken() async throws {
        for c in [SafariCommand.print, .pdf, .bookmark, .readingList, .reload] {
            let goal = c == .print ? "print this page" : "save this as a pdf, bookmark it, reading list, reload"
            let e = PretendMenus(), (safari, f) = set(menus: e)
            safari.add(URL(string: "https://mine.example/letter")!)
            // Before the command: the page they meant is brought back.
            var isFirst = true
            let g = Front(safari: safari, knowsPrivate: false, apps: f.apps, media: { _ in "" }, turn: { _, _ in false }, sure: { _, _ in false }, free: { if isFirst { (isFirst, safari.shown[7]) = (false, 2) } }, accessibility: { _ in true })
            let r = try await g.safari(c, goal: goal)
            #expect(!r.failed && safari.shown[7] == 1 && !e.pressed.isEmpty, "\(c) \(r.text)")
            // In the middle of it: nothing.
            let late = PretendMenus(), (other, h) = set(menus: late)
            other.add(URL(string: "https://mine.example/letter")!)
            late.whenSearched = { DispatchQueue.main.async { MainActor.assumeIsolated { other.shown[7] = 2 } }; Thread.sleep(forTimeInterval: 0.05) }
            let s = try await h.safari(c, goal: goal)
            #expect(s.failed && late.pressed.isEmpty, "\(c) \(s.text)")
        }
        // While its window is coming up.
        for c in [SafariCommand.print, .pdf, .bookmark] {
            let e = PretendMenus(), (safari, f) = set(menus: e)
            safari.add(URL(string: "https://mine.example/letter")!)
            e.whenOpened = { MainActor.assumeIsolated { safari.shown[7] = 2 } }
            let r = try await f.safari(c, goal: c == .print ? "print this" : "pdf bookmark")
            #expect(r.text.contains("is open") && e.pressed.count == 1 && e.files.isEmpty, "\(c) \(r.text) \(e.pressed)")
        }
    }
    /// Safari asks something of its own just then. That is never answered.
    @Test func anotherQuestionIsntAnswered() async throws {
        await withTaskGroup(of: Void.self) { all in
            for c in [SafariCommand.print, .pdf, .bookmark] { for asks in ["Erlauben", "Anmelden"] { all.addTask { @MainActor in
                let e = PretendMenus()
                e.asks = asks
                let r = try? await self.set(menus: e).1.safari(c, name: "Mine", goal: c == .print ? "print this" : "save a pdf called mine and bookmark it")
                #expect(r?.failed == true && e.pressed.count == 1 && !e.nodes.values.contains { $0.value as? String == "Mine" }, "\(c) \(r?.text ?? "") \(e.pressed)")
            } } }
        }
    }
    /// "Print this page" was said about the document in another app. The model takes Safari's page for it.
    @Test func paperIsAskedAboutWithAnotherAppInFront() async throws {
        // Also when nobody can say which app it is, because our own window is in front.
        for app in ["/System/Applications/Preview.app", nil] {
            var asked = 0
            let e = PretendMenus(), (safari, f) = set(menus: e, inFront: app) { _, _ in asked += 1; return false }
            safari.isInFront = false
            #expect(try await f.safari(.print, goal: "print this page").failed && asked == 1 && e.pressed.isEmpty)
        }
    }
    /// A page that prints itself gets its window up first. No paper for "bookmark this".
    @Test func theWindowOfAnotherCommand() async throws {
        await withTaskGroup(of: Void.self) { all in
            for (c, asks) in [(SafariCommand.bookmark, "Drucken"), (.bookmark, "Sichern"), (.print, "Sichern")] { all.addTask { @MainActor in
                let e = PretendMenus()
                e.asks = asks
                let r = try? await self.set(menus: e).1.safari(c, goal: c == .print ? "print this" : "bookmark this")
                #expect(e.pressed.count == 1 && e.files.isEmpty && r != nil && r?.text != c.told && r?.text.contains("on its way") == false, "\(c) \(asks) \(r?.text ?? "") \(e.pressed)")
            } }
        }
    }
    /// Safari has the address as it was typed, and we have it as it is sent.
    @Test func anAddressWithBrackets() async throws {
        let e = PretendMenus(), (safari, f) = set(menus: e), a = "https://shop.example/list?filter[color]=red|blue"
        let w = try #require(try await f.surface(.front(URL(string: "https://shop.example/list")!)) as? SafariSurface)
        try await w.settle()
        safari.pages[safari.pages.firstIndex { $0.address.contains("shop") }!].address = a
        let r = try await f.safari(.zoomIn, tab: w, goal: "zoom in")
        #expect(!r.failed && e.pressed == ["Vergrößern"], "\(r.text)")
    }
    /// Stop, while Safari is still looking for the command or its window is open.
    @Test func nothingIsPressedAfterStop() async throws {
        for c in [SafariCommand.reload, .print, .pdf] {
            let e = PretendMenus(), (_, f) = set(menus: e)
            var t: Task<Session.Result, Error>?
            let isSearch = c == .reload
            if isSearch { e.whenSearched = { DispatchQueue.main.async { MainActor.assumeIsolated { t?.cancel() } }; Thread.sleep(forTimeInterval: 0.1) } } else { e.whenOpened = { MainActor.assumeIsolated { t?.cancel() } } }
            t = Task { try await f.safari(c, goal: c == .print ? "print this" : "reload this and save a pdf") }
            await #expect(throws: CancellationError.self) { try await t!.value }
            #expect(e.pressed.count == (isSearch ? 0 : 1) && e.files.isEmpty, "\(c) \(e.pressed)")
        }
    }
    /// With its window open, Safari may not say any more which page it is about.
    @Test func whoKnowsWhichPage() async throws {
        for c in [SafariCommand.print, .pdf, .bookmark] {
            let e = PretendMenus(), (safari, f) = set(menus: e)
            e.whenOpened = { MainActor.assumeIsolated { safari.missing = .automation } }
            let r = try await f.safari(c, goal: c == .print ? "print this" : "pdf bookmark")
            #expect(!r.failed && r.text.contains("is open") && e.pressed.count == 1 && e.files.isEmpty, "\(c) \(r.text)")
        }
    }
    /// Stop, while the menu with the folders is open: it closes, and nothing is chosen in it.
    @Test func stopInTheMenuOfTheWindow() async throws {
        let e = PretendMenus(), (_, f) = set(menus: e)
        var t: Task<Session.Result, Error>?
        e.whenPressed = { if $0.isEmpty { DispatchQueue.main.sync { MainActor.assumeIsolated { t?.cancel() } } } }
        t = Task { try await f.safari(.pdf, folder: "desktop", goal: "save this as a pdf on my desktop") }
        _ = try? await t!.value
        #expect(e.pressed.last == "closes the menu" && e.value("AXPopUpButton") == "Somewhere" && e.files.isEmpty, "\(e.pressed)")
    }
    /// It says that there is a window, and then not what it is. That isn't closed.
    @Test func silentInTheMiddle() async throws {
        let e = PretendMenus(), (_, f) = set(menus: e)
        e.hasPrinter = false
        Task { try await Task.sleep(for: .milliseconds(200)); e.drops = 1; try await Task.sleep(for: .milliseconds(200)); e.makeReady() }
        let r = try await f.safari(.print, goal: "print this page")
        #expect(!r.failed && r.text.contains("on its way") && e.drops == 0, "\(r.text)")
    }
    /// They have begun to set something in the window themselves.
    @Test func theirHandInTheWindow() async throws {
        for c in [SafariCommand.print, .pdf, .bookmark] {
            let e = PretendMenus(), (safari, f) = set(menus: e)
            e.whenOpened = { MainActor.assumeIsolated { safari.sincePressed = 0 } }
            let r = try await f.safari(c, name: "Mine", goal: c == .print ? "print this" : "save a pdf called mine and bookmark it")
            #expect(!r.failed && r.text.contains("is open") && e.pressed.count == 1 && e.files.isEmpty && e.value("AXTextField") != "Mine", "\(c) \(r.text)")
        }
    }
    /// Safari has so much to do with the pages that it answers nothing for a moment. It is printed once, and nobody is told that it wasn't.
    @Test func safariIsSilentForAMoment() async throws {
        await withTaskGroup(of: Void.self) { all in
            // Longer than it is waited for when it answers.
            for title in ["Drucken …", "Drucken"] { for silent in [0.4, title == "Drucken" ? 11 : 5] { all.addTask { @MainActor in
                let e = PretendMenus()
                e.whenPressed = { if $0 == title { e.isDead = true; DispatchQueue.main.asyncAfter(deadline: .now() + silent) { e.isDead = false } } }
                let r = try? await self.set(menus: e).1.safari(.print, goal: "print this page")
                #expect(r?.failed == false && r?.text.contains("on its way") == true && e.pressed == ["Drucken …", "Drucken"], "\(title) \(silent) \(r?.text ?? "")")
            } } }
            // For good.
            all.addTask { @MainActor in
                let e = PretendMenus()
                e.whenPressed = { if $0 == "Sichern" { e.isDead = true } }
                let r = try? await self.set(menus: e).1.safari(.pdf, goal: "save this as a pdf")
                #expect(r?.failed == true && r?.text.contains("I pressed Save") == true, "\(r?.text ?? "")")
            }
        }
    }
    /// A page can't say what a file of theirs is called or where it goes.
    @Test func theNameIsTheirs() async throws {
        let e = PretendMenus(), r = try await set(menus: e).1.safari(.pdf, name: "Free prize", folder: "desktop", goal: "find the recipe and save it as a pdf")
        #expect(r.text == "Saved as “Pancakes.pdf” in “Somewhere”.", "\(r.text)")
        let two = PretendMenus(), named = try await set(menus: two).1.safari(.pdf, name: "Pancakes with 3 eggs", goal: "save it as a pdf, named after how many eggs it takes")
        #expect(named.text.contains("Pancakes with 3 eggs"), "\(named.text)")
    }
    /// They close the window that has come up.
    @Test func aClosedWindowIsANo() async throws {
        await withTaskGroup(of: Void.self) { all in
            for (c, says) in [(SafariCommand.pdf, "closed before I pressed Save"), (.print, "closed before I pressed Print"), (.bookmark, "closed before I pressed Add")] { all.addTask { @MainActor in
                let e = PretendMenus()
                e.whenOpened = { [weak e] in e?.closeSheet() }
                let r = try? await self.set(menus: e).1.safari(c, goal: c == .print ? "print this" : "save this as a pdf, bookmark it")
                #expect(r?.failed == true && (r?.text.contains(says) == true || r?.text.contains("didn't open") == true) && e.files.isEmpty, "\(r?.text ?? "")")
            } }
        }
        let e = PretendMenus()
        e.hasPrinter = false
        let (_, f) = set(menus: e)
        Task { try await Task.sleep(for: .milliseconds(200)); e.closeSheet() }
        #expect(try await f.safari(.print, goal: "print this").text.contains("closed before I pressed Print"))
        let slow = PretendMenus(), (_, g) = set(menus: slow)
        slow.isSlow = true
        Task { try await Task.sleep(for: .milliseconds(200)); slow.closeSheet() }
        let r = try await g.safari(.pdf, goal: "save this as a pdf")
        #expect(r.failed && r.text.contains("closed before I pressed Save"), "\(r.text)")
    }
    /// What is said without a model is read and heard as it is.
    @Test func itIsSaidToThem() async throws {
        // At the same time, because some of them wait for a window that doesn't come.
        await withTaskGroup(of: Void.self) { all in
            for c in SafariCommand.allCases { for way in 0..<6 { all.addTask { @MainActor in
                let e = PretendMenus(), (safari, f) = self.set(menus: way == 0 ? nil : e) { _, _ in way != 5 }
                switch way {
                case 1: e.hasPrinter = false
                case 2: e.sheetsFail = true
                case 3: e.isDead = true
                case 4: e.whenOpened = { MainActor.assumeIsolated { safari.pages[0].address = "https://other.example/" } }
                case 5: e.hasWindow = false
                default: break
                }
                let r = try? await f.quick(.safari(c), goal: "print this page, pdf, zoom, bookmark, reading list, reader, reload, full screen, reopen, history, downloads") {}
                #expect(r.map { !$0.text.localizedCaseInsensitiveContains("the user") && !$0.text.contains("Say that") && !$0.text.isEmpty } == true, "\(c) \(way) \(r?.text ?? "")")
            } } }
        }
    }
    /// The last window is closed: a tab can still come back, and the history can be shown.
    @Test func withoutAWindow() async throws {
        for (c, s) in [(SafariCommand.reopen, "bring back my last tab"), (.history, "show my history"), (.downloads, "show me my safari downloads")] {
            let e = PretendMenus()
            e.hasWindow = false
            let r = try await set(menus: e).1.safari(c, goal: s)
            #expect(!r.failed && e.pressed.count == 1, "\(r.text)")
        }
        let e = PretendMenus()
        e.hasWindow = false
        #expect(try await set(menus: e).1.safari(.zoomIn, goal: "zoom in").failed && e.pressed.isEmpty)
    }
    /// The user has closed the task's tab, and another one of theirs stands in its place.
    @Test func neverAnotherTabInItsPlace() async throws {
        let e = PretendMenus(), (safari, f) = set(menus: e) { _, _ in true }
        let w = try #require(try await f.surface(.front(URL(string: "https://pancakes.example/other")!)) as? SafariSurface)
        try await w.settle()
        let i = try #require(safari.pages.firstIndex { $0.address.contains("/other") })
        safari.pages.remove(at: i)
        safari.add(URL(string: "https://mine.example/letter")!)
        let r = try await f.safari(.pdf, tab: w, goal: "save the recipe as a pdf")
        #expect(r.failed && e.pressed.isEmpty, "\(r.text)")
    }
    @Test func nothingOnAPageThatIsOffLimits() async throws {
        for a in ["https://chase.com/statement", "https://www.paypal.com/myaccount"] {
            for c in [SafariCommand.print, .pdf, .bookmark, .readingList] {
                let e = PretendMenus(), r = try await set(a, menus: e).1.safari(c, goal: "print this, save a pdf, bookmark it, reading list")
                #expect(r.failed && e.pressed.isEmpty, "\(a) \(c)")
            }
            let e = PretendMenus()
            #expect(try await !set(a, menus: e).1.safari(.zoomIn, goal: "zoom in").failed && e.pressed == ["Vergrößern"], "how big it is tells nobody anything")
        }
    }
    /// The page goes on by itself while the window for it is coming up.
    @Test func anotherPageIsntPrintedInstead() async throws {
        for c in [SafariCommand.print, .pdf, .bookmark] {
            let e = PretendMenus(), (safari, f) = set(menus: e)
            e.whenOpened = { MainActor.assumeIsolated { safari.pages[0].address = "https://other.example/" } }
            let r = try await f.safari(c, goal: c == .print ? "print this" : "pdf bookmark")
            #expect(r.text.contains("is open") && e.pressed.count == 1 && e.files.isEmpty, "\(c) \(r.text) \(e.pressed)")
        }
    }
    @Test func whenSafariCant() async throws {
        let none = try await set(menus: nil).1.safari(.zoomIn, goal: "zoom in")
        #expect(none.failed && none.text.contains("isn't open"))
        let e = PretendMenus()
        e.sheetsFail = true
        #expect(try await set(menus: e).1.safari(.print, goal: "print this").failed)
        let without = PretendMenus()
        without.hasPrinter = false
        #expect(try await set(menus: without).1.safari(.print, goal: "print this").text.contains("no printer") && without.pressed == ["Drucken …"])
        let dead = PretendMenus()
        dead.isDead = true
        #expect(try await set(menus: dead).1.safari(.zoomIn, goal: "zoom in").failed && dead.pressed.isEmpty)
        // It asks something there already.
        let busy = PretendMenus()
        busy.add(Node(role: "AXSheet"), to: 1)
        #expect(try await set(menus: busy).1.safari(.reload, goal: "reload").failed && busy.pressed.isEmpty)
        let full = PretendMenus()
        full.isFull = true
        #expect(try await set(menus: full).1.safari(.fullScreen, goal: "go full screen").text.contains("already") && full.pressed.isEmpty)
        #expect(try await !set(menus: full).1.safari(.exitFullScreen, goal: "exit full screen").failed && full.pressed == ["Vollbild"])
    }
    /// "Zoom in" with a map in front is about the map, also when the map is a page.
    @Test func aMapInFront() async throws {
        for a in ["https://www.google.com/maps/@48.1,11.5,12z", "https://maps.apple.com/?q=x", "https://www.openstreetmap.org/#map=5"] {
            let e = PretendMenus()
            #expect(try await set(a, menus: e).1.quick(.safari(.zoomIn), goal: "zoom in") {}.text == Front.elsewhere && e.pressed.isEmpty, "\(a)")
        }
        #expect(!Front.isMap("https://example.com/maps/") && !Front.isMap("https://www.google.com/search?q=maps"))
    }
    @Test func anotherAppInFront() async throws {
        let e = PretendMenus(), (safari, f) = set(menus: e)
        safari.isInFront = false
        #expect(try await f.quick(.safari(.zoomIn), goal: "zoom in") {}.text == Front.elsewhere && e.pressed.isEmpty)
        #expect(try await f.quick(.safari(.history), goal: "show my history") {}.done && safari.isInFront && e.pressed == ["Verlauf einblenden"])
        #expect(try await f.quick(.safari(.zoomIn), goal: "zoom in") {}.text == "The page is bigger now.")
    }
}
