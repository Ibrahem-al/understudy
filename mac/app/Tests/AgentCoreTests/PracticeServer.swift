@testable import AgentCore
import CryptoKit
import Foundation
import Network
import WebKit

/// A tiny web for the login tests, on this Mac only: every name leads here, through a proxy setting in the test's own stores.
final class PracticeServer: @unchecked Sendable {
    struct Reply { var status = 200, headers: [String] = [], body = "" }
    private let listener: NWListener, queue = DispatchQueue(label: "practice")
    private var log: [String] = [], port: UInt16 = 0
    /// "/slow" doesn't come before this is over, however long a busy machine takes to look.
    var isHeld = false
    /// "GET www.shop.example/x [cookies]", oldest first.
    var seen: [String] { queue.sync { log } }

    init() async throws {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        listener.newConnectionHandler = { [weak self] c in guard let self else { return }; c.start(queue: queue); read(c, Data()) }
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [weak self] s in if case .ready = s, let self { port = listener.port!.rawValue; listener.stateUpdateHandler = nil; k.resume() } }
            listener.start(queue: queue)
        }
    }
    deinit { listener.cancel() }

    @MainActor func store() -> WKWebsiteDataStore {
        let s = WKWebsiteDataStore.nonPersistent()
        s.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!))]
        return s
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] d, _, _, e in
            guard let d, e == nil else { return c.cancel() }
            let all = had + d
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { return read(c, all) }
            let lines = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"), p = lines[0].split(separator: " ").map(String.init)
            if p[0] == "CONNECT" { return c.send(content: Data("HTTP/1.1 200 OK\r\n\r\n".utf8), completion: .contentProcessed { _ in self.read(c, Data()) }) }
            func header(_ n: String) -> String { lines.first { $0.lowercased().hasPrefix(n + ":") }.map { $0.dropFirst(n.count + 1).trimmingCharacters(in: .whitespaces) } ?? "" }
            let host = header("host"), cookie = header("cookie")
            log.append("\(p[0]) \(host)\(p[1]) [\(cookie)]")
            let late = Date().addingTimeInterval(20)
            while p[1] == "/slow", isHeld, Date() < late { Thread.sleep(forTimeInterval: 0.01) }
            let r = Self.answer(host, p[1], cookie), type = r.headers.contains { $0.hasPrefix("Content-Type") } ? "" : "Content-Type: text/html; charset=utf-8\r\n"
            c.send(content: Data(("HTTP/1.1 \(r.status) OK\r\nContent-Length: \(r.body.utf8.count)\r\nConnection: close\r\n\(type)" + r.headers.map { $0 + "\r\n" }.joined() + "\r\n" + r.body).utf8), completion: .contentProcessed { _ in c.cancel() })
        }
    }

    private static func answer(_ host: String, _ path: String, _ cookie: String) -> Reply {
        func page(_ t: String, _ b: String) -> Reply { Reply(body: "<!doctype html><title>\(t)</title><h1>\(t)</h1>\(b)") }
        func to(_ u: String) -> Reply { Reply(status: 302, headers: ["Location: \(u)"]) }
        let isIn = cookie.contains("sid=ada"), other = "http://www.other.example"
        switch path {
        case "/signin-done": // what a site sets once its user has signed in
            return Reply(headers: ["Set-Cookie: sid=ada; HttpOnly; Path=/", "Set-Cookie: known=1; Max-Age=99999; Path=/", "Set-Cookie: team=1; Path=/; Domain=\(Logins.site(host))"], body: "<title>Welcome</title><script>localStorage.token='t-\(host)'</script>Welcome")
        case "/account": return isIn ? page("Account of Ada", "<p id=t></p><script>t.textContent='token '+localStorage.token</script><a href=/signin-done>Renew</a> <a href=/leave>More</a>") : to("/login?next=/account")
        case "/sso": return isIn ? page("Reports", "ok") : to("http://login.idp.example/start")
        case "/login?next=/account", "/login": return page("Sign in", "<form action=/leave><label>Email <input name=email></label><label>Password <input type=password name=pw></label><button>Continue</button></form>")
        case "/expired-in-place": return page("Welcome back", "<label>Password <input type=password></label>")
        case "/leave": return to(other + "/")
        case "/oauth/authorize": return to(other + "/report.zip")
        case "/callback": return to(other + "/report.zip?code=5")
        case "/insecure-file": return to("http://pay.paypal.com/report.zip")
        case "/there-and-back": return to(other + "/back.zip")
        case "/back.zip": return to("http://www.shop.example/own.csv")
        case "/src/login.ts", "/how-to-sign-in/": return page("A file", "how it works")
        case "/h/123": return to("/help/how-to-login")
        case "/how-to-sign-in": return to("/how-to-sign-in/")
        case "/who", "/login/who": return path == "/who" ? to("/login/who") : page("Who are you", "<input name=email>")
        case "/moves": return page("Feed", "<button onclick=\"history.pushState(0,'','/messages');document.querySelector('p').textContent='Hi Ada, it is Bob'\">Messages</button><p></p>")
        case "/places": return page("Feed", "<button onclick=\"history.pushState(0,'','#/inbox');document.querySelector('p').textContent='Hi Ada, it is Bob'\">Inbox</button><p></p>")
        case "/slow": Thread.sleep(forTimeInterval: 0.6); return page("Here at last", "<p id=part>Part</p>")
        case "/messages": return page("Messages", "Hi Ada, it is Bob")
        // Goes on trying to get out, also while its window is being closed.
        case "/restless": return page("Restless", "<iframe id=f></iframe><script>let n=0;setInterval(()=>{f.src='http://evil.slack.com/inner?'+n++;location='facetime:x'},1)</script>")
        case "/file": return to(other + "/report.zip")
        case "/file-page": return to(other + "/page.html")
        case "/report.zip": return Reply(headers: ["Content-Type: application/zip", "Content-Disposition: attachment; filename=\"report.zip\""], body: "zip")
        case "/own.csv": return Reply(headers: ["Content-Type: text/csv", "Content-Disposition: attachment; filename=\"own.csv\""], body: "a,b")
        case "/neighbours": return page("Neighbours", "<iframe src='http://evil.slack.com/inner'></iframe><iframe src='\(other)/inner'></iframe><iframe src='http://www.paypal.com/inner'></iframe>")
        case "/refresh": return page("Refresh", "<meta http-equiv=refresh content='0;url=\(other)/'>")
        case "/script": return page("Script", "<script>location='\(other)/'</script>")
        case "/insecure": return page("Plain", "")
        case "/links": return page("Links", """
            <p>\(["oauth/authorize", "callback", "insecure-file", "there-and-back", "file"].map { "<a href='/\($0)' download>Get \($0)</a>" }.joined(separator: " ")) <a href="/callback">Open callback</a> <a href="/oauth/authorize">Open authorize</a></p>
            <p><a href="\(other)/">Plain link</a> <a href="\(other)/" target=_blank>New tab</a> <a href="/own.csv">Own file</a> <a href="/own.csv" download>Get own</a> <a href="/file">Kept elsewhere</a> <a href="/file-page">Page elsewhere</a></p>
            <button onclick="window.open('\(other)/')">Pop up</button> <button onclick="const w=window.open('about:blank');if(w)w.location='\(other)/'">Blank pop up</button> <button onclick="top.location.replace('\(other)/')">Replace</button> <button onclick="top.location='\(other)/report.zip'">Go for a file</button>
            <form method=post action="\(other)/post"><button>Post away</button></form><form method=post action="/leave"><button>Post and redirect</button></form>
            <iframe src="\(other)/inner" width=300 height=80></iframe>
            """)
        case "/note": return page("Note", "<input aria-label=Note> <a href='https://www.other.example/moves?n=77'>More</a>")
        case "/inner": return page("Inner", "<a href='\(other)/' target=_top>Break out</a>")
        default: return page(host.contains("other.example") ? "Another site" : "Front page", "")
        }
    }
}

/// Everything a login test needs, with a folder and a key of its own.
@MainActor final class Practice {
    let server: PracticeServer, folder = FileManager.default.temporaryDirectory.appendingPathComponent("logins-\(UUID())"), key = SymmetricKey(size: .bits256)
    let vault: Vault
    var accounts: Accounts
    var logins: Logins { accounts.logins }
    init() async throws {
        _ = NSApplication.shared
        let s = try await PracticeServer(), k = key
        (server, vault) = (s, Vault(folder: folder.appendingPathComponent("Logins")) { k })
        accounts = Accounts(vault: vault) { s.store() }
        accounts.plain = true
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    /// As after the app was closed and opened again.
    func restart() {
        let s = server
        accounts = Accounts(vault: vault) { s.store() }
        accounts.plain = true
    }
    /// What the user does in the sign-in window, without the window.
    @discardableResult func signIn(_ host: String, also: [String] = []) async throws -> Bool {
        let site = Logins.site(host), p = SignInPage(await accounts.draft(site), plain: true)
        for h in also + [host] { try await Self.load(p, "http://\(h)/signin-done") }
        let kept = try await accounts.keep(p.web.configuration.websiteDataStore, for: site, host: p.host)
        p.stop()
        return kept
    }
    static func load(_ p: SignInPage, _ u: String) async throws {
        // With many tests at once WebKit sometimes starts its network process anew, and what was loading then never comes. So it is tried again.
        for _ in 0..<3 {
            p.go(URL(string: u)!)
            for _ in 0..<400 { try await Task.sleep(for: .milliseconds(20)); if p.web.url?.absoluteString == u, !p.web.isLoading, p.host == p.web.url?.host() { return } }
        }
        throw Failure("\(u) did not load: \(p.note.isEmpty ? "it isn't there after three tries" : p.note)")
    }
    func open(_ u: String, byUser: Bool = false) async throws -> WebSurface {
        let url = URL(string: u)!, w = WebSurface(url, askedByUser: byUser, login: try await accounts.pass(for: Logins.site(url.host()!)), downloads: folder.appendingPathComponent("Downloads"))
        try await w.settle()
        return w
    }
    /// A session the way the app makes one. The practice pages have no https.
    func session(byUser: Bool = false, spoken: Bool = false, _ asking: @escaping Desk.Asking) -> Session { session(byUser: byUser, spoken: { spoken }, asking) }
    func session(byUser: Bool, spoken: @escaping @MainActor () -> Bool, _ asking: @escaping Desk.Asking) -> Session {
        let grant = Accounts.Grant()
        return Session(askedByUser: byUser, opener: { [self] t in
            guard case .account(let u) = t else { throw Failure("only logins here") }
            return WebSurface(URL(string: u.absoluteString.replacingOccurrences(of: "https:", with: "http:"))!, askedByUser: byUser, login: try await accounts.pass(for: Logins.site(u.host()!), grant))
        }, ask: { _, _ in false }, login: accounts.login(byUser: byUser, spoken: spoken, grant: grant, asking), asks: { grant.asks })
    }
}

@MainActor func text(_ w: WebSurface) async throws -> String { try await w.view().lines.joined(separator: "\n") }
@MainActor func click(_ w: WebSurface, _ name: String) async throws {
    let t = try await text(w)
    guard let r = t.range(of: #"\[\d+ [a-z]+ ""# + name, options: .regularExpression) else { throw Failure("no \(name) in \(t)") }
    if let no = try await w.act(Action(["do": "click", "id": Int(t[r].dropFirst().prefix { $0.isNumber })!])) { throw Failure(no) }
    try await w.settle()
}
