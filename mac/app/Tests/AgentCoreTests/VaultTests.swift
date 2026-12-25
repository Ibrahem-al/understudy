@testable import AgentCore
import CryptoKit
import Foundation
import Testing

struct VaultTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID())"), key = SymmetricKey(size: .bits256)
    private let some = Vault.Saved(host: "www.shop.example", cookies: Data("sid=ada-secret".utf8), storage: Data("token".utf8))
    private func vault(_ k: SymmetricKey? = nil) -> Vault { let k = k ?? key; return Vault(folder: folder) { k } }
    private func clean() { try? FileManager.default.removeItem(at: folder) }

    @Test func keepsALoginUnreadable() throws {
        defer { clean() }
        let v = vault()
        #expect(try v.load("shop.example") == nil && !v.has("shop.example"))
        try v.save(some, for: "shop.example")
        try v.save(some, for: "shop.example") // in place of the first
        #expect(try v.load("shop.example") == some && v.sites == ["shop.example"])
        let f = folder.appendingPathComponent("shop.example.login"), d = try Data(contentsOf: f)
        #expect(d.range(of: Data("ada-secret".utf8)) == nil && d.range(of: Data("www.shop".utf8)) == nil)
        func mode(_ u: URL) throws -> Int { try #require(try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int) }
        #expect(try mode(f) == 0o600 && mode(folder) == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1, "nothing half written stays")
        try v.forget("shop.example")
        try v.forget("shop.example")
        #expect(try !v.has("shop.example") && v.load("shop.example") == nil)
    }
    @Test func opensOnlyWithItsKeyAndUnderItsName() throws {
        defer { clean() }
        try vault().save(some, for: "shop.example")
        #expect(try vault(SymmetricKey(size: .bits256)).load("shop.example") == nil)
        let f = folder.appendingPathComponent("shop.example.login")
        try FileManager.default.copyItem(at: f, to: folder.appendingPathComponent("other.example.login"))
        #expect(try vault().load("other.example") == nil, "another site's file")
        var d = try Data(contentsOf: f)
        d[d.count / 2] ^= 1
        try d.write(to: f)
        #expect(try vault().load("shop.example") == nil, "changed by one bit")
        try Data("short".utf8).write(to: f)
        #expect(try vault().load("shop.example") == nil)
    }
    @Test func aKeychainThatDoesNotAnswerLosesNothing() throws {
        defer { clean() }
        try vault().save(some, for: "shop.example")
        let shut = Vault(folder: folder) { throw Failure("locked") }
        #expect(throws: Failure.self) { try shut.load("shop.example") }
        #expect(throws: Failure.self) { try shut.save(some, for: "shop.example") }
        #expect(try vault().load("shop.example") == some)
        #expect(throws: Failure.self, "the real key is only for the installed app") { try Vault.Key.own() }
    }
    @MainActor @Test func nobodyElseCanAllowASite() throws {
        defer { clean() }
        Logins(vault: vault()).allow("shop.example")
        let again = Logins(vault: vault())
        #expect(!again.allows("shop.example"), "not before the list is read")
        try again.read()
        #expect(again.allows("shop.example"))
        // Another program writes a list of its own, in the clear or sealed with another key.
        let f = folder.appendingPathComponent("allowed")
        try JSONEncoder().encode(["evil.example": Date()]).write(to: f)
        #expect(try vault().allowed().isEmpty)
        try vault(SymmetricKey(size: .bits256)).save(allowed: ["evil.example": Date()])
        #expect(try vault().allowed().isEmpty)
    }
    /// The Keychain doesn't answer while the user takes a site back.
    @MainActor @Test func takenBackCountsAlsoWhenTheListCanNotBeRead() throws {
        defer { clean() }
        nonisolated(unsafe) var isShut = false
        let k = key, v = Vault(folder: folder) { if isShut { throw Failure("locked") }; return k }
        for s in ["shop.example", "other.example", "third.example"] { Logins(vault: v).allow(s) }
        let l = Logins(vault: v)
        isShut = true
        #expect(throws: Failure.self) { try l.forget("shop.example") }
        isShut = false
        try l.read()
        #expect(!l.allows("shop.example") && l.allows("other.example"))
        #expect(try v.allowed().keys.sorted() == ["other.example", "third.example"])
        isShut = true
        #expect(throws: Failure.self) { try l.forget("other.example") }
        #expect(!l.allows("other.example"))
    }
    @MainActor @Test func everythingIsTakenBackWithoutTheKey() throws {
        defer { clean() }
        for s in ["shop.example", "other.example"] { Logins(vault: vault()).allow(s) }
        let l = Logins(vault: Vault(folder: folder) { throw Failure("locked") })
        try l.forgetAll()
        #expect(try l.sites.isEmpty && vault().allowed().isEmpty)
        let again = Logins(vault: vault())
        try again.read()
        #expect(again.sites.isEmpty)
    }
    /// The last site is taken back, and its file can't be removed.
    @MainActor @Test func aListThatStaysIsAnError() throws {
        defer { chmod(folder.path, 0o700); clean() }
        let l = Logins(vault: vault())
        l.allow("shop.example")
        chmod(folder.path, 0o500)
        #expect(throws: (any Error).self) { try l.forget("shop.example") }
        #expect(!l.allows("shop.example"))
        chmod(folder.path, 0o700)
        try l.forget("shop.example")
        #expect(try vault().allowed().isEmpty)
    }
    @Test func namesStayInTheFolder() {
        defer { clean() }
        for s in ["../x", "a/b", "", ".", "..", ".hidden", "a..b", "A.example"] { #expect(throws: Failure.self, "\(s)") { try vault().save(some, for: s) } }
    }
    @Test func whatBelongsToALogin() {
        for (d, s, yes) in [(".shop.example", "shop.example", true), ("www.shop.example", "shop.example", true), ("notshop.example", "shop.example", false), ("accounts.google.com", "shop.example", false),
                            (".slack.com", "team.slack.com", true), ("other.slack.com", "team.slack.com", false), ("com", "shop.com", false)] { #expect(Accounts.belongs(d, to: s) == yes, "\(d) \(s)") }
        let c = HTTPCookie(properties: [.name: "a", .value: "b", .domain: ".shop.example", .path: "/", .secure: "TRUE", HTTPCookiePropertyKey("HttpOnly"): "TRUE", .sameSitePolicy: "strict", .expires: Date(timeIntervalSinceNow: 9999)])!
        let r = Accounts.cookies(Accounts.data([c]))
        #expect(r.count == 1 && r[0].name == "a" && r[0].isSecure && r[0].isHTTPOnly && r[0].sameSitePolicy == .sameSiteStrict && r[0].domain == ".shop.example" && r[0].expiresDate != nil)
    }
    @Test func pagesThatWantASignIn() {
        func u(_ s: String) -> URL { URL(string: "https://" + s)! }
        for s in ["github.com/login?return_to=x", "github.com/session/new", "accounts.google.com/v3/signin/identifier", "login.microsoftonline.com/common/oauth2/v2.0/authorize", "x.example/users/sign_in", "x.example/sso", "auth.openai.com/log-in"] { #expect(SignedOut.looksLikeSignIn(u(s)), "\(s)") }
        for s in ["github.com/login/oauth/authorize?client_id=1", "github.com/login/device", "shop.example/orders", "blog.example/logins-explained", "docs.example/author"] { #expect(!SignedOut.looksLikeSignIn(u(s)), "\(s)") }
        #expect(SignedOut.looksLikeSignIn(u("github.com/login/oauth/authorize?client_id=1"), away: true))
    }
    @Test func whatMayBeAskedOfAnotherSite() {
        func u(_ s: String) -> URL { URL(string: "https://" + s)! }
        for s in ["app.example/callback?code=1", "app.example/x?ticket=ST-1", "app.example/x.zip?a=1&token=2", "app.example/#access_token=1", "app.example/acs?SAMLResponse=x", "app.example/x?state=1", "ada@app.example/x.zip"] { #expect(SignedOut.carriesACode(u(s)), "\(s)") }
        for s in ["cdn.example/a.zip", "cdn.example/a.zip?X-Amz-Signature=1&X-Amz-Expires=300", "cdn.example/f?id=5&rscd=attachment"] { #expect(!SignedOut.carriesACode(u(s)) && SignedOut.looksLikeFile(u(s)), "\(s)") }
        for s in ["app.example/", "app.example/callback", "app.example/page.html", "app.example/v1.2", "app.example/x?name=a.zip"] { #expect(!SignedOut.looksLikeFile(u(s)), "\(s)") }
    }
    @Test func loginsThatOpenMessages() {
        for s in ["google.com", "live.com", "icloud.com", "team.slack.com", "whatsapp.com", "discord.com"] { #expect(Rules.holdsMessages(s), "\(s)") }
        for s in ["github.com", "netflix.com", "shop.example"] { #expect(!Rules.holdsMessages(s), "\(s)") }
    }
}
