import AppKit

package struct SafariTab: Equatable, Sendable {
    package let window: Int, index: Int
    package init(window: Int, index: Int) { (self.window, self.index) = (window, index) }
}
/// One of the user's tabs. What is in here stays on this Mac, unless `Front` lets a part of it out.
package struct OpenTab: Equatable, Sendable {
    package let tab: SafariTab, address: String, title: String
    /// The one on show in its window. The windows come as they lie on the screen, so the first of these is the one in front of the user.
    package let isShown: Bool
    /// In a private window, as far as that window's name tells.
    package let isPrivate: Bool
    package init(tab: SafariTab, address: String, title: String, isShown: Bool, isPrivate: Bool) { (self.tab, self.address, self.title, self.isShown, self.isPrivate) = (tab, address, title, isShown, isPrivate) }
}

/// What only the user can switch on, in macOS's settings or in Safari's.
package enum Switch: String, Sendable { case accessibility, automation, javascript }
package struct Missing: Error { package let what: Switch; package init(_ w: Switch) { what = w } }

/// Reaches tabs in the user's Safari. The real one is `SafariHelper`; tests use `PretendSafari`.
@MainActor
package protocol SafariBridge: AnyObject {
    /// Opens a tab in a window that isn't private. `alone`: in a new window of its own. It may lie behind everything else until `bring`.
    func open(_ url: URL, alone: Bool) async throws -> SafariTab
    /// Opens a tab at the end of this window, which is one that we have made. What the window shows stays as it is.
    func open(_ url: URL, in window: Int) async throws -> SafariTab
    /// All of them, the front window first.
    func tabs() async throws -> [OpenTab]
    /// What is at this place now, and what the other tabs of its window show.
    func at(_ tab: SafariTab) async throws -> (address: String, others: [String])?
    /// Another page in the same tab, if that is still at this address.
    func go(_ url: URL, in tab: SafariTab, from: String) async throws
    /// Brings it to the front, if it is still at this address.
    func show(_ tab: SafariTab, from: String) async throws
    func run(_ script: String, in tab: SafariTab) async throws -> String?
    /// Closes those that are still where they were.
    func close(_ tabs: [OpenTab]) async throws
    /// Closes those that are still where they were, returning the ones Safari accepted.
    func closing(_ tabs: [OpenTab]) async throws -> [OpenTab]
    /// The tab in front of the user and how many its window has, without asking them for a switch that is missing.
    func glance() async -> (tab: OpenTab, count: Int)?
    /// Whether Safari is the app in front.
    var isInFront: Bool { get }
    /// Whether this window is what the user sees: Safari's first one on the Space they are on, with Safari in front.
    func isSeen(_ window: Int) -> Bool
    /// Whether it isn't farther away than a new window would be: on the Space they are on, also behind others, or anywhere while they are in an app in full screen.
    func isNear(_ window: Int) -> Bool
    /// The seconds since the user last clicked or pressed a key.
    var sincePressed: Double { get }
}
extension SafariBridge {
    package func closing(_ tabs: [OpenTab]) async throws -> [OpenTab] { try await close(tabs); return tabs }
    package func glance() async -> (tab: OpenTab, count: Int)? {
        guard let all = try? await tabs(), let t = all.first(where: \.isShown) else { return nil }
        return (t, all.filter { $0.tab.window == t.tab.window }.count)
    }
    /// Puts a tab before the user, and looks whether it came. macOS goes to one Space at a time, and may first go to another window of Safari's, so it is asked again
    /// until it is there. `place` tells each time where the tab is, or nil when it is gone. A click or key of the user's ends it: then they are where they want to be.
    @discardableResult func bring(for limit: Double = 4, _ place: () async throws -> (tab: SafariTab, address: String)?) async throws -> Bool {
        let began = Date()
        var known = began
        while let p = try await place() {
            var since: Double { -began.timeIntervalSinceNow }
            // A page that is just loading may have another address by now.
            do { try await show(p.tab, from: p.address) } catch let e as Failure { guard -known.timeIntervalSinceNow < 1, since < limit else { throw e }; try await Task.sleep(for: .milliseconds(60)); continue }
            for _ in 0..<12 { if isSeen(p.tab.window) { return true }; try await Task.sleep(for: .milliseconds(75)) }
            guard since < limit, sincePressed > since else { return isSeen(p.tab.window) }
            known = Date()
        }
        return false
    }
}

/// A tab in the user's own Safari, in front of them, for a task of their own. They are signed in there, so it starts closed: nothing of a page is
/// read or done before `accept` has let that site in, and a page that leads to another site closes it again.
///
/// Every script first checks that the tab is ours and still at that site, so nothing is ever read from their other tabs. No script at all runs at
/// a place that is off limits.
@MainActor
package final class SafariSurface: Surface {
    private let bridge: SafariBridge, mark = "understudy-" + UUID().uuidString
    /// Where the pages of the user's other tasks are known, and whose this one is.
    private weak var scene: Scene?
    private let task: Int
    /// It was open before, so it isn't ours to send anywhere else.
    let isTheirs: Bool
    private(set) var tab: SafariTab
    private var others: [String] = [], address: String
    /// The site that may be read, and whether the user has agreed to their login there. Otherwise nobody was signed in when it was let in.
    /// `messages`: also where the site has their mail or messages.
    package private(set) var site: String?, isAllowed = false, messages = false
    /// The hosts where our mark lies in the tab, and when it was last seen to be ours.
    private var marks: Set<String> = [], seenAt = Date()
    /// Whether it is certainly the tab we opened: at the address it was opened with, or with our mark. Otherwise it may be read once its site is let in, but not
    /// sent anywhere else.
    private var isSure = true
    /// While the user signs in, a site may throw away what lies there.
    package var isTheirTurn = false
    private var asked: (kind: String, text: String)?, last: (step: Action, page: String?)?, isOver = false, isGone = false, page: String?, shown = 0

    /// `window`: one of ours that gets it as a new tab. `isBehind`: something else is before the user, so it doesn't come to the front yet.
    package init(_ url: URL, bridge: SafariBridge, alone: Bool = false, in window: Int? = nil, isBehind: Bool = false, scene: Scene? = nil, task: Int = 0) async throws {
        (self.bridge, isTheirs, address, self.scene, self.task) = (bridge, false, url.absoluteString, scene, task)
        func open() async throws -> SafariTab { if let window { try await bridge.open(url, in: window) } else { try await bridge.open(url, alone: alone) } }
        if let scene { tab = try await scene.opens(in: window, open) } else { tab = try await open() }
        scene?.add(self, of: task, isOurs: alone || window != nil)
        others = try await bridge.at(tab)?.others ?? []
        if !isBehind { try await comeForward() }
    }
    /// A tab that is open already.
    package init(_ t: OpenTab, bridge: SafariBridge, scene: Scene? = nil, task: Int = 0) async throws {
        (self.bridge, isTheirs, address, tab, self.scene, self.task) = (bridge, true, t.address, t.tab, scene, task)
        scene?.add(self, of: task, isOurs: false)
        others = try await bridge.at(t.tab)?.others ?? []
    }
    /// Only one task at a time works in a tab.
    var key: String { "tab " + mark }
    var isLive: Bool { !isOver && !isGone }
    /// Another task has worked in this tab. What this one saw there may be gone, also what has the keyboard.
    private var wasLent = false
    /// The task that was in this tab before, and waits until this one is done with it.
    private var lender: String?
    func lend(to other: SafariSurface) { (wasLent, other.lender) = (true, mark) }

    /// Never the name of a place that is off limits: this is shown and said out loud.
    package var place: String { URL(string: address).flatMap { Self.isOpen($0) ? $0.host() : nil } ?? "Safari" }
    package var link: String? { URL(string: address).flatMap { isLetIn($0) ? address : nil } }

    // MARK: Which tab

    private static func site(_ address: String) -> String { Logins.site(URL(string: address)?.host() ?? "") }
    /// Whether a script may run there at all.
    private static func isOpen(_ u: URL) -> Bool { u.scheme == "https" && u.host() != nil && Rules.site(u, askedByUser: true, signedIn: true) == nil }

    /// With its port, as a page's storage counts.
    private static func host(_ a: String) -> String? { URL(string: a).flatMap { u in Self.isOpen(u) ? u.host().map { h in u.port.map { "\(h):\($0)" } ?? h } : nil } }
    /// Where a site has the user's mail or messages.
    nonisolated package static func holdsMessages(_ u: URL) -> Bool { Rules.opensMessages(u) || Rules.holdsMessages(u.host()?.lowercased() ?? "") }
    /// Whether this page may be read. A site that was let in still asks before its messages.
    func isLetIn(_ u: URL) -> Bool { site != nil && Logins.site(u.host() ?? "") == site && Self.isOpen(u) && (messages || !Self.holdsMessages(u)) && (!isSearchOnly || Search.isWeb(u)) }
    private var isSearchOnly = false

    /// The address our tab is at, or nil when it is gone. The user can move, open and close tabs at any time, and Safari has no name for a tab that stays.
    /// So it counts as ours by the mark that we left in it, or while nothing else in its window has changed. When in doubt it is gone.
    package func here() async throws -> URL? {
        guard !isOver else { throw CancellationError() }
        guard !isGone else { return nil }
        let now = try await bridge.at(tab)
        if let now {
            let isStill = isStill(now.others), h = Self.host(now.address)
            if now.address == address, isStill || !others.contains(address) { return take(tab, now.address, now.others) }
            let isKnown = h.map(marks.contains) == true
            if isKnown, try await isMarked(tab) { isSure = true; return take(tab, now.address, now.others) }
            // It has gone on to another page. Where our mark should be and isn't, only a site that has just thrown it away can be the reason.
            if isStill, !isKnown || isTheirTurn || seenAt.timeIntervalSinceNow > -1.5, try await !isAnothers(now) { if isKnown, try await find() { return url }; isSure = false; return take(tab, now.address, now.others) }
        }
        if try await find() { return url }
        // Not marked yet. The user has opened, closed or moved other tabs of this window.
        if Self.host(address).map(marks.contains) != true, !others.contains(address) {
            let row = try await bridge.tabs().filter { $0.tab.window == tab.window && !$0.isPrivate }, same = row.filter { $0.address == address }
            if same.count == 1, let t = same.first {
                let rest = row.filter { $0.tab != t.tab }.map(\.address)
                if Set(rest).isSubset(of: others) || Set(others).isSubset(of: rest) { return take(t.tab, address, rest) }
            }
        }
        isGone = true
        return nil
    }
    /// Whether nothing else in its window has changed, other than what the user's tasks do in tabs of their own.
    private func isStill(_ now: [String]) -> Bool {
        if now.sorted() == others.sorted() { return true }
        guard let scene, now.count >= others.count else { return false }
        let ours = Set(scene.others(than: self, in: tab.window).map(\.tab.index)), isOpening = scene.isOpening(in: tab.window)
        func isOurs(_ i: Int) -> Bool { ours.contains(i + 1 < tab.index ? i + 1 : i + 2) }
        return now.indices.allSatisfy { others.indices.contains($0) ? now[$0] == others[$0] || isOurs($0) : isOpening || isOurs($0) }
    }
    /// The pages of their other tasks there. Not the one whose tab this task was told to work in.
    private func besides(_ window: Int) -> [SafariSurface] { scene?.others(than: self, in: window).filter { $0.mark != lender } ?? [] }
    /// Whether the user has moved the tabs, and another task's is here now.
    private func isAnothers(_ now: (address: String, others: [String])) async throws -> Bool {
        let some = besides(tab.window)
        guard !some.isEmpty else { return false }
        func row(_ i: Int) -> String? { let k = i < tab.index ? i - 1 : i - 2; return now.others.indices.contains(k) ? now.others[k] : nil }
        if some.contains(where: { $0.address == now.address && $0.tab.index != tab.index && row($0.tab.index) != $0.address }) { return true }
        guard Self.host(now.address) != nil else { return false }
        let there = try await bridge.run("(()=>{try{return Object.keys(sessionStorage).filter(k=>k.startsWith('understudy-')).join(' ')}catch{return ''}})()", in: tab) ?? ""
        return some.contains { there.contains($0.mark) }
    }
    private func take(_ t: SafariTab, _ a: String, _ rest: [String]) -> URL {
        if a != address { waitedFor = nil }
        (tab, address, others, seenAt) = (t, a, rest, Date())
        return url
    }
    private var url: URL { URL(string: address) ?? URL(string: "about:blank")! }
    private func isMarked(_ t: SafariTab) async throws -> Bool { try await bridge.run("(()=>{try{return sessionStorage.getItem(\(Self.quoted(mark)))||''}catch{return ''}})()", in: t) == "1" }
    /// Looks for our mark, and only among tabs where we left it.
    private func find() async throws -> Bool {
        guard !marks.isEmpty else { return false }
        var before: [String] = []
        // Once more when they have just moved tabs, because it could have gone from one place to another between two looks.
        for _ in 0..<4 {
            let all = try await bridge.tabs()
            for t in all where !t.isPrivate && Self.host(t.address).map(marks.contains) == true {
                guard (try? await isMarked(t.tab)) == true else { continue }
                _ = take(t.tab, t.address, try await bridge.at(t.tab)?.others ?? [])
                isSure = true
                return true
            }
            let now = all.map { "\($0.tab.window) \($0.tab.index) \($0.address)" }
            if now == before { break }
            before = now
            try await Task.sleep(for: .milliseconds(60))
        }
        return false
    }

    // MARK: Before it is let in

    package enum Kind: Equatable { case signIn, signedOut, signedIn, unclear
        /// It wants to see first that they are human, and shows nothing else until then.
        case check
    }
    /// What kind of page this is. Our own script answers with eight times yes or no, and nothing else of the page comes out.
    package func kind() async throws -> Kind {
        let ask = #"""
        (()=>{const seen=e=>{const b=e.getBoundingClientRect(),s=getComputedStyle(e);return b.width>8&&b.height>8&&s.visibility!='hidden'&&+s.opacity!=0},all=s=>[...document.querySelectorAll(s)];
        const p=all('input[type=password]').filter(seen),name=all('input[autocomplete~=username],input[name=username],input[name=login],input[name=loginfmt],input[name=identifier],input[type=email]').some(seen);
        const IN=/^(log ?[io]n|sign ?in|anmelden|einloggen|se connecter|connexion|s.identifier|iniciar sesi[oó]n|acceder|entrar|accedi|aanmelden|inloggen|logga in|log ind|logg inn|zaloguj( si[eę])?|войти|giri[sş]( yap)?|تسجيل الدخول|登录|登入|ログイン|로그인)$/i,OUT=/^(log ?(out|off)|sign ?(out|off)|abmelden|ausloggen|se d[eé]connecter|d[eé]connexion|cerrar sesi[oó]n|salir|sair|esci|uitloggen|afmelden|logga ut|log ud|logg ut|wyloguj( si[eę])?|выйти|[cç]ıkı[sş]( yap)?|تسجيل الخروج|退出(登录)?|登出|ログアウト|로그아웃)\b/i;
        const ME=/\b(account|user|profile) (menu|switcher|navigation)|user navigation|google account|signed in as|^(my|your) (courses|files|drive|documents|projects|dashboard|library|workspace|feed)$|^(notifications|inbox|dashboard|(account|user|profile|workspace) (settings|preferences))$|^welcome back\b/i;
        let i=false,o=false,m=!!document.querySelector('meta[name=user-login]:not([content=""])');for(const e of all('a,button,[role=button],[role=menuitem],input[type=submit]').slice(0,4000)){const l=(e.getAttribute('aria-label')||e.title||'').trim();if(!m&&l.length<100&&ME.test(l))m=true;const t=(e.innerText||e.value||l).replace(/\s+/g,' ').trim();if(!t||t.length>40)continue;if(!m&&ME.test(t))m=true;if(OUT.test(t))o=true;else if(!i&&IN.test(t)&&seen(e))i=true}
        const big=e=>{const b=e.getBoundingClientRect();return seen(e)&&b.width>200&&b.height>200},short=(document.body?.innerText||'').length<2500;
        const check=short&&(/^(just a moment|attention required|verify(ing)? (that )?you are (a )?human|are you a (robot|human)|(robot|human) (check|verification)|security (check|verification))/i.test(document.title)||!!document.querySelector('#challenge-form,#challenge-stage,#cf-challenge-running,#px-captcha,iframe[src*="captcha-delivery.com"],form#captcha-form')||/^\/sorry\//.test(location.pathname)&&/(^|\.)google\./.test(location.hostname))||all('iframe[src*="/recaptcha/"][src*="bframe"],iframe[src*="hcaptcha.com"][src*="frame=challenge"],iframe[src*="arkoselabs.com"],iframe[src*="funcaptcha.com"]').some(big);
        return[p.length==1&&!/new-password/.test(p[0].autocomplete),name,(document.body?.innerText||'').length<2500,o,i,m,all('input[autocomplete~=one-time-code],input[name*=otp i],input[id*=otp i],input[name*=passcode i],input[name*=verificationcode i],input[name*=verification_code i],input[name*=onetimecode i],input[name*=mfa i],input[name*=totp i]').some(seen),check].map(x=>x?1:0).join('')})()
        """#
        guard let u = try await here(), let r = try await raw(ask), r.count == 8 else { return .signedIn }
        let f = r.map { $0 == "1" }
        let kind = SignedOut.kind(u, password: f[0], name: f[1], isShort: f[2], canLeave: f[3], canSignIn: f[4], hasMenu: f[5], code: f[6])
        // Where they sign in, that is a part of it.
        return kind != .signIn && f[7] ? .check : kind
    }
    /// From here on pages of this site are read. `allowed`: the user has agreed to their login there.
    package func accept(_ s: String, allowed: Bool, messages m: Bool = false) {
        (isAllowed, messages) = (allowed || isAllowed && s == site, m || messages && s == site)
        (site, isSearchOnly) = (s, false)
    }
    /// Only the results of a search are read, and nothing else of that site.
    func acceptSearch(_ s: String) { (site, isAllowed, messages, isSearchOnly) = (s, false, false, true) }
    /// Runs something that tells nothing of the page itself, wherever the tab is.
    private func raw(_ script: String) async throws -> String? {
        guard let u = try await here(), Self.isOpen(u) else { return nil }
        return try await bridge.run("(()=>{if(location.host!==\(Self.quoted(u.port == nil ? u.host() ?? "" : "\(u.host() ?? ""):\(u.port!)")))return'';return \(script)})()", in: tab)
    }

    // MARK: Scripts

    private static func quoted(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        // Line separators are allowed in JSON, but end a line in older scripts.
        return String(String(decoding: d, as: UTF8.self).dropFirst().dropLast()).replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Runs in the page's own world, and the page stays with the user. So all of this holds only while a task is at work here: a few seconds after
    /// its last word, a question of the page comes up as always. `mine`: a tab that we opened, where leaving asks nothing.
    private static let quiet = #"""
    const A=window.__agent;A.live=true;A.asked=null;A.reply=null;const was={alert:window.alert,confirm:window.confirm,prompt:window.prompt,open:window.open},on=()=>!A.over&&Date.now()<A.until,own={},ear=[],hear=(k,f)=>{ear.push([k,f]);addEventListener(k,f,true)};
    const ask=(kind,m,no,value)=>{const t=String(m??''),r=A.reply;A.reply=null;if(r&&r.text===t&&Date.now()<r.until)return kind=='prompt'?r.value:true;A.asked={kind,text:t};return no};
    window.alert=m=>{if(!on())return was.alert.call(window,m);A.asked={kind:'alert',text:String(m??'')}};window.confirm=m=>on()?ask('confirm',m,false):was.confirm.call(window,m);window.prompt=(m,d)=>on()?ask('prompt',m,null):was.prompt.call(window,m,d);
    window.open=(u,...r)=>{if(!on())return was.open.call(window,u,...r);if(u)location.href=u;return null};hear('click',e=>{const a=on()&&e.composedPath().find(x=>x.tagName=='A'&&x.target);if(a){const t=a.target;a.removeAttribute('target');setTimeout(()=>a.setAttribute('target',t),0)}});
    hear('beforeunload',e=>{if(!on())return;A.leaving=Date.now();if(mine)e.stopImmediatePropagation()});hear('popstate',()=>{A.leaving=0});
    for(const k in was)own[k]=window[k];A.undo=()=>{for(const k in was)if(window[k]===own[k])window[k]=was[k];for(const[k,f]of ear)removeEventListener(k,f,true)};
    """#

    /// `{s: state, u: address, p: page, r: result}`. State: "ok", "other" (not marked as ours), "moved" (another site), "loading", "late".
    /// An event that Safari hasn't got to yet can't be taken back, not even by Stop. So a step that comes later than `within` does nothing.
    private func wrap(_ body: String, _ site: String, within: Double) -> String {
        """
        (()=>{if(Date.now()>\(Int((Date().timeIntervalSince1970 + within) * 1000)))return JSON.stringify({s:'late'});const h=location.hostname,S=\(Self.quoted(site));if(location.protocol!='https:'||!(h===S||h.endsWith('.'+S)))return JSON.stringify({s:location.href=='about:blank'?'loading':'moved'});
        let k=null;try{k=sessionStorage.getItem(\(Self.quoted(mark)))}catch{}if(k!=='1')return JSON.stringify({s:'other'});
        if(!document.body)return JSON.stringify({s:'loading'});
        if(!window.__agent){const mine=\(!isTheirs);\(WebSurface.script)\n\(Self.quiet)}
        const A=window.__agent;A.until=Date.now()+15000;const q=A.asked;A.asked=null;const r=(()=>{\(body)})();return JSON.stringify({s:'ok',u:location.href,p:A.page,r:r===undefined?null:r,q:A.asked||q})})()
        """
    }
    /// The result of a script in our tab, or nil while there is nothing it may run in. `acts`: it does something in the page.
    private func run(_ body: String, acts: Bool = false) async throws -> Any? {
        for _ in 0..<3 {
            guard let u = try await here() else { throw Failure(Self.gone) }
            guard let site, isLetIn(u) else { return nil }
            guard let s = try await bridge.run(wrap(body, site, within: acts ? 1.5 : 9), in: tab), let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return nil }
            switch d["s"] as? String {
            case "ok":
                address = d["u"] as? String ?? address
                (seenAt, isSure, _) = (Date(), true, Self.host(address).map { marks.insert($0) })
                // What another page has asked is over with it.
                if let p = d["p"] as? String, p != current { (current, shown, asked, last) = (p, shown + 1, nil, nil) }
                // It has gone on by itself in this very moment, to what the user hasn't let in.
                guard let u = URL(string: address), isLetIn(u) else { return nil }
                if let q = d["q"] as? [String: Any] { asked = (q["kind"] as? String ?? "alert", q["text"] as? String ?? "") }
                return d["r"]
            case "late": throw Failure("Safari was busy, so nothing was done. Try it once more")
            case "other":
                // Another host of the site, or the first page of it. Where our mark was already, this is one of theirs, unless the site has just thrown it away.
                if let h = Self.host(address), marks.contains(h) {
                    if try await find() { continue }
                    // Where they have the very same page open twice, nobody can tell whether it is ours that has lost its mark, or the other one that they have put here.
                    guard isTheirTurn || !others.contains(address) else { isGone = true; throw Failure(Self.gone) }
                }
                // The marks of their other tasks: where one of these is, it is that task's page.
                let anothers = String(decoding: (try? JSONEncoder().encode(besides(tab.window).map(\.mark))) ?? Data("[]".utf8), as: UTF8.self)
                switch try await bridge.run("(()=>{const h=location.hostname,S=\(Self.quoted(site));if(!(h===S||h.endsWith('.'+S)))return'no';if(\(anothers).some(m=>sessionStorage.getItem(m)))return'other';sessionStorage.setItem(\(Self.quoted(mark)),'1');return'yes'})()", in: tab) {
                case "yes": break
                case "other": isGone = true; throw Failure(Self.gone)
                default: return nil
                }
                if let h = Self.host(address) { marks.insert(h) }
            default: return nil
            }
        }
        return nil
    }
    private var current = ""
    package static let gone = "the user has closed the tab"

    // MARK: Reading and acting

    package func view() async throws -> View {
        guard let d = try await run("return A.view(0)") as? [String: Any] else { return View(lines: ["(the page is still loading)"]) }
        (page, wasLent) = (current, false)
        var v = View(lines: ["Page in the user's own Safari, in front of them (\(address))"] + (d["lines"] as? [String] ?? []).map { $0.hasPrefix("⟦frame ") ? "(an embedded frame that can't be read here)" : $0 })
        v.items = (d["items"] as? [[Double]] ?? []).map { Item(id: Int($0[0]), rect: CGRect(x: $0[1], y: $0[2], width: $0[3], height: $0[4]), named: $0[5] == 1) }
        if let q = asked { v.lines += ["-- the page asked \"\(q.text)\"" + (q.kind == "alert" ? " --" : " and was told no for now --")] + (q.kind == "alert" ? [] : ["[90001 button \"OK\"] (does the last action again and says yes)"]) }
        return v
    }
    /// Where this page leads to on other sites. Only for the rules: a click on one of these tells nobody more than opening it does.
    func leads() async -> [String] { (try? await run(WebSurface.leading)) as? [String] ?? [] }
    /// Where a goto leads that is the same as opening a page: to another site, or away from a tab of theirs, which stays on its page.
    func leaves(_ a: Action) -> URL? {
        guard a.kind == "goto", let t = a.text, t.lowercased() != "back", let site, case .page(let u)? = Session.target(t), let h = u.host() else { return nil }
        return isTheirs || Logins.site(h) != site ? u : nil
    }
    /// Whether this address is a search whose results `results` knows how to find.
    static func isSearch(_ address: String) -> Bool {
        guard let c = URLComponents(string: address) else { return false }
        func asks(_ n: String) -> Bool { c.queryItems?.contains { $0.name == n && $0.value?.isEmpty == false } == true }
        return c.host == "duckduckgo.com" && asks("q") || c.host == "www.google.com" && c.path == "/search" && asks("q") || c.host == "www.youtube.com" && c.path == "/results" && asks("search_query")
    }
    /// Where the results lead that this page of a search shows, the best first. Of Google and DuckDuckGo their own ones, without adverts and without what others
    /// ask, and on YouTube the channels. An advert leads over DuckDuckGo. `areHidden`: Google mostly doesn't tell any more where its results lead (google.com/goto?url=CAES…),
    /// because it wants no programs that go through them. That is left alone: then a result is clicked, as the user would.
    func results() async -> (to: [URL], areHidden: Bool) {
        guard Self.isSearch(address) else { return ([], false) }
        let q = switch URLComponents(string: address)?.host { case "duckduckgo.com": "a[data-testid=\"result-title-a\"]"; case "www.google.com": "#search a:has(h3)"; default: "ytd-channel-renderer a#main-link,ytd-channel-renderer a.channel-link,ytd-video-renderer ytd-channel-name a" }
        let all = (try? await run(#"""
        const s=new Set();let h=0;for(const a of document.querySelectorAll('\#(q)')){let u;try{u=new URL(a.href);if(/^(www\.)?google\.[a-z.]+$/.test(u.hostname)&&u.pathname=='/goto')h++;if(/^(www\.)?google\.[a-z.]+$/.test(u.hostname))u=u.pathname=='/url'?new URL(u.searchParams.get('q')||u.searchParams.get('url')):null}catch{u=null}
        if(u&&/^https?:$/.test(u.protocol)&&u.href.length<2000&&!/(^|\.)duckduckgo\.com$/.test(u.hostname)&&!a.closest('[data-text-ad],[data-initq],.related-question-pair,#tads,#tadsb,#bottomads'))s.add(u.href);if(s.size>=12)break}return h?['hidden']:[...s]
        """#) as? [String]) ?? []
        return all == ["hidden"] ? ([], true) : (all.compactMap { URL(string: $0) }, false)
    }
    /// Whether there is anything to play in it. Some players are in a frame of another site, or have no element at all and only show a button.
    func hasPlayer() async -> Bool { (try? await run("return !!document.querySelector('video,audio,iframe[allow*=autoplay],iframe[src*=\"/embed\"],[aria-label^=pause i],[title^=pause i]')")) as? Bool == true }
    /// Whether a video or a song is to be heard in it. It often starts a moment after the page is there.
    func isPlaying(within s: Double) async -> Bool {
        let end = Date().addingTimeInterval(s)
        repeat {
            if (try? await run("return[...document.querySelectorAll('video,audio')].some(v=>!v.paused&&!v.ended&&v.currentTime>0&&!v.muted&&v.volume>0)")) as? Bool == true { return true }
            try? await Task.sleep(for: .milliseconds(80))
        } while Date() < end && !Task.isCancelled
        return false
    }
    /// The search and document whose results were waited for already. Some have none of the usual kind, such as one for pictures.
    private var waitedFor: (address: String, page: String)?
    /// A search has its frame at once and its results a moment later. Without them nobody could go on.
    func waitForResults() async throws {
        guard Self.isSearch(address) else { waitedFor = nil; return }
        if let w = waitedFor, w.address == address, w.page == current { return }
        let end = Date().addingTimeInterval(2)
        while Date() < end, case let r = await results(), r.to.isEmpty, !r.areHidden { try await Task.sleep(for: .milliseconds(40)) }
        waitedFor = (address, current)
    }
    package var loads: Int { get async { _ = try? await run("return 0"); return shown } }

    /// Where a way to a result ended after all, such as at Google's word that it leads elsewhere. It isn't waited for again.
    private var endedAt: URL?
    package func settle() async throws {
        let end = Date().addingTimeInterval(8), soft = Date().addingTimeInterval(1.2)
        var isFirst = true
        while Date() < end {
            // It may be there already, so it looks first and waits then.
            if !isFirst { try await Task.sleep(for: .milliseconds(30)) }
            isFirst = false
            guard let u = try await here() else { return }
            // The tab has this address while Google still answers, and the page in it is the one with the results.
            if Search.isOnward(u), u != endedAt { if Date() > end.addingTimeInterval(-1) { endedAt = u }; continue }
            guard isLetIn(u) else {
                // Not let in yet: only whether it has loaded. A page that is off limits isn't even asked that.
                if u.host() != nil, !Self.isOpen(u) { return }
                if try await raw("document.readyState=='loading'||!document.body||window.__agentLeft||window.__agent&&Date.now()-(__agent.leaving||0)<4000?'':'1'") == "1" { return }
                continue
            }
            // The page itself knows how long nothing has changed. After a step of ours it gets a moment more, because what the step brings can come late.
            guard let still = try await run("const t=Date.now();return document.readyState=='loading'||!A.styled()||A.blank()||t-(A.leaving||0)<4000?null:Math.min(t-A.last-120,t-(A.acted||0)-220)") as? Int else { continue }
            if still >= 0 || Date() > soft { return }
        }
    }
    /// Whether the page is only a frame so far, and its text is still to come: many build themselves after they have loaded.
    /// `letters` is what can be read of it by now. With more than a menu's worth of them nobody has to wait.
    func isFilling(_ letters: Int) async throws -> Bool {
        guard letters < 500 else { return false }
        return try await run("return performance.now()<4000&&document.scripts.length>3&&(document.readyState!='complete'||\(letters < 200)&&Date.now()-A.last<700)") as? Bool ?? false
    }

    /// The page, as it calls itself, that a step without a number was last judged on. A number is for the page it was read on.
    private var judged: String?
    private func json(_ a: Action, on judged: String? = nil) -> String {
        let d: [String: Any] = ["kind": a.kind, "id": a.id ?? NSNull(), "text": a.text ?? NSNull(), "x": a.x ?? NSNull(), "y": a.y ?? NSNull(), "guarded": a.guarded, "page": (a.id == nil ? judged : page) ?? NSNull()]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: d)) ?? Data("{}".utf8), as: UTF8.self).replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    package func about(_ a: Action) async throws -> Control? {
        if a.id == 90_001, let q = asked { return Control(role: "dialog", name: q.text) }
        judged = "" // no page is another page too
        guard let d = try await run("return{c:A.page==(\(json(a))).page||\(a.id == nil)?A.about(\(json(a))):null}") as? [String: Any] else { return nil }
        judged = current
        return Control(d["c"] as? [String: Any])
    }
    package func row(_ a: Action) async throws -> String { try await run("return A.row(\(json(a)))") as? String ?? "" }
    package func mark() async throws -> View {
        var v = try await view()
        if let t = try await run("return A.mark()") as? String { v.lines.append(t) }
        return v
    }
    package func leaveField(for a: Action) async throws -> Left {
        guard asked == nil, try await run("return A.leave(\(json(a)))", acts: true) as? Bool == true else { return .nothing }
        if asked != nil { return .question }
        try await settle()
        return asked == nil ? .field : .question
    }
    package func find(_ text: String) async throws -> String? {
        guard asked == nil, let d = try await run("return A.find(0,\(Self.quoted(text)))") as? [String: Any], let n = d["count"] as? Int else { return nil }
        guard n > 0 else { return "\"\(text)\" is nowhere in what the page has loaded, also not out of view." }
        return "\"\(text)\" is there \(n) \(n == 1 ? "time" : "times"):\n" + (d["lines"] as? [String] ?? []).joined(separator: "\n")
    }

    package func act(_ a: Action) async throws -> String? {
        guard let u = try await here() else { return Self.gone }
        guard isLetIn(u) else { return "another page has come up in the tab, which the user hasn't let you see yet, so nothing was done. Look first" }
        if a.kind == "goto" {
            if a.text?.lowercased() == "back" {
                guard try await run("if(history.length<2)return 1;A.leaving=Date.now();history.back()", acts: true) as? Int != 1 else { return "there is no page before this one" }
                waitedFor = nil
                return nil
            }
            guard let t = a.text, let u = URL(string: t), u.scheme == "https", let h = u.host() else { return "goto needs a full https address, or back" }
            if let no = Rules.site(u, askedByUser: true, signedIn: true) { return no }
            guard Logins.site(h) == self.site else { return "use open for another site" }
            guard await go(to: u) else { return isTheirs ? "this tab was open before, so it stays on its page; use open" : "the tab didn't go there; use open" }
            return nil
        }
        if wasLent { return "another task of the user's has worked in this tab since you last looked, so nothing was done. Look first" }
        if a.id == 90_001 {
            // Only what the rules judge as a yes is one.
            guard a.kind == "click" else { return "the page has asked something: click [90001] for a yes. Anything else you do leaves it at no" }
            guard let q = asked, let l = last else { return "nothing is asked there any more. Look first" }
            asked = nil
            // In one script, so that a yes is never left lying there for something later.
            return try await finish(try await run("const a=\(json(l.step, on: l.page));if(a.page!=null&&a.page!=A.page)return A.act(a);A.reply={text:\(Self.quoted(q.text)),value:\(Self.quoted(a.text ?? "")),until:Date.now()+3000};A.acted=Date.now();return A.act(a)", acts: true))
        }
        let on = a.kind == "scroll" ? nil : judged // that one isn't judged
        (asked, last, judged) = (nil, (a, on), nil)
        return try await finish(try await run("A.reply=null;A.acted=Date.now();return A.act(\(json(a, on: on)))", acts: true))
    }
    private func finish(_ first: Any?) async throws -> String? {
        var r = first as? String
        while r == WebSurface.more {
            guard asked == nil else { return WebSurface.unclear }
            r = try await run("return A.finish(null)", acts: true) as? String
        }
        return r == WebSurface.renamed ? "what it says changed, so nothing was pressed. Look again" : r
    }

    /// Whether this is certainly our tab and not one of theirs with the very same page, which would be sent away from under their eyes.
    private func isNoTwin() async throws -> Bool {
        guard others.contains(address) else { return true }
        if try await isMarked(tab) { return true }
        return try await find()
    }
    /// Another page in the same tab. It has to be let in anew.
    package func go(to u: URL) async -> Bool {
        guard !isTheirs, let was = try? await here(), isSure, (try? await isNoTwin()) == true else { return false }
        func bare(_ u: URL) -> String { u.absoluteString.prefix { $0 != "#" }.description }
        // Until this is gone, what is there is still the page before.
        if bare(was) != bare(u) { _ = try? await raw("(window.__agentLeft=1,addEventListener('pageshow',()=>{window.__agentLeft=0;if(window.__agent)__agent.leaving=0}),'')") }
        guard (try? await bridge.go(u, in: tab, from: address)) != nil else { return false }
        (site, isAllowed, messages, asked, last, address) = (nil, false, false, nil, nil, (try? await bridge.at(tab)?.address) ?? address)
        waitedFor = nil
        return true
    }
    package func picture() async throws -> CGImage { throw Failure("there are no pictures of the user's own Safari yet; use the text") }
    /// Whether it is what the user sees right now.
    package func isShown() async -> Bool {
        guard (try? await here()) != nil, bridge.isSeen(tab.window) else { return false }
        return (try? await bridge.tabs().first { $0.tab == tab })?.isShown == true
    }
    /// Whether its window is what they see, also after this task is over. They may have gone on from its page to another one there.
    package func sight() -> @MainActor () -> Bool { { [bridge, window = tab.window] in bridge.isSeen(window) } }
    /// Whether the user has seen it since it was opened.
    package private(set) var wasShown = false
    /// Puts it before the user, wherever they are. False when it is gone, or didn't come.
    @discardableResult package func comeForward() async throws -> Bool {
        let isThere = try await bridge.bring { try await here() == nil ? nil : (tab, address) }
        if isThere { isBefore() }
        return isThere
    }
    /// The user had this very page before them when they spoke of it, so it isn't brought to them again when they have gone on.
    func wasBefore() { wasShown = true }
    /// The user has it in front of them.
    func isBefore() { wasShown = true; scene?.shows(task, isSeen: sight(), bring: again(orItsPlace: true)) }
    /// Brings it to the front again, also after this task is over, as long as it is still open. When they have closed it, another page may lie at its place.
    /// `orItsPlace`: whatever is there now, for what only comes back from behind something and isn't called open.
    package func again(orItsPlace: Bool = false) -> @MainActor () async -> Bool {
        { [bridge, tab, address, others] in
            var at = tab
            return (try? await bridge.bring {
                let row = try await bridge.tabs().filter { $0.tab.window == tab.window }
                guard let t = row.first(where: { $0.tab == at && $0.address == address }) ?? row.first(where: { $0.address == address }) ?? row.first(where: {
                    $0.tab == tab && (orItsPlace || row.count > others.count && !others.contains($0.address) && Self.leads(address, to: $0.address))
                }) else { return nil }
                at = t.tab
                return (t.tab, t.address)
            }) == true
        }
    }
    /// Opened as "youtube.com", it is at "www.youtube.com/feed" a moment later, and that is still the same page.
    private static func leads(_ from: String, to: String) -> Bool {
        func bare(_ a: String) -> Substring { var a = a.trimmingPrefix(#/https?:\/\/(www\.)?/#); while a.last == "/" { a.removeLast() }; return a }
        let a = bare(from), b = bare(to)
        return !a.isEmpty && b.hasPrefix(a) && b.dropFirst(a.count).first.map { "/?#".contains($0) } != false
    }
    package func halt() { isOver = true }
    /// The page stays with the user; only our traces go.
    package func close() async {
        isOver = true
        guard !isGone, !marks.isEmpty else { return }
        // Also after Stop, when nothing else is done any more.
        let clean = "(()=>{try{if(sessionStorage.getItem(\(Self.quoted(mark)))!=='1')return'';sessionStorage.removeItem(\(Self.quoted(mark)))}catch{return''}const A=window.__agent;if(A){A.over=true;A.rests?.();A.undo?.();delete window.__agent}return''})()"
        _ = await Task { [bridge, tab, marks] in
            guard let now = try? await bridge.at(tab), Self.host(now.address).map(marks.contains) == true else { return }
            _ = try? await bridge.run(clean, in: tab)
        }.value
    }
}

extension Control {
    init?(_ c: [String: Any]?) {
        guard let c else { return nil }
        self.init(role: c["role"] as? String ?? "", name: c["name"] as? String ?? "", secret: c["secret"] as? Bool ?? false, card: c["card"] as? Bool ?? false, message: c["message"] as? Bool ?? false, submits: c["submits"] as? String, around: c["around"] as? String ?? "", isInDialog: c["dialog"] as? Bool ?? false, language: c["language"] as? String ?? "")
        isOld = c["old"] as? Bool ?? false
    }
}
