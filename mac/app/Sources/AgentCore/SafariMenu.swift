import AppKit

/// What Safari's own menus do with a page. A fixed list: settings, extensions, passwords, sharing, clearing the history, private windows and everything for developers aren't in it.
package enum SafariCommand: String, CaseIterable, Sendable {
    case print, pdf = "save_pdf", zoomIn = "zoom_in", zoomOut = "zoom_out", actualSize = "actual_size", bookmark, readingList = "reading_list", reader, reload
    case fullScreen = "full_screen", exitFullScreen = "exit_full_screen", reopen = "reopen_tab", history = "show_history", bookmarks = "show_bookmarks", downloads = "show_downloads"

    /// The name Safari gives the entry inside, the same in every language. Then the menu it is in, counted from Apple's, and its shortcut (1 shift, 2 option, 4 control), should a Safari have no such names.
    var entry: (id: String, menu: Int, key: String?, with: Int) {
        switch self {
        case .print: ("Print", 2, "P", 0)
        case .pdf: ("ExportAsPDF", 2, nil, 0)
        case .zoomIn: ("ZoomIn", 4, "+", 0)
        case .zoomOut: ("ZoomOut", 4, "-", 0)
        case .actualSize: ("ActualSize", 4, "0", 0)
        case .reader: ("ShowReader", 4, "R", 1)
        case .reload: ("ReloadPage", 4, "R", 0)
        case .fullScreen, .exitFullScreen: ("EnterFullScreen", 4, "F", 4)
        case .downloads: ("ShowDownloads", 4, "L", 2)
        case .reopen: ("ReopenLastClosedWindow", 5, "T", 1)
        case .history: ("ShowHistory", 5, "Y", 0)
        case .bookmark: ("AddBookmark", 6, "D", 0)
        case .readingList: ("AddToReadingList", 6, "D", 1)
        case .bookmarks: ("ShowBookmarks", 6, nil, 0)
        }
    }
    /// It takes the page along, onto paper or into a file or list. So it is only for pages that a task may read.
    var takes: Bool { [.print, .pdf, .bookmark, .readingList].contains(self) }
    /// It is about Safari itself, whatever page is in front.
    var isAboutSafari: Bool { [.reopen, .history, .bookmarks, .downloads].contains(self) }
    /// Whether the user's words ask for it. A page has no business in any of this.
    func isMeant(in goal: String) -> Bool {
        Meant.asks(for: #"\b(?:"# + { switch self {
        case .print: #"print(?:ed|s|ing|out)?|hard ?copy|on paper"#
        case .pdf: "pdfs?"
        case .zoomIn, .zoomOut, .actualSize: #"zoom(?:ed|ing)?|bigger|larger|smaller|(?:normal|actual|original|default|regular|font|text) size|enlarge|small|tiny|big|huge|can'?t read|read (?:it|this) better|100"#
        case .bookmark, .bookmarks: #"bookmark(?:s|ed|ing)?|fav(?:ou?rite)?s?"#
        case .readingList: "reading list|read (?:\\S+ ){0,3}later"
        case .reader: "reader|reading (?:mode|view)|without (?:the )?ads"
        case .reload: "reload|refresh|load (?:it |this |the page )?again"
        case .fullScreen, .exitFullScreen: "(?:un)?full ?screen|whole screen"
        case .reopen: "reopen|(?:open|bring|get) (?:.{1,40} )?(?:again|back)|undo|closed"
        case .history: "history"
        case .downloads: "downloads?|downloaded"
        } }() + #")\b"#, in: goal)
    }
}

extension Words {
    private static let page = #"(?:(?:this|that|the|the current|it|this one)(?: (?:web ?)?(?:page|site|website|article|recipe|tab))?)"#
    /// "Zoom in", "print this page", "save this as a pdf". `t` is in small letters, without "please" and the like around it.
    static func safari(_ t: String) -> SafariCommand? {
        func says(_ p: String) -> Bool { t.range(of: "^(?:\(p))$", options: .regularExpression) != nil }
        let more = "(?: (?:a (?:bit|little)|more|further|some more|a little (?:bit )?more|a bit more))?"
        if says("zoom in\(more)(?: on \(page))?|zoom \(page) in\(more)|make (?:this|the) (?:web ?)?(?:page|site|website|text|font|letters) (?:a (?:bit|little) )?(?:bigger|larger)") { return .zoomIn }
        if says("zoom out\(more)(?: (?:on|of) \(page))?|zoom \(page) out\(more)|make (?:this|the) (?:web ?)?(?:page|site|website|text|font|letters) (?:a (?:bit|little) )?smaller") { return .zoomOut }
        if says("(?:reset|undo) (?:the )?zoom|(?:go |zoom )?(?:back )?to (?:the )?(?:normal|actual|original) size|zoom (?:back )?to (?:normal|(?:100|a hundred|one hundred)(?: ?%| percent)?)") { return .actualSize }
        if says("print(?: out)? \(page)|print \(page) out") { return .print }
        // "Download this as a pdf" and "add this to my favorites" are mostly about a button of the page, so the model looks first.
        if says("(?:save|export|turn|convert) (?:\(page) )?(?:as|to|into) (?:a )?pdf(?: file)?|make (?:a )?pdf (?:of|from|out of) \(page)") { return .pdf }
        if says("bookmark \(page)|(?:add|make|create) a bookmark(?: (?:for|to|of) \(page))?|(?:add|save) \(page) to (?:my |the )?(?:bookmarks|safari favou?rites)") { return .bookmark }
        if says("(?:add|save|put) \(page) (?:to|in|on|into) (?:my |the )?reading list") { return .readingList }
        if says("(?:(?:show|open|turn on|switch to|use|enter)(?: me)?(?: \(page) in)? )?(?:the )?reader (?:mode|view)") { return .reader }
        if says("(?:reload|refresh)(?: \(page))?") { return .reload }
        // "Go full screen" alone may be about a video that is playing.
        if says("(?:make|put) (?:safari|the browser|the window|this window) (?:in |into |to |go )?full ?screen") { return .fullScreen }
        if says("(?:exit|leave|end|close|get out of|turn off) (?:the )?full ?screen(?: mode)?") { return .exitFullScreen }
        if says("(?:reopen|bring back|open) (?:the |my |that )?(?:last )?(?:closed )?tab(?: (?:that )?i (?:just |last )?closed)?(?: (?:again|back up))?"), t.contains("closed") || t.hasPrefix("reopen") || t.hasPrefix("bring back") { return .reopen }
        if says("(?:show|open|pull up)(?: me)? (?:my |the )?(?:safari |browser |browsing |web )?history") { return .history }
        if says("(?:show|open|pull up)(?: me)? (?:my |the )?(?:safari |browser )?bookmarks") { return .bookmarks }
        if says("(?:show|open|pull up)(?: me)? (?:my |the )?safari downloads") { return .downloads }
        return nil
    }
    /// What only the print window itself can be told: how many, which pages, how they look.
    static func saysHowToPrint(_ s: String) -> Bool {
        !matches(#"\b(cop(y|ies)|times|twice|double|both sides|two.?sided|single|colou?r|black|gr[ea]y(scale)?|b&w|landscape|portrait|scale|a[345]|legal|pages? (\d|one|two|three|from|only)|(first|second|third|last|even|odd) (pages?|\w+ pages)|(to|on|with) (the |my )?(\w+ ){1,2}printer|(\d+|two|three|four|five|six|ten) (of|pages))\b"#, s).isEmpty
    }
}

/// Safari's menu bar, and what an entry of it opens over this one window. Nothing of the page is read.
struct SafariMenu: Sendable {
    let eyes: Eyes, window: Piece?
    enum Found { case item(Piece), greyedOut, missing }
    /// nil while Safari asks something in front of its window, or shows none. The history and a tab that was closed need none (`isAboutSafari`).
    init?(_ eyes: Eyes, isAboutSafari: Bool = false) {
        let w = eyes.get(nil, kAXFocusedWindowAttribute) as? Piece
        guard w.map({ eyes.read($0).role == "AXWindow" }) ?? isAboutSafari else { return nil }
        (self.eyes, window) = (eyes, w)
    }

    func find(_ c: SafariCommand) -> Found {
        guard let bar = eyes.get(nil, "AXMenuBar") as? Piece else { return .missing }
        let e = c.entry, menus = eyes.read(bar).children
        // The history can be long, and ours stand at the top.
        func entries(_ i: Int) -> [Piece] { menus.indices.contains(i) ? eyes.read(menus[i]).children.flatMap { eyes.read($0).children.prefix(60) } : [] }
        func found(_ p: Piece) -> Found { eyes.read(p).enabled ? .item(p) : .greyedOut }
        for i in [e.menu] + menus.indices.filter({ $0 > 1 && $0 != e.menu }) { if let p = entries(i).first(where: { eyes.get($0, "AXIdentifier") as? String == e.id }) { return found(p) } }
        guard let key = e.key, let p = entries(e.menu).first(where: { (eyes.get($0, "AXMenuItemCmdChar") as? String)?.uppercased() == key && (eyes.get($0, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0 == e.with }) else { return .missing }
        return found(p)
    }
    /// One that opens a window may answer only later.
    func pick(_ p: Piece) -> Bool { [.success, .cannotComplete].contains(eyes.press(p, kAXPressAction)) }
    var isFullScreen: Bool { window.flatMap { eyes.get($0, "AXFullScreen") as? Bool } ?? false }

    /// What lies over the page, or over this. Throws when Safari doesn't answer, because then nobody knows.
    func sheet(over p: Piece? = nil) throws -> Piece? {
        guard let at = p ?? window else { return nil }
        let n = eyes.read(at)
        guard !n.role.isEmpty else {
            if p != nil { return nil }
            _ = try? eyes.look() // after a few slow answers it is asked nothing more until somebody looks anew
            throw Failure("Safari isn't answering right now")
        }
        var isSure = true
        for c in n.children { switch eyes.read(c).role { case "AXSheet": return c; case "": isSure = false; default: break } }
        if isSure || p != nil { return nil }
        // It fell silent in the middle, or something in it has just closed. So once more, before it counts as gone.
        guard !eyes.read(at).role.isEmpty else { _ = try? eyes.look(); throw Failure("Safari isn't answering right now") }
        return n.children.first { eyes.read($0).role == "AXSheet" }
    }
    func button(_ s: Piece, _ name: String = kAXDefaultButtonAttribute) -> Piece? { eyes.get(s, name) as? Piece }
    func isReady(_ b: Piece) -> Bool { let n = eyes.read(b); return !n.role.isEmpty && n.enabled }
    /// The first of these in it that fits.
    func first(in s: Piece, where fits: (Piece, Node) -> Bool) -> Piece? {
        var left = [s], n = 0
        while !left.isEmpty, n < 300 {
            let p = left.removeFirst(), node = eyes.read(p)
            n += 1
            if fits(p, node) { return p }
            if node.role != "AXSheet" || p == s { left += node.children }
        }
        return nil
    }
    func menus(in s: Piece) -> Int { var n = 0; _ = first(in: s) { n += $1.role == "AXPopUpButton" ? 1 : 0; return false }; return n }
    /// Where a window for saving has the name of the file.
    func nameField(in s: Piece) -> Piece? { first(in: s) { p, _ in eyes.get(p, "AXIdentifier") as? String == "saveAsNameTextField" } }
    func text(_ p: Piece) -> String { let n = eyes.read(p); return n.value as? String ?? n.title }
    /// The name of a file without its ending, which the window may put there by itself.
    func name(_ p: Piece) -> String { Self.bare(text(p)) }
    static func bare(_ s: String) -> String { s.replacingOccurrences(of: #"\.pdf$"#, with: "", options: [.regularExpression, .caseInsensitive]) }
    func write(_ s: String, in p: Piece) -> Bool { eyes.set(p, kAXValueAttribute, s) && name(p) == s }
    /// Chooses this in a menu that opens with a press. False when it isn't in there, and then the menu is closed again.
    func choose(_ s: String, in p: Piece) async -> Bool {
        guard pick(p) else { return false }
        for _ in 0..<20 {
            if let menu = eyes.read(p).children.first(where: { eyes.read($0).role == "AXMenu" }) {
                guard !Task.isCancelled, let i = eyes.read(menu).children.first(where: { eyes.read($0).title == s }) else { _ = eyes.press(menu, kAXCancelAction); return false }
                return pick(i)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}

extension Front {
    static func isMap(_ address: String) -> Bool { address.range(of: #"^https?://(?:(?:www\.)?(?:google\.[a-z.]+/maps|bing\.com/maps|openstreetmap\.org|waze\.com|mapquest\.com)|maps\.|earth\.google\.)"#, options: [.regularExpression, .caseInsensitive]) != nil }
    private typealias Spot = (tab: SafariTab, address: String, title: String)
    /// One command of Safari's menus, for this tab, which is in front of the user then. `tab`: the one this task works in, or nil for the one they mean with "this".
    package func safari(_ c: SafariCommand, tab w: SafariSurface? = nil, name: String = "", folder: String = "", goal: String) async throws -> Session.Result {
        do {
            guard c.isMeant(in: goal) else { throw Failure("the user hasn't asked for that") }
            var at: Spot?
            if let w, !c.isAboutSafari {
                // As Safari itself writes the address, because that is what it is compared with later.
                guard let u = try await w.here(), let now = try await safari.at(w.tab) else { throw Failure(SafariSurface.gone) }
                guard now.address == u.absoluteString || URL(string: now.address) == u else { throw Failure("the page has just changed. Nothing was done") }
                at = (w.tab, now.address, "")
            } else if !c.isAboutSafari { let t = try await shown(); at = (t.tab, t.address, t.title) }
            if c.takes, let at {
                guard let u = URL(string: at.address), ["http", "https"].contains(u.scheme) else { throw Failure("there is no web page in front") }
                if let no = Rules.site(u, askedByUser: true, signedIn: true) { throw Failure(no) }
            }
            // Paper can't be taken back. They have said it plainly when it is the page they had before them.
            let isPlain = w == nil && inFront().map(Rules.isSafari) ?? safari.isInFront && Words.quick(goal) == .safari(.print), isTheirs = c == .print && Words.saysHowToPrint(goal)
            if c == .print, !isPlain, !isTheirs {
                let what = at.map { ($0.title.isEmpty ? "" : Words.quote($0.title) + ", ") + (URL(string: $0.address)?.host() ?? "") } ?? "it"
                guard try await sure("Print this page?", "prints \(what) on your printer") else { throw Failure("the user doesn't want that") }
            }
            try await needAccess()
            return try await alone {
                try await letGo()
                if let at {
                    let isThere = try await isStill(at)
                    if !isThere || !safari.isSeen(at.tab.window) { guard try await safari.bring({ (at.tab, at.address) }) else { throw Failure("the tab didn't come to the front") } }
                } else if !safari.isInFront {
                    try await apps.open("/Applications/Safari.app")
                    for _ in 0..<40 where !safari.isInFront { try await Task.sleep(for: .milliseconds(50)) }
                }
                guard let eyes = apps.menus() else { throw Failure("Safari isn't open") }
                let isBusy = Failure("Safari has no window in front, or asks the user something there that comes first")
                guard let m = SafariMenu(eyes, isAboutSafari: c.isAboutSafari), try m.sheet() == nil else { throw isBusy }
                if [.fullScreen, .exitFullScreen].contains(c), m.isFullScreen == (c == .fullScreen) { return .init(text: c == .fullScreen ? "It is in full screen already." : "It isn't in full screen.") }
                let entry = await Task.detached(operation: { m.find(c) }).value, since = Date()
                switch entry {
                case .missing: throw Failure("this Safari has no such entry in its menus")
                case .greyedOut: throw Failure(c == .reader ? "Safari has no reader view for this page" : c == .reopen ? "Safari has no closed tab to open again" : c.isAboutSafari ? "Safari doesn't offer that right now" : "Safari doesn't offer that for this page")
                case .item(let p):
                    // Finding it takes a while in a Safari that has much to do, and so they may be somewhere else by now, or have stopped this.
                    if let at { guard try await isStill(at), safari.isSeen(at.tab.window) else { throw Failure("the page has just changed. Nothing was done") } }
                    guard try m.sheet() == nil else { throw isBusy }
                    try Task.checkCancellation()
                    guard m.pick(p) else { throw Failure("Safari didn't take the command") }
                }
                switch c {
                case .print: return try await printed(m, at, since, isTheirs: isTheirs)
                case .pdf: return try await saved(m, at, since, name, folder, goal)
                case .bookmark:
                    let s = try await opened(m, "for the bookmark") { m.nameField(in: $0) == nil }
                    let isTaken = try await taken(since, at) != nil
                    guard lies(s, m) != false else { return .init(text: "The window for the bookmark was closed before I pressed Add, so I left it at that.", failed: true) }
                    // One menu, for the folder. A page that prints itself can have got its own window up first, and that has more.
                    guard !isTaken, lies(s, m) == true, m.menus(in: s) == 1, let b = m.button(s), m.isReady(b) else { return .init(text: "The window for the bookmark is open. Choose there where it goes, and press Add.") }
                    try Task.checkCancellation()
                    guard m.pick(b) else { throw Failure("Safari didn't take the press") }
                    switch try await isGone(s, m) {
                    case true?: return .init(text: c.told)
                    case false?: return .init(text: "The window for the bookmark is still open. It asks something there that only you can answer.")
                    case nil: return Self.silent("Add")
                    }
                default:
                    if c == .reopen { forgetThis() }
                    return .init(text: c.told)
                }
            }
        } catch let e as Failure { return .init(text: "Not done: \(e).", failed: true) }
    }
    /// Whether it is still the page that Safari shows. It can go on by itself while a window for it is coming up, and they can go to another tab.
    private func isStill(_ at: Spot?) async throws -> Bool { if let at { try await safari.tabs().contains { $0.tab == at.tab && $0.address == at.address && $0.isShown } } else { true } }
    /// How long to look again. Only the time in which Safari answers counts, because it can be silent while it is at work on the pages, but there is an end to that too.
    private struct Patience {
        var left: Double, at = Date()
        let end: Date
        init(_ s: Double) { (left, end) = (s, Date().addingTimeInterval(s + 20)) }
        mutating func lasts(_ hasAnswered: Bool) async throws -> Bool {
            try await Task.sleep(for: .milliseconds(50))
            let now = Date()
            if hasAnswered { left -= now.timeIntervalSince(at) }
            at = now
            return left > 0 && now < end
        }
    }
    private static func silent(_ button: String) -> Session.Result { .init(text: "I pressed \(button), but Safari isn’t answering right now. Look at it before you try again.", failed: true) }
    /// What lies over the page, or over this. Not on the main thread, because it can take a while. The outer nil: Safari doesn't answer.
    private func look(_ m: SafariMenu, over p: Piece? = nil) async -> Piece?? { await Task.detached { do { return .some(try m.sheet(over: p)) } catch { return nil } }.value }
    /// The window that the entry opens over the page. All of them have something to choose from, unlike what Safari may ask there, such as whether a site may know where they are.
    private func opened(_ m: SafariMenu, _ what: String, fits: @escaping @Sendable (Piece) -> Bool = { _ in true }) async throws -> Piece {
        var time = Patience(4), isAsked = false, answer: Piece??
        repeat {
            answer = await look(m)
            if case .some(.some(let s)) = answer { if await Task.detached(operation: { m.menus(in: s) > 0 && fits(s) }).value { return s }; isAsked = true }
        } while try await time.lasts(answer != nil)
        throw Failure(isAsked ? "Safari asks something there that comes first" : "Safari's window \(what) didn't open")
    }
    /// Whether it is still what lies over the page. nil when Safari doesn't answer, as it may while it is at work on the page.
    private func lies(_ s: Piece, _ m: SafariMenu) -> Bool? { do { return try m.sheet() == s } catch { return nil } }
    /// Before anything is done in a window that has come up. Why it is the user's from here on: they have clicked or typed since, or it is about another page now. nil when it isn't.
    private func taken(_ since: Date, _ at: Spot?) async throws -> String? {
        try await letGo()
        guard safari.sincePressed > -since.timeIntervalSinceNow else { return "" }
        do { return try await isStill(at) ? nil : "The page has just changed. " } catch is CancellationError { throw CancellationError() } catch { return "" } // it doesn't say which page it is
    }
    /// Waits until it has closed. False when it stays, or asks something itself, and nil when Safari doesn't say.
    private func isGone(_ s: Piece, over p: Piece? = nil, _ m: SafariMenu, within: Double = 5) async throws -> Bool? {
        var time = Patience(within), answer: Piece??
        repeat {
            answer = await look(m, over: p)
            if let answer { if answer != s { return true }; if case .some(.some(_)) = await look(m, over: s) { return false } }
        } while try await time.lasts(answer != nil)
        return answer == nil ? nil : false
    }

    private func printed(_ m: SafariMenu, _ at: Spot?, _ since: Date, isTheirs: Bool) async throws -> Session.Result {
        let s = try await opened(m, "for printing") { m.nameField(in: $0) == nil }, open = "The print window is open."
        // They may have pressed Print there themselves.
        let isClosed = Session.Result(text: "The print window was closed before I pressed Print, so I left it at that.", failed: true)
        if isTheirs { return .init(text: open + " Choose there how it should be printed, and press Print.") }
        // Its button is grey until the pages are ready, and stays so without a printer.
        var time = Patience(5), answer: Piece??
        repeat {
            answer = await look(m)
            if let answer, answer != s { return isClosed }
            guard answer != nil, let b = m.button(s), m.isReady(b) else { continue }
            let why = try await taken(since, at)
            if lies(s, m) == false { return isClosed }
            if let why { return .init(text: open + " " + why + "Look at it, and press Print.") }
            guard lies(s, m) == true, let b = m.button(s), m.isReady(b) else { continue }
            try Task.checkCancellation()
            guard m.pick(b) else { break }
            switch try await isGone(s, m, within: 10) {
            case true?: return .init(text: "It’s on its way to the printer.")
            case false?: return .init(text: open + " It asks something there that only you can answer.")
            case nil: return Self.silent("Print")
            }
        } while try await time.lasts(answer != nil)
        return .init(text: open + " It isn’t ready yet, or no printer is chosen. Look there, and press Print.")
    }
    private static let folders: [String: FileManager.SearchPathDirectory] = ["desktop": .desktopDirectory, "documents": .documentDirectory, "downloads": .downloadsDirectory]
    private func saved(_ m: SafariMenu, _ at: Spot?, _ since: Date, _ name: String, _ folder: String, _ goal: String) async throws -> Session.Result {
        let s = try await opened(m, "for saving")
        func theirs(_ why: String) -> Session.Result { lies(s, m) == false ? .init(text: "The window for saving was closed before I pressed Save, so I left it at that.", failed: true) : .init(text: "The window for saving is open. \(why)Choose there, and press Save.") }
        guard let field = m.nameField(in: s) else { return theirs("") }
        if let why = try await taken(since, at) { return theirs(why) }
        // Theirs, and not what a page would like it to be called or where to be.
        func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let wish = SafariMenu.bare(Words.clean(name).replacingOccurrences(of: #"[/:\\]"#, with: "-", options: .regularExpression).replacingOccurrences(of: #"^[. ]+"#, with: "", options: .regularExpression))
        if !wish.isEmpty, bare(goal).contains(bare(wish)) || goal.range(of: #"\b(name|call|title)(s|d|ed)?\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            guard m.write(String(wish.prefix(100)), in: field) else { return theirs("It didn’t take the name. ") }
        }
        let menu = m.first(in: s) { $1.role == "AXPopUpButton" }, place = folder.lowercased()
        if let f = Self.folders[place], goal.localizedCaseInsensitiveContains(place.hasSuffix("s") ? String(place.dropLast()) : place), let u = FileManager.default.urls(for: f, in: .userDomainMask).first {
            let title = FileManager.default.displayName(atPath: u.path)
            guard let menu else { return theirs("The folder isn’t set yet. ") }
            if m.text(menu) != title { guard await m.choose(title, in: menu) else { return theirs("The folder isn’t set yet. ") } }
        }
        // Never over another file: it gets a number then.
        let first = m.name(field), spot = menu.map(m.text) ?? ""
        for n in 2...10 {
            // Its button can be grey while Safari is still at work on the page.
            var time = Patience(5), answer: Piece??
            repeat { answer = await look(m); if let answer, answer != s || m.button(s).map(m.isReady) == true { break } } while try await time.lasts(answer != nil)
            if let why = try await taken(since, at) { return theirs(why) }
            guard lies(s, m) == true, let b = m.button(s), m.isReady(b) else { return theirs("") }
            let called = m.name(field)
            try Task.checkCancellation()
            guard m.pick(b) else { return theirs("") }
            guard let isDone = try await isGone(s, m) else { return Self.silent("Save") }
            if isDone { return .init(text: "Saved as \(Words.quote(called + ".pdf"))\(spot.isEmpty ? "" : " in \(Words.quote(spot))").") }
            guard n < 10, try await taken(since, at) == nil, let over = try m.sheet(over: s), let no = m.button(over, kAXCancelButtonAttribute), m.pick(no), try await isGone(over, over: s, m) == true, m.write("\(first) \(n)", in: field) else { return theirs("It asks something there first. ") }
        }
        return theirs("")
    }
}
extension SafariCommand {
    /// Said once Safari has taken it.
    var told: String {
        switch self {
        case .zoomIn: "The page is bigger now."
        case .zoomOut: "The page is smaller now."
        case .actualSize: "The page is back to its normal size."
        case .readingList: "It’s in your reading list."
        case .reader: "Reader view is switched."
        case .reload: "The page is loading again."
        case .reopen: "The last tab you closed is back."
        case .history: "Your history is open."
        case .bookmarks: "Your bookmarks are open."
        case .downloads: "Your downloads are open."
        case .fullScreen: "Safari is in full screen."
        case .exitFullScreen: "Safari has left full screen."
        case .bookmark: "It’s in your bookmarks."
        case .print, .pdf: ""
        }
    }
}
