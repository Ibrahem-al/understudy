import Foundation

/// Reads public pages out of sight, several at once, the way anybody gets them: without cookies and without the user's logins. Nothing is kept.
/// It says that it is a program. A page that doesn't want one, or that shows nothing without its scripts, is left out and opened in front as usual.
package final class Reader: Sendable {
    package struct Page: Sendable {
        package let address: URL, title: String, text: String
        /// Pages it names whose address alone says enough to end on them, such as the videos of a channel.
        package var leads: [URL] = []
    }
    typealias Lookup = @Sendable (String) -> [String]
    private let isAllowed: @Sendable (URL) -> Bool, lookup: Lookup, wire: Wire, session: URLSession
    /// Whether a page may be read this way. YouTube wants no programs on its search and its feeds.
    package static let mayRead: @Sendable (URL) -> Bool = { u in
        isPublic(u) && Rules.site(u, askedByUser: true, signedIn: true) == nil && !(u.host()?.lowercased().hasSuffix("youtube.com") == true && ["results", "feeds"].contains(u.standardized.pathComponents.first { $0 != "/" }?.lowercased() ?? ""))
    }
    /// `isAllowed` is asked for every address, also for those that a page sends on to.
    package convenience init(isAllowed: @escaping @Sendable (URL) -> Bool) { self.init(isAllowed: isAllowed, lookup: Self.addresses) }
    init(isAllowed: @escaping @Sendable (URL) -> Bool, lookup: @escaping Lookup) {
        let c = URLSessionConfiguration.ephemeral
        (c.httpCookieStorage, c.urlCache, c.urlCredentialStorage, c.httpShouldSetCookies, c.timeoutIntervalForRequest, c.waitsForConnectivity) = (nil, nil, nil, false, 5, false)
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (compatible; PageReader/1.0)", "Accept": "text/html", "Accept-Language": Locale.preferredLanguages.first ?? "en"] // all of them would help to recognize somebody
        // Never through a proxy: then only the proxy would know where a name leads. Where there is one, nothing is read at all, see `best`.
        (c.timeoutIntervalForResource, c.connectionProxyDictionary) = (5, [:])
        (self.isAllowed, self.lookup, wire) = (isAllowed, lookup, Wire(isAllowed, lookup))
        session = URLSession(configuration: c, delegate: wire, delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    /// The best of these pages that can be read soon, in their order.
    package func best(of us: [URL], about words: String, count: Int = 3, limit: Double = 1.5) async -> [Page] {
        guard !Self.hasProxy() else { return [] }
        return await Self.soonest(count, of: us.count, limit: limit) { await self.page(us[$0], about: words) }
    }
    /// It doesn't wait for slow ones once two are there. When there are enough, those that stand before them have another moment: the best page is
    /// often a long one, and to do without it costs far more than that.
    static func soonest<T: Sendable>(_ count: Int, of n: Int, limit: Double, _ get: @escaping @Sendable (Int) async -> T?) async -> [T] {
        await withTaskGroup(of: (Int, T?)?.self) { g in
            for i in 0..<n { g.addTask { (i, await get(i)) } }
            func atMost(_ s: Double) { g.addTask { try? await Task.sleep(for: .seconds(s)); return nil } }
            atMost(limit)
            var got: [Int: T] = [:], open = Set(0..<n)
            while !open.isEmpty, let r = await g.next(), let (i, x) = r {
                open.remove(i)
                got[i] = x
                if got.count >= count, open.allSatisfy({ $0 > got.keys.sorted()[count - 1] }) { break }
                if x != nil, got.count == 2 || got.count == count { atMost(got.count == count ? 0.12 : 0.3) }
            }
            g.cancelAll()
            return got.sorted { $0.key < $1.key }.prefix(count).map(\.value)
        }
    }
    package func page(_ u: URL, about words: String) async -> Page? {
        guard let (data, at, encoding) = await fetch(u) else { return nil }
        // Many say it only in the page itself.
        let named = encoding ?? Words.matches(#"(?i)<meta[^>]{0,200}charset=["']?([\w-]+)"#, String(decoding: data.prefix(1024), as: UTF8.self)).first?[1]
        let e = named.map { CFStringConvertIANACharSetNameToEncoding($0 as CFString) }.flatMap { $0 == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding($0)) }
        let html = e.flatMap { $0 == .utf8 ? nil : String(data: data, encoding: $0) } ?? String(decoding: data, as: UTF8.self)
        // Read in the wrong letters it would be a page all the same, and nonsense.
        guard html.unicodeScalars.reduce(0, { $1 == "\u{fffd}" ? $0 + 1 : $0 }) * 200 <= html.utf8.count, !Task.isCancelled else { return nil }
        if Channel.isOne(at) { return Channel.page(html, at) }
        let p = Plain(html)
        // Next to nothing: a page that fills itself, or one that asks who is there.
        guard !Task.isCancelled, p.lines.reduce(0, { $0 + $1.count }) >= 500 else { return nil }
        return Page(address: at, title: String(p.title.prefix(150)), text: p.text(about: words))
    }

    // MARK: Getting it

    private func fetch(_ u: URL) async -> (Data, URL, String?)? {
        guard isAllowed(u), await Self.leadsOutside(u, lookup), !Task.isCancelled else { return nil }
        let t = session.dataTask(with: u), end = Once<(Data, URL, String?)?>()
        wire.expect(t, end)
        return await withTaskCancellationHandler { t.resume(); return await end.value } onCancel: { t.cancel(); end.set(nil) }
    }
    /// The most that a page may have, and how often it may send on.
    private static let most = 4_000_000, hops = 5

    /// One answer, for one who waits for it. The first one counts, also when it comes before anybody waits.
    final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var answer: T?, waiting: CheckedContinuation<T, Never>?
        func set(_ x: T) {
            let c: CheckedContinuation<T, Never>? = lock.withLock { guard answer == nil else { return nil }; answer = .some(x); defer { waiting = nil }; return waiting }
            c?.resume(returning: x)
        }
        var value: T { get async { await withCheckedContinuation { c in
            let x: T? = lock.withLock { if answer == nil { waiting = c }; return answer }
            if let x { c.resume(returning: x) }
        } } }
    }
    private final class Wire: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        /// `isPublic` only once it is known where it went.
        private struct Fetch { var data = Data(), encoding: String? = nil, isPublic = false, hops = 0, end: Once<(Data, URL, String?)?> }
        private var fetches: [Int: Fetch] = [:]
        private let lock = NSLock(), isAllowed: @Sendable (URL) -> Bool, lookup: Lookup
        init(_ f: @escaping @Sendable (URL) -> Bool, _ l: @escaping Lookup) { (isAllowed, lookup) = (f, l) }
        func expect(_ t: URLSessionTask, _ end: Once<(Data, URL, String?)?>) { lock.withLock { fetches[t.taskIdentifier] = Fetch(end: end) } }

        func urlSession(_: URLSession, task t: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest r: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let n = lock.withLock { fetches[t.taskIdentifier]?.hops += 1; return fetches[t.taskIdentifier]?.hops ?? .max }
            guard n <= Reader.hops, let u = r.url, isAllowed(u) else { return completionHandler(nil) }
            Task { [lookup] in completionHandler(await Reader.leadsOutside(u, lookup) ? r : nil) }
        }
        func urlSession(_: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let isPage = (r as? HTTPURLResponse)?.statusCode == 200 && ["text/html", "application/xhtml+xml", "text/plain"].contains(r.mimeType ?? "")
            lock.withLock { fetches[t.taskIdentifier]?.encoding = r.textEncodingName }
            completionHandler(isPage && r.expectedContentLength <= Reader.most ? .allow : .cancel)
        }
        func urlSession(_: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
            let isTooMuch = lock.withLock {
                guard let n = fetches[t.taskIdentifier]?.data.count, n + d.count <= Reader.most else { return true }
                fetches[t.taskIdentifier]?.data.append(d)
                return false
            }
            if isTooMuch { t.cancel() }
        }
        func urlSession(_: URLSession, task t: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
            // Where it really went, whatever the name led to a moment before. What isn't known counts as no.
            let isPublic = !m.transactionMetrics.isEmpty && m.transactionMetrics.allSatisfy { !$0.isProxyConnection && $0.remoteAddress.map(Reader.isOutside) == true }
            lock.withLock { fetches[t.taskIdentifier]?.isPublic = isPublic }
        }
        func urlSession(_: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
            guard let f = lock.withLock({ fetches.removeValue(forKey: t.taskIdentifier) }) else { return }
            guard e == nil, f.isPublic, !f.data.isEmpty, let u = t.response?.url, isAllowed(u) else { return f.end.set(nil) }
            f.end.set((f.data, u, f.encoding))
        }
    }

    // MARK: Only the open internet

    /// Whether this is the address of a page on the open internet, and never that of a device at home, a program on this Mac or a company's own network.
    package static func isPublic(_ u: URL) -> Bool {
        // A page can send on to an address that is a whole letter to the model.
        guard u.scheme == "https", u.absoluteString.utf8.count <= 2000, u.user() == nil, u.password() == nil, u.port == nil || u.port == 443, let h = u.host()?.lowercased(), h.count < 254,
              h.range(of: #"^([a-z0-9_]([a-z0-9_-]*[a-z0-9])?\.)+([a-z]{2,}|xn--[a-z0-9-]+)$"#, options: .regularExpression) != nil else { return false }
        return !["local", "localhost", "localdomain", "internal", "intranet", "lan", "home", "corp", "private", "arpa", "test", "example", "invalid", "onion"].contains(h.split(separator: ".").last.map(String.init) ?? "")
    }
    /// Whether this Mac goes out over a proxy. Then only the proxy knows where a name leads, and going past it would show others what the user has chosen to hide.
    static func hasProxy(_ settings: [String: Any]? = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]) -> Bool {
        guard let settings else { return true }
        return ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable", "ProxyAutoDiscoveryEnable"].contains { (settings[$0] as? NSNumber)?.boolValue == true }
    }
    /// Whether the name leads only to addresses on the open internet. Asking can take many seconds and can't be called off, so nobody waits for it once they don't want it any more.
    private static func leadsOutside(_ u: URL, _ lookup: @escaping Lookup) async -> Bool {
        guard let host = u.host() else { return false }
        let end = Once<Bool>()
        return await withTaskCancellationHandler {
            DispatchQueue.global(qos: .userInitiated).async { let all = lookup(host); end.set(!all.isEmpty && all.allSatisfy(isOutside)) }
            return await end.value
        } onCancel: { end.set(false) }
    }
    private static func number(_ a: UnsafePointer<sockaddr>, _ size: socklen_t) -> String? {
        var s = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        return getnameinfo(a, size, &s, socklen_t(s.count), nil, 0, NI_NUMERICHOST) == 0 ? String(decoding: s.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
    }
    private static let addresses: Lookup = { host in
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, "443", &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(list) }
        // One that can't be told counts as none of the internet's.
        return sequence(first: first, next: { $0.pointee.ai_next }).map { number($0.pointee.ai_addr, $0.pointee.ai_addrlen) ?? "" }
    }
    /// The addresses of this Mac itself.
    private static func own() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { i in
            guard let a = i.pointee.ifa_addr, [AF_INET, AF_INET6].contains(Int32(a.pointee.sa_family)) else { return nil }
            return number(a, socklen_t(a.pointee.sa_len))
        }
    }
    /// Whether somebody on the open internet has this address. With the new addresses every device at home has a public one, and the ones around this Mac's own aren't outside.
    static func isOutside(_ address: String) -> Bool { isOutside(address, own: own()) }
    static func isOutside(_ address: String, own: [String]) -> Bool {
        guard isPublic(number: address) else { return false }
        func bytes(_ s: String) -> [UInt8] {
            var v4 = in_addr(), v6 = in6_addr()
            return inet_pton(AF_INET, s, &v4) == 1 ? withUnsafeBytes(of: &v4) { Array($0) } : inet_pton(AF_INET6, s, &v6) == 1 ? withUnsafeBytes(of: &v6) { Array($0) } : []
        }
        let a = bytes(address)
        // As much as a provider or a company gets at most: more is left out than needed, and what is left out is opened in front.
        return !own.contains { o in let b = bytes(o); return b.count == a.count && isPublic(number: o) && a.prefix(a.count == 4 ? 2 : 6) == b.prefix(a.count == 4 ? 2 : 6) }
    }
    private static func isPublic(number address: String) -> Bool {
        func four(_ b: ArraySlice<UInt8>) -> Bool {
            let b = Array(b)
            switch (b[0], b[1]) {
            case (0, _), (10, _), (127, _), (224..., _), (169, 254), (192, 168), (172, 16...31), (100, 64...127), (198, 18...19): return false
            case (192, 0): return b[2] != 0 && b[2] != 2
            case (192, 88): return b[2] != 99
            case (198, 51): return b[2] != 100
            case (203, 0): return b[2] != 113
            default: return true
            }
        }
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, address, &v4) == 1 { return withUnsafeBytes(of: &v4) { four(Array($0)[...]) } }
        guard !address.contains("%"), inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        let b = withUnsafeBytes(of: &v6) { Array($0) }
        // An old address in a new one: where a network has only the new kind, and as a program sees one that came the old way.
        if b.prefix(12) == [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0] || b.prefix(12) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff] { return four(b[12...]) }
        return b[0] & 0xe0 == 0x20 && !(b[0] == 0x20 && b[1] == 0x02) && !(b.prefix(4) == [0x20, 0x01, 0x0d, 0xb8]) && !(b[0] == 0x20 && b[1] == 0x01 && b[2] < 2) && !(b[0] == 0x3f && b[1] == 0xff && b[2] < 0x10)
    }
}

/// What a page says, from its source and without running anything in it.
struct Plain {
    private(set) var title = "", lines: [String] = [], facts: [String] = []

    /// Their insides are no text of the page.
    private static let raw: Set<String> = ["script", "style", "noscript", "svg", "template", "iframe", "textarea", "title", "math", "object", "canvas"]
    private static let left: Set<String> = ["nav", "footer", "button", "select", "dialog"]
    private static let blocks: Set<String> = ["p", "div", "br", "li", "ul", "ol", "dl", "dt", "dd", "tr", "table", "section", "article", "main", "header", "aside", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "figure", "figcaption", "form", "hr", "option", "summary", "details", "body", "address", "fieldset", "label"]
    private static let empty: Set<String> = ["br", "hr", "img", "input", "meta", "link", "source", "wbr", "col", "area", "base", "embed", "track", "param"]

    init(_ html: String) {
        let b = Array(html.utf8)
        self.init(b, leavesOut: true)
        // A menu that is never closed would take the rest of the page with it. What is hidden stays out all the same.
        if lines.reduce(0, { $0 + $1.count }) < 500 { self = Plain(b, leavesOut: false) }
    }
    private init(_ b: [UInt8], leavesOut: Bool) {
        var out: [UInt8] = [], i = 0, n = b.count, gone: (name: String, depth: Int)?, links = 0
        out.reserveCapacity(n / 4)
        /// Around the text of links, to know the lines that are nothing else.
        let on: UInt8 = 1, off: UInt8 = 2
        func find(_ s: String, from: Int) -> Int? {
            let w = Array(s.utf8)
            var j = from
            while j + w.count <= n {
                if b[j] == w[0] { var k = 1; while k < w.count, b[j + k] | 0x20 == w[k] | 0x20 { k += 1 }; if k == w.count { return j } }
                j += 1
            }
            return nil
        }
        while i < n {
            let c = b[i]
            guard c == 60, i + 1 < n else { // <
                if gone == nil { if c <= 32 { if out.last != 32, out.last != 10 { out.append(32) } } else { out.append(c) } }
                i += 1
                continue
            }
            if b[i + 1] == 33 || b[i + 1] == 63 { // <! and <?
                let isComment = i + 3 < n && b[i + 2] == 45 && b[i + 3] == 45
                i = (find(isComment ? "-->" : ">", from: i + (isComment ? 4 : 1)) ?? n) + (isComment ? 3 : 1)
                continue
            }
            if Task.isCancelled { break }
            let isEnd = b[i + 1] == 47
            var j = i + (isEnd ? 2 : 1), name: [UInt8] = []
            while j < n, b[j] | 0x20 >= 97 && b[j] | 0x20 <= 122 || b[j] >= 48 && b[j] <= 57 || b[j] == 45 { name.append(b[j] >= 65 && b[j] <= 90 ? b[j] | 0x20 : b[j]); j += 1 }
            guard !name.isEmpty else { if gone == nil { out.append(c) }; i += 1; continue }
            let tag = String(decoding: name, as: UTF8.self), start = j
            var quote: UInt8 = 0
            while j < n, quote != 0 || b[j] != 62 {
                if quote != 0 { if b[j] == quote { quote = 0 } } else if b[j] == 34 || b[j] == 39, b[j - 1] == 61 || b[j - 1] <= 32 { quote = b[j] }
                j += 1
            }
            let isSelfClosing = j > start && b[j - 1] == 47
            i = min(j + 1, n)
            if !isEnd, Self.raw.contains(tag), !isSelfClosing {
                let end = find("</" + tag, from: i) ?? n
                if tag == "title", title.isEmpty { title = Self.clean(String(decoding: b[i..<min(end, i + 2000)], as: UTF8.self)) }
                if tag == "script", j > start, Self.containsASCII(b, start, j, "ld+json") { note(Data(b[i..<end])) }
                i = min((find(">", from: end) ?? n) + 1, n)
                continue
            }
            if let g = gone {
                if tag == g.name { gone = isEnd ? (g.depth == 1 ? nil : (tag, g.depth - 1)) : (tag, g.depth + 1) }
                continue
            }
            if !isEnd, !Self.empty.contains(tag), leavesOut && Self.left.contains(tag) || (j > start && Self.isHidden(b, start, j)) { gone = (tag, 1); continue }
            if tag == "a" { if isEnd { if links > 0 { links -= 1; out.append(off) } } else { links += 1; out.append(on) } }
            else if tag == "td" || tag == "th" { if isEnd { out += Array(" | ".utf8) } }
            else if Self.blocks.contains(tag) {
                if out.last != 10 { out.append(10) }
                if !isEnd { if tag == "li" { out += Array("- ".utf8) } else if tag.count == 2, tag.first == "h", tag != "hr" { out += Array("# ".utf8) } }
            }
        }
        var all: [(text: String, isLink: Bool)] = [], isIn = false, last = ""
        for l in out.split(separator: 10) {
            if Task.isCancelled { return }
            var linked = 0, own = 0, t: [UInt8] = []
            for c in l { if c == on { isIn = true } else if c == off { isIn = false } else { t.append(c); if c > 32 { if isIn { linked += 1 } else { own += 1 } } } }
            let s = Self.clean(String(decoding: t.prefix(20_000), as: UTF8.self)) // more of one line is never handed on
            guard s.contains(where: { $0.isLetter || $0.isNumber }), s != last else { continue }
            last = s
            all.append((s, linked > own * 4 && s.count < 80))
        }
        // Four and more lines in a row that only lead elsewhere are mostly a menu. Under a heading they can be the answer, such as "The ten best …", so they stay, in one line.
        var kept: [String] = [], k = 0
        while k < all.count {
            var e = k
            while e < all.count, all[e].isLink { e += 1 }
            if e - k >= 4 {
                let one = all[k..<e].map { $0.text.hasPrefix("- ") ? String($0.text.dropFirst(2)) : $0.text }.joined(separator: " · ")
                kept.append(one.count <= 1400 && kept.suffix(2).contains { $0.hasPrefix("# ") } ? one : "[a list of \(e - k) links was left out here]")
                k = e
                continue
            }
            kept.append(all[k].text)
            k += 1
        }
        lines = kept.reduce(0) { $0 + $1.count } > 1200 ? kept : all.map(\.text)
    }

    /// What the page says about itself for search engines, as far as it helps to choose: how old it is, how long it takes, what it costs.
    private static let told = ["datePublished", "dateModified", "uploadDate", "startDate", "endDate", "totalTime", "prepTime", "cookTime", "recipeYield", "ratingValue", "ratingCount", "reviewCount", "price", "lowPrice", "highPrice", "priceCurrency", "openingHours"]
    private mutating func note(_ d: Data) {
        func look(_ x: Any, _ depth: Int) {
            guard depth < 8, facts.count < 24 else { return }
            if let a = x as? [Any] { a.prefix(20).forEach { look($0, depth + 1) } }
            guard let o = x as? [String: Any] else { return }
            for k in Self.told {
                guard let v = o[k], let s = v as? String ?? (v as? NSNumber)?.stringValue ?? (v as? [Any])?.first as? String, !s.isEmpty, s.count < 60 else { continue }
                let f = "\(k) \(Self.clean(s))"
                if !facts.contains(f) { facts.append(f) }
            }
            for (_, v) in o.sorted(by: { $0.key < $1.key }) where v is [Any] || v is [String: Any] { look(v, depth + 1) }
        }
        if let x = try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed) { look(x, 0) }
    }

    /// At most `limit` letters: its beginning, and from the rest the lines that have most to do with what was searched for, in their order.
    func text(about words: String, limit: Int = 7000) -> String {
        let head = facts.isEmpty ? "" : "The page's own notes: " + facts.joined(separator: ", ") + "\n", size = lines.reduce(0) { $0 + $1.count + 1 }
        guard size > limit else { return head + lines.joined(separator: "\n") }
        var chosen = Set<Int>(), left = limit
        func take(_ i: Int) { if chosen.insert(i).inserted { left -= min(lines[i].count, 1500) + 1 } }
        for i in lines.indices { if left < limit * 5 / 8 { break }; take(i) }
        let w = Words.parts(words).filter { $0.count > 2 }.map { String($0.prefix(max(4, $0.count - 2))) }
        let marks = lines.indices.map { i in let l = lines[i].lowercased(); return w.reduce(0) { $0 + (l.contains($1) ? 1 : 0) } }
        for i in lines.indices.sorted(by: { marks[$0] != marks[$1] ? marks[$0] > marks[$1] : $0 < $1 }) {
            if left <= 0 || marks[i] == 0 { break }
            // A heading alone says little, so what follows it comes too.
            for k in i...min(i + 1, lines.count - 1) where left > 0 { take(k) }
        }
        for i in lines.indices { if left <= 0 { break }; take(i) }
        var out: [String] = [], last = -1
        for i in chosen.sorted() { if i != last + 1 { out.append("[…]") }; out.append(Self.short(lines[i])); last = i }
        return head + out.joined(separator: "\n") + "\n(Shortened from \(size) letters. Open the page if what you need isn't here.)"
    }

    /// Not in the middle of a word or a number, and it shows.
    private static func short(_ s: String) -> String {
        guard s.count > 1500 else { return s }
        let p = s.prefix(1500)
        return (p.lastIndex(of: " ").map { p[..<$0] } ?? p) + " […]"
    }
    private static let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "deg": "°", "frac12": "½", "frac14": "¼", "frac34": "¾", "times": "×", "eacute": "é", "egrave": "è", "agrave": "à", "ccedil": "ç", "ntilde": "ñ", "ouml": "ö", "auml": "ä", "uuml": "ü", "Ouml": "Ö", "Auml": "Ä", "Uuml": "Ü", "szlig": "ß", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "copy": "©", "reg": "®", "trade": "™", "sup2": "²", "sup3": "³", "minus": "−", "le": "≤", "ge": "≥", "rarr": "→", "larr": "←", "thinsp": " ", "ensp": " ", "emsp": " ", "shy": "", "zwnj": "", "zwj": "", "laquo": "«", "raquo": "»", "plusmn": "±", "micro": "µ", "para": "¶", "sect": "§", "oslash": "ø", "aring": "å", "aelig": "æ", "colon": ":", "semi": ";", "sol": "/", "ast": "*", "period": "."]
    private static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = "", r = s[...]
        while let a = r.firstIndex(of: "&") {
            t += r[..<a]
            r = r[r.index(after: a)...]
            if r.first == "#" {
                // As browsers do it: any number of zeros, and the semicolon can be missing.
                var i = r.index(after: r.startIndex)
                let isHex = i < r.endIndex && (r[i] == "x" || r[i] == "X")
                if isHex { i = r.index(after: i) }
                let from = i
                while i < r.endIndex, r[i].isASCII, isHex ? r[i].isHexDigit : r[i].isNumber { i = r.index(after: i) }
                guard i > from else { t += "&"; continue }
                let digits = r[from..<i].drop { $0 == "0" }
                t += digits.count > 7 ? "\u{FFFD}" : UInt32(digits, radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String($0) } ?? "\u{FFFD}"
                r = r[i...]
                if r.first == ";" { r = r.dropFirst() }
                continue
            }
            guard let e = r.prefix(16).firstIndex(of: ";") else { t += "&"; continue }
            let n = r[..<e]
            let v = names[String(n)]
            if let v { t += v; r = r[r.index(after: e)...] } else { t += "&" }
        }
        return t + r
    }
    static func clean(_ s: String) -> String {
        let t = decodeEntities(s)
        return String(String.UnicodeScalarView(t.unicodeScalars.filter { !["\u{200B}", "\u{FEFF}", "\u{00AD}", "\u{2060}"].contains($0) })).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Hidden elements

    private static func eqASCII(_ b: [UInt8], _ s: Int, _ e: Int, _ target: StaticString) -> Bool {
        let len = target.utf8CodeUnitCount
        guard e - s == len else { return false }
        return target.withUTF8Buffer { t in
            for i in 0..<len {
                let c = b[s + i]
                if (c >= 65 && c <= 90 ? c | 0x20 : c) != t[i] { return false }
            }
            return true
        }
    }
    private static func containsASCII(_ b: [UInt8], _ s: Int, _ e: Int, _ needle: StaticString) -> Bool {
        let len = needle.utf8CodeUnitCount
        guard e - s >= len else { return false }
        return needle.withUTF8Buffer { t in
            var i = s
            while i + len <= e {
                var k = 0
                while k < len {
                    let c = b[i + k]
                    if (c >= 65 && c <= 90 ? c | 0x20 : c) != t[k] { break }
                    k += 1
                }
                if k == len { return true }
                i += 1
            }
            return false
        }
    }
    /// Reads a tag's attributes in one pass (quotes, spaces around `=`, entities in `style`) without regex.
    /// Hidden: `hidden` (not `until-found`), `aria-hidden=true`, `display: none`, `visibility: hidden|collapse`, `opacity <= 0.05`, `font-size < 1px`.
    private static func isHidden(_ b: [UInt8], _ start: Int, _ end: Int) -> Bool {
        var k = start
        while k < end {
            while k < end, b[k] <= 32 || b[k] == 47 { k += 1 }
            let ns = k
            while k < end, b[k] > 32, b[k] != 61, b[k] != 47, b[k] != 62 { k += 1 }
            let ne = k
            guard ne > ns else { if k < end { k += 1 }; continue }
            while k < end, b[k] <= 32 { k += 1 }
            var hasVal = false, vs = k, ve = k
            if k < end, b[k] == 61 {
                hasVal = true
                k += 1
                while k < end, b[k] <= 32 { k += 1 }
                if k < end, b[k] == 34 || b[k] == 39 {
                    let q = b[k]; k += 1; vs = k
                    while k < end, b[k] != q { k += 1 }
                    ve = k
                    if k < end { k += 1 }
                } else {
                    vs = k
                    while k < end, b[k] > 32 { k += 1 }
                    ve = k
                    if ve == end, ve > vs, b[ve - 1] == 47 { ve -= 1 }
                }
            }
            let len = ne - ns
            if len == 6, eqASCII(b, ns, ne, "hidden") {
                if !hasVal { return true }
                if attrText(b, vs, ve).lowercased() != "until-found" { return true }
            } else if len == 11, eqASCII(b, ns, ne, "aria-hidden") {
                if hasVal, attrText(b, vs, ve).lowercased() == "true" { return true }
            } else if len == 5, eqASCII(b, ns, ne, "style") {
                if hasVal, isHiddenStyle(b, vs, ve) { return true }
            }
        }
        return false
    }
    private static func attrText(_ b: [UInt8], _ s: Int, _ e: Int) -> String {
        var hasAmp = false
        for i in s..<e where b[i] == 38 { hasAmp = true; break }
        let raw = String(decoding: b[s..<e], as: UTF8.self)
        return (hasAmp ? decodeEntities(raw) : raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Parses a `style` value as CSS name/value pairs without comments and compares whole property names.
    private static func isHiddenStyle(_ b: [UInt8], _ vs: Int, _ ve: Int) -> Bool {
        var hasAmp = false, hasComment = false
        var i = vs
        while i < ve {
            if b[i] == 38 { hasAmp = true }
            else if b[i] == 47, i + 1 < ve, b[i + 1] == 42 { hasComment = true }
            i += 1
        }
        if hasAmp {
            let decoded = Array(decodeEntities(String(decoding: b[vs..<ve], as: UTF8.self)).utf8)
            return checkStyleBytes(decoded, 0, decoded.count, stripComments: true)
        }
        return checkStyleBytes(b, vs, ve, stripComments: hasComment)
    }
    private static func stripCSSComments(_ b: [UInt8], _ vs: Int, _ ve: Int) -> [UInt8] {
        var out: [UInt8] = [], i = vs, quote: UInt8 = 0
        out.reserveCapacity(ve - vs)
        while i < ve {
            let c = b[i]
            if quote != 0 {
                out.append(c)
                if c == 92, i + 1 < ve { i += 1; out.append(b[i]) } // escaped char in string
                else if c == quote { quote = 0 }
                i += 1
            } else if c == 34 || c == 39 {
                quote = c; out.append(c); i += 1
            } else if c == 47, i + 1 < ve, b[i + 1] == 42 { // /*
                i += 2
                while i + 1 < ve, !(b[i] == 42 && b[i + 1] == 47) { i += 1 }
                i = i + 1 < ve ? i + 2 : ve
            } else {
                out.append(c); i += 1
            }
        }
        return out
    }
    private static func checkStyleBytes(_ b: [UInt8], _ vs: Int, _ ve: Int, stripComments: Bool) -> Bool {
        if stripComments {
            let clean = stripCSSComments(b, vs, ve)
            return checkStyleBytes(clean, 0, clean.count, stripComments: false)
        }
        var display = (hide: false, imp: false), vis = (hide: false, imp: false), opacity = (hide: false, imp: false), font = (hide: false, imp: false)
        func apply(_ slot: inout (hide: Bool, imp: Bool), _ hide: Bool, _ imp: Bool) { if imp || !slot.imp { slot = (hide, imp) } }
        var i = vs
        while i < ve {
            let ds = i
            var quote: UInt8 = 0, parens = 0
            while i < ve {
                let c = b[i]
                if quote != 0 {
                    if c == 92, i + 1 < ve { i += 2; continue }
                    if c == quote { quote = 0 }
                } else if c == 34 || c == 39 { quote = c }
                else if c == 40 { parens += 1 }
                else if c == 41, parens > 0 { parens -= 1 }
                else if c == 59, parens == 0 { break } // ;
                i += 1
            }
            let de = i
            if i < ve { i += 1 }
            // Split declaration on first ':'
            var colon = ds
            while colon < de, b[colon] != 58 { colon += 1 }
            guard colon < de else { continue }
            var ps = ds, pe = colon
            while ps < pe, b[ps] <= 32 { ps += 1 }
            while pe > ps, b[pe - 1] <= 32 { pe -= 1 }
            let plen = pe - ps
            guard plen == 7 || plen == 9 || plen == 10 else { continue }
            let kind: Int
            if plen == 7, eqASCII(b, ps, pe, "display") { kind = 1 }
            else if plen == 10, eqASCII(b, ps, pe, "visibility") { kind = 2 }
            else if plen == 7, eqASCII(b, ps, pe, "opacity") { kind = 3 }
            else if plen == 9, eqASCII(b, ps, pe, "font-size") { kind = 4 }
            else { continue }
            var valS = colon + 1, valE = de
            while valS < valE, b[valS] <= 32 { valS += 1 }
            while valE > valS, b[valE - 1] <= 32 { valE -= 1 }
            var imp = false
            // Strip trailing `!important` (with optional space between `!` and `important`).
            if valE - valS >= 10, eqASCII(b, valE - 9, valE, "important") {
                var p = valE - 9
                while p > valS, b[p - 1] <= 32 { p -= 1 }
                if p > valS, b[p - 1] == 33 {
                    imp = true; valE = p - 1
                    while valE > valS, b[valE - 1] <= 32 { valE -= 1 }
                }
            }
            guard valE > valS else { continue }
            switch kind {
            case 1: apply(&display, eqASCII(b, valS, valE, "none"), imp)
            case 2: apply(&vis, eqASCII(b, valS, valE, "hidden") || eqASCII(b, valS, valE, "collapse"), imp)
            case 3:
                if let o = parseOpacity(b, valS, valE) { apply(&opacity, o <= 0.05, imp) }
            case 4:
                if let px = parseFontSizePx(b, valS, valE) { apply(&font, px < 1.0, imp) }
            default: break
            }
        }
        return display.hide || vis.hide || opacity.hide || font.hide
    }
    /// Parses a leading CSS number and returns `(value, unitStartIndex)` or nil.
    private static func parseCSSNumber(_ b: [UInt8], _ s: Int, _ e: Int) -> (Double, Int)? {
        var i = s
        if i < e, b[i] == 43 || b[i] == 45 { i += 1 } // + or -
        var hasDigits = false
        while i < e, b[i] >= 48 && b[i] <= 57 { hasDigits = true; i += 1 }
        if i < e, b[i] == 46 { // .
            i += 1
            while i < e, b[i] >= 48 && b[i] <= 57 { hasDigits = true; i += 1 }
        }
        guard hasDigits else { return nil }
        if i < e, b[i] == 101 || b[i] == 69 { // e or E
            let save = i; i += 1
            if i < e, b[i] == 43 || b[i] == 45 { i += 1 }
            var expDigits = false
            while i < e, b[i] >= 48 && b[i] <= 57 { expDigits = true; i += 1 }
            if !expDigits { i = save }
        }
        let v = i - s <= 60 ? Double(String(decoding: b[s..<i], as: UTF8.self)) ?? .nan : .nan
        return (v.isFinite ? v : long(b[s..<i]), i)
    }
    /// `Double` gives up on a very long number, and on one that is too large. Only its first digits count, and where the point is.
    private static func long(_ b: ArraySlice<UInt8>) -> Double {
        var v = 0.0, digits = 0, shift = 0, power = 0, isLess = false, part = 0
        for c in b {
            switch c {
            case 45: if part == 2 { isLess = true }
            case 46: part = 1
            case 101, 69: part = 2
            case 48...57 where part == 2: power = min(power * 10 + Int(c - 48), 100_000_000)
            case 48...57:
                let isKept = digits < 18 && (v > 0 || c > 48)
                if isKept { v = v * 10 + Double(c - 48); digits += 1 }
                if part == 1, isKept || v == 0 { shift -= 1 } else if part == 0, !isKept, v > 0 { shift += 1 }
            default: break
            }
        }
        let p = shift + (isLess ? -power : power), size = v == 0 || p < -400 ? 0 : p > 400 ? .greatestFiniteMagnitude : min(v * pow(10, Double(p)), .greatestFiniteMagnitude)
        return b.first == 45 ? -size : size
    }
    private static func parseOpacity(_ b: [UInt8], _ s: Int, _ e: Int) -> Double? {
        guard let (v, u) = parseCSSNumber(b, s, e) else { return nil }
        if u == e { return v }
        if u + 1 == e, b[u] == 37 { return v / 100.0 } // %
        return nil
    }
    private static func parseFontSizePx(_ b: [UInt8], _ s: Int, _ e: Int) -> Double? {
        guard let (v, u) = parseCSSNumber(b, s, e), v >= 0 else { return nil }
        if u == e { return v == 0 ? 0 : nil }
        if u + 1 == e, b[u] == 37 { return v * 0.16 }
        if eqASCII(b, u, e, "px") { return v }
        if eqASCII(b, u, e, "pt") { return v * (4.0 / 3.0) }
        if eqASCII(b, u, e, "pc") { return v * 16.0 }
        if eqASCII(b, u, e, "in") { return v * 96.0 }
        if eqASCII(b, u, e, "cm") { return v * (96.0 / 2.54) }
        if eqASCII(b, u, e, "mm") { return v * (96.0 / 25.4) }
        if eqASCII(b, u, e, "q") { return v * (96.0 / 101.6) }
        if eqASCII(b, u, e, "em") || eqASCII(b, u, e, "rem") { return v * 16.0 }
        if eqASCII(b, u, e, "ex") || eqASCII(b, u, e, "ch") { return v * 8.0 }
        if eqASCII(b, u, e, "vw") || eqASCII(b, u, e, "vh") || eqASCII(b, u, e, "vmin") || eqASCII(b, u, e, "vmax") { return v * 10.0 }
        return nil
    }
}

/// A YouTube channel's page with its videos, newest first.
enum Channel {
    static func isOne(_ u: URL) -> Bool { u.host() == "www.youtube.com" && u.path().range(of: #"^/(@[^/]+|(channel|c|user)/[^/]+)/videos/?$"#, options: .regularExpression) != nil }
    static func isYouTube(_ u: URL) -> Bool { ["www.youtube.com", "youtube.com", "m.youtube.com", "music.youtube.com"].contains(u.host()?.lowercased() ?? "") }
    /// "https://www.youtube.com/@name/anything" → its page with the videos.
    static func videos(_ u: URL) -> URL? {
        guard isYouTube(u), let m = Words.matches(#"^/(@[^/]+|(?:channel|c|user)/[^/]+)"#, u.path(percentEncoded: true)).first else { return nil }
        return URL(string: "https://www.youtube.com/\(m[1])/videos")
    }
    static func page(_ html: String, _ at: URL) -> Reader.Page? {
        guard let a = html.range(of: "ytInitialData = ") ?? html.range(of: #"<script[^>]*id="yt-initial-data"[^>]*>"#, options: .regularExpression), let e = html.range(of: "</script>", range: a.upperBound..<html.endIndex),
              let d = try? JSONSerialization.jsonObject(with: Data(html[a.upperBound..<e.lowerBound].trimmingCharacters(in: .init(charactersIn: "; \n")).utf8)) as? [String: Any] else { return nil }
        var tiles: [[String: Any]] = [], heads: [[String: Any]] = []
        /// In the order of the page, because the newest comes first.
        func all(_ x: Any?, _ name: String, _ out: inout [[String: Any]]) {
            if let l = x as? [Any] { l.forEach { all($0, name, &out) } }
            for (k, v) in (x as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) { if k == name, let o = v as? [String: Any] { out.append(o) } else { all(v, name, &out) } }
        }
        func texts(_ x: Any?) -> [String] { var o: [[String: Any]] = []; all(x, "text", &o); return o.compactMap { $0["content"] as? String } }
        all(d["contents"], "lockupViewModel", &tiles)
        all(d["header"], "contentMetadataViewModel", &heads)
        let about = (d["metadata"] as? [String: Any])?["channelMetadataRenderer"] as? [String: Any], name = about?["title"] as? String ?? ""
        var rows: [String] = [], leads: [URL] = []
        for t in tiles where leads.count < 8 {
            guard let id = t["contentId"] as? String, id.range(of: #"^[\w-]{11}$"#, options: .regularExpression) != nil, let u = URL(string: "https://www.youtube.com/watch?v=" + id),
                  let m = (t["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any], let title = (m["title"] as? [String: Any])?["content"] as? String else { continue }
            var marks: [[String: Any]] = []
            all(t["contentImage"], "thumbnailBadgeViewModel", &marks)
            all(m, "badgeViewModel", &marks)
            let more = marks.compactMap { $0["text"] as? String ?? $0["badgeText"] as? String }, when = texts(m["metadata"])
            rows.append("\(leads.count + 1). \(title.prefix(120)) · \((when + more).joined(separator: " · ")) · \(u.absoluteString)")
            leads.append(u)
        }
        guard !rows.isEmpty, !name.isEmpty else { return nil }
        let size = heads.first.map { h in texts(h).joined(separator: " · ") } ?? "", says = (about?["description"] as? String ?? "").prefix(200)
        return .init(address: at, title: "\(name) - YouTube", text: "The channel \(name) (\(size)). It says of itself: \(says.replacingOccurrences(of: "\n", with: " "))\nIts videos, newest first (Shorts are not in this list, and count only when the user asks for one):\n" + rows.joined(separator: "\n"), leads: leads)
    }
}
