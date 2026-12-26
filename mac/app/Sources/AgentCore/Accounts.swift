import Foundation
import WebKit

/// The user's logins in our own hidden browser. Each site has a store of its own in memory, so one login never meets another, and only
/// `Vault` writes any of it to disk.
@MainActor
package final class Accounts {
    package enum State { case none, ready, ended }

    /// What the windows of one site share.
    fileprivate final class Store {
        let site: String, web: WKWebsiteDataStore, host: String, since: Date?
        init(_ s: String, _ w: WKWebsiteDataStore, host: String, since: Date? = nil) { (site, web, self.host, self.since) = (s, w, host, since) }
    }

    /// One window's use of a login. It says where that window may go, and has to be given back.
    @MainActor package final class Pass {
        package let site: String
        package private(set) var isOver = false
        /// Called when the user takes the login back while the window is open.
        var over: () -> Void = {}
        /// Whether an address of the site shows messages that the user still has to be asked about.
        fileprivate var isClosed: @MainActor (URL) -> Bool = { _ in false }
        let web: WKWebsiteDataStore
        fileprivate let store: Store, plain: Bool
        private weak var from: Accounts?
        fileprivate init(_ s: Store, _ a: Accounts) { (site, web, store, from, plain) = (s.site, s.web, s, a, a.plain) }

        /// Encrypted, except in tests.
        func isSecure(_ u: URL) -> Bool { u.scheme?.lowercased() == "https" || plain && u.scheme == "http" }
        /// Why this window can't show an address, or nil.
        func refusal(_ u: URL) -> String? {
            guard let h = u.host(), Logins.site(h) == site else { return "this window is signed in to \(site) and stays there. Open the other page\(u.host().map { " (\($0))" } ?? "") without the login" }
            if isClosed(u) { return "\(h) holds the user's mail or messages there, and they are asked about that for each task they speak. Open this address anew with the login" }
            return isSecure(u) ? nil : "this window is signed in to \(site), and this address there isn't encrypted (http)"
        }
        /// Why a page in a frame must not load inside this window, or nil. Cookies that hold for all customers of a service, such as Slack's, would
        /// go to another customer's page there.
        func frameRefusal(_ u: URL) -> String? {
            guard let h = u.host()?.lowercased().trimmingCharacters(in: .init(charactersIn: ".")), !h.isEmpty else { return nil }
            if !isSecure(u) { return "it isn't encrypted (http)" }
            if Logins.site(h) == site, isClosed(u) { return "it holds the user's mail or messages" }
            return Logins.site(h) != site && Logins.shared(site).map { Self.isUnder(h, $0) } ?? false ? "it belongs to another customer there" : nil
        }
        private static func isUnder(_ h: String, _ d: String) -> Bool { h == d || h.hasSuffix("." + d) }
        /// The user has just signed in, so a password field is more likely part of the page than a sign that they are signed out.
        var isFresh: Bool { (store.since?.timeIntervalSinceNow ?? -.infinity) > -120 }
        func ended() { from?.ended(store) }
        package func leave() async { await from?.leave(self) }
        fileprivate func end() { isOver = true; over() }
    }

    package let logins: Logins
    private let vault: Vault, make: () -> WKWebsiteDataStore
    /// Also those of windows from before the user signed in anew, so that signing out reaches them too.
    private var passes: [Pass] = []
    private var stores: [String: Store] = [:], opening: [String: Task<Store, Error>] = [:], ended: Set<String> = [], hosts: [String: String] = [:]
    /// What the user allowed one task only, such as their mail for a spoken one.
    /// `messages`: where that is also for the site's mail and messages.
    @MainActor package final class Grant { fileprivate var sites: [String: Date] = [:], messages: Set<String> = [], mail: Set<String> = [], isSpoken: @MainActor () -> Bool = { false }
        /// How often they were really asked.
        package fileprivate(set) var asks = 0
        package init() {}
    }
    /// When the user signed out here. Nothing from before that counts any more.
    private var forgotten: [String: Date] = [:]
    private func isGiven(_ g: Grant?, _ site: String) -> Bool { g?.sites[site].map { $0 > forgotten[site] ?? .distantPast } ?? false }
    /// Lets the practice server do without encryption. Not `package`, so only tests can reach it.
    var plain = false

    package init(vault: Vault, make: @escaping () -> WKWebsiteDataStore = { .nonPersistent() }) { (logins, self.vault, self.make) = (Logins(vault: vault), vault, make) }

    package func state(_ site: String) -> State { ended.contains(site) ? .ended : stores[site] != nil || vault.has(site) ? .ready : .none }
    /// All sites with a permission or a saved login, for the menu.
    package var sites: [String] { Set(logins.sites.keys.filter { $0.contains(".") } + vault.sites + stores.keys).sorted() }

    // MARK: Asking

    /// The check before every use of a login. Only the user's click gets past the questions, and only the sign-in window makes a login.
    /// `spoken`: anyone in the room could have said it, so mail and messages are asked about for each task, which has a `grant` for that.
    /// `isMeant`: the user's own words let their task in there. Then nobody is asked, and it holds for this task alone. What they don't say so is asked about for this task. When nobody is signed in
    /// at the site yet, the sign-in window comes, and what they do there lets that site in for agents as well. Its card says so.
    package func login(byUser: Bool, spoken: @escaping @MainActor () -> Bool = { false }, grant: Grant? = nil, isMeant: (@MainActor (_ site: String, _ place: String) -> Bool)? = nil, _ asking: @escaping Desk.Asking) -> Session.Login {
        let grant = grant ?? Grant()
        grant.isSpoken = spoken
        return { [weak self] site, why, place in
            guard let self else { return false }
            guard vault.canKeep(site) else { throw Failure("there is no login for \(site)") }
            let at = URL(string: "https://\(place.isEmpty ? site : place)"), host = place.isEmpty ? "" : at?.host() ?? site
            if let u = at, let no = Rules.site(u, askedByUser: byUser, signedIn: true) { throw Failure(no) }
            try await unlock()
            if Rules.holdsMessages(site) || Rules.holdsMessages(host) || at.map(Rules.opensMessages) ?? false { grant.mail.insert(site) }
            let isMail = !place.isEmpty && (Rules.holdsMessages(host) || at.map(Rules.opensMessages) ?? false), isTheirs = isMeant?(site, place.isEmpty ? site : place)
            if isTheirs == true { grant.sites[site] = Date(); if isMail { grant.messages.insert(site) } }
            let each = isTheirs == false || spoken() && grant.mail.contains(site)
            @MainActor func allowed() -> Bool { isTheirs == true || (each ? isGiven(grant, site) && (!isMail || grant.messages.contains(site)) : logins.allows(site)) }
            if !byUser, !allowed() || state(site) != .ready, logins.wasRefused(site) { return false }
            while !allowed() || state(site) != .ready {
                let isIn = state(site) == .ready
                // An agent could choose a page that only looks like the site's own.
                if !isIn, !host.isEmpty, byUser { hosts[site] = host }
                do {
                    // When nobody is signed in, the yes comes from the sign-in window, once it has saved a login. One question covers both.
                    grant.asks += 1
                    guard try await asking(isIn ? each ? .loginOnce : .login : each ? .signInOnce : .signIn, why, site), isIn || state(site) == .ready else { logins.refuse(site); return false }
                } catch is SignedIn { continue } // for something else
                if each { grant.sites[site] = Date(); if isMail || isMeant == nil { grant.messages.insert(site) } } else { logins.allow(site) }
            }
            return true
        }
    }

    /// The Keychain can take its time, so not on the main thread.
    private func unlock() async throws {
        _ = try await Task.detached { [vault] in try vault.key() }.value
        try logins.read()
    }

    // MARK: Windows

    /// The way into a login for a window. Checked again here, because there is no other.
    package func pass(for site: String, _ grant: Grant? = nil) async throws -> Pass {
        try await unlock()
        guard logins.allows(site) || isGiven(grant, site) else { throw Failure("this login is not allowed") }
        // The user can have added something out loud since they were asked, while this waited for another task.
        guard grant?.isSpoken() != true || !(Rules.holdsMessages(site) || grant?.mail.contains(site) == true) || isGiven(grant, site) else { throw Failure("the user has just added something by voice, so they have to be asked about this login first. Open it again") }
        let s = try await store(site), p = Pass(s, self)
        p.isClosed = { [weak self, weak grant] u in
            guard Rules.opensMessages(u) || Rules.holdsMessages(u.host()?.lowercased() ?? "") else { return false }
            // The model may know them from now on. Remembered also for a typed task, because somebody can still add something out loud.
            grant?.mail.insert(site)
            return grant?.isSpoken() == true && !(self?.isGiven(grant, site) == true && grant?.messages.contains(site) == true)
        }
        passes.append(p)
        return p
    }

    private func store(_ site: String) async throws -> Store {
        if let s = stores[site] { return s }
        let t = opening[site] ?? Task { [self] in
            guard let saved = try await read(site) else { ended.insert(site); throw Failure("the saved login for \(site) can't be read, so the user has to sign in again") }
            return Store(site, try await restore(saved), host: saved.host)
        }
        opening[site] = t
        let s: Store
        do { s = try await t.value } catch { if opening[site] == t { opening[site] = nil }; throw error }
        // Meanwhile the user may have signed in anew, or signed out.
        if let newer = stores[site] { return newer }
        guard opening[site] == t else { throw Failure("the user signed out of \(site)") }
        (stores[site], opening[site]) = (s, nil)
        return s
    }
    private func inUse(_ s: Store) -> Bool { passes.contains { $0.store === s } }

    private func read(_ site: String) async throws -> Vault.Saved? { try await Task.detached { [vault] in try vault.load(site) }.value }

    private func restore(_ s: Vault.Saved) async throws -> WKWebsiteDataStore {
        let w = make()
        for c in Self.cookies(s.cookies) { await w.httpCookieStore.setCookie(c) }
        if let d = s.storage { try? await w.restoreData(d) } // a site can do without
        return w
    }

    private func ended(_ s: Store) { if stores[s.site] === s { ended.insert(s.site) } }

    fileprivate func leave(_ p: Pass) async {
        let s = p.store
        passes.removeAll { $0 === p }
        guard !inUse(s) else { return }
        await save(s)
        // WebKit has no way to save IndexedDB. Some sites keep the login itself there, so theirs stays in memory until the app ends.
        let rest = await s.web.dataRecords(ofTypes: [WKWebsiteDataTypeIndexedDBDatabases])
        if !inUse(s), stores[s.site] === s, rest.isEmpty { stores[s.site] = nil }
    }

    // MARK: Saving

    /// Sites renew their cookies, so what is saved is brought up to date. Not after the login has ended, which would only save the loss.
    private func save(_ s: Store) async {
        guard stores[s.site] === s, !ended.contains(s.site) else { return }
        do { try await write(s) { self.stores[s.site] === s } } catch { NSLog("the login for \(s.site) was not saved: \(error)") }
    }
    /// Before the app ends.
    package func saveAll() async { for s in stores.values where inUse(s) { await save(s) } }

    /// False when it isn't wanted any more.
    @discardableResult private func write(_ s: Store, while isWanted: () -> Bool) async throws -> Bool {
        if !inUse(s) { await Self.clean(s.web, for: s.site) }
        let cookies = await s.web.httpCookieStore.allCookies(), storage = try? await s.web.fetchData(of: [WKWebsiteDataTypeLocalStorage])
        try await unlock()
        // From here on without a pause, so that signing out can't come in between and leave a file behind.
        guard isWanted() else { return false }
        try vault.save(.init(host: s.host, cookies: Self.data(cookies.filter { Self.belongs($0.domain, to: s.site) }), storage: storage), for: s.site)
        return true
    }

    /// Whether a cookie or stored data from this domain is part of a site's login: the site itself, what is under it, and what covers it.
    /// "slack.com" for "team.slack.com", but not another team, and not the Google account that was used to sign in.
    nonisolated static func belongs(_ domain: String, to site: String) -> Bool {
        let d = domain.lowercased().trimmingCharacters(in: .init(charactersIn: "."))
        return d == site || d.hasSuffix("." + site) || d.contains(".") && site.hasSuffix("." + d)
    }
    private static func clean(_ w: WKWebsiteDataStore, for site: String) async {
        let all = WKWebsiteDataStore.allWebsiteDataTypes()
        await w.removeData(ofTypes: all, for: await w.dataRecords(ofTypes: all).filter { !belongs($0.displayName, to: site) })
        for c in await w.httpCookieStore.allCookies() where !belongs(c.domain, to: site) { await w.httpCookieStore.deleteCookie(c) }
    }

    nonisolated static func data(_ c: [HTTPCookie]) -> Data {
        (try? PropertyListSerialization.data(fromPropertyList: c.compactMap { $0.properties.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.rawValue, $1 is URL ? "\($1)" : $1) }) } }, format: .binary, options: 0)) ?? Data()
    }
    nonisolated static func cookies(_ d: Data) -> [HTTPCookie] {
        ((try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [[String: Any]] ?? []).compactMap { HTTPCookie(properties: Dictionary(uniqueKeysWithValues: $0.map { (HTTPCookiePropertyKey($0), $1) })) }
    }

    // MARK: Signing in and out

    /// Where to sign in: where the user did it last time, or else the site itself. Only ever a front page, because a page inside a site can be
    /// anybody's, and a host other than the site's own only for the user's own tasks.
    package func start(_ site: String) async -> URL {
        var host = hosts[site] ?? stores[site]?.host
        if host == nil { host = (try? await read(site))??.host }
        return URL(string: "https://\(host.flatMap { Logins.site($0) == site ? $0 : nil } ?? site)/") ?? URL(string: "about:blank")!
    }
    /// A store for the sign-in window alone, so that nothing the user does there reaches a hidden window before they are done.
    /// It starts from the last login, because many sites remember a browser they know.
    package func draft(_ site: String) async -> WKWebsiteDataStore {
        if let s = (try? await read(site)) ?? nil, let w = try? await restore(s) { return w }
        return make()
    }
    /// The user is done: only what belongs to the site stays. False when there is nothing that could be a login, or when they have changed their
    /// mind meanwhile.
    package func keep(_ w: WKWebsiteDataStore, for site: String, host: String, while isWanted: @escaping () -> Bool = { true }) async throws -> Bool {
        let begun = Date()
        await Self.clean(w, for: site)
        let cookies = await w.httpCookieStore.allCookies(), stored = await w.dataRecords(ofTypes: [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeIndexedDBDatabases])
        guard !cookies.isEmpty || !stored.isEmpty, isWanted(), forgotten[site] ?? .distantPast < begun else { return false }
        let s = Store(site, w, host: Logins.site(host) == site ? host : site, since: Date())
        // No window gets it before it is saved, because the user can still cancel.
        guard try await write(s, while: { isWanted() && forgotten[site] ?? .distantPast < begun }) else { return false }
        (stores[site], opening[site], hosts[site]) = (s, nil, nil)
        ended.remove(site)
        return true
    }

    /// Signs out here: the file, the memory, the permission, and every window that is open with it.
    package func forget(_ site: String) throws {
        let s = stores.removeValue(forKey: site)
        (opening[site], forgotten[site], hosts[site]) = (nil, Date(), nil)
        ended.remove(site)
        // The rest is done in any case, and then it says what went wrong.
        let listed = Result { try logins.forget(site) }
        let open = passes.filter { $0.site == site }
        passes.removeAll { $0.site == site }
        open.forEach { $0.end() }
        defer { for w in open.map(\.web) + [s?.web].compactMap({ $0 }) { w.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {} } }
        try vault.forget(site)
        try listed.get()
    }
}
