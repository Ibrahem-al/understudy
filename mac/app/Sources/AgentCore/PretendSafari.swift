import AppKit
import WebKit

/// Stands in for the user's Safari, for tests and private copies: pages that are never shown, without any login. It writes down what was asked of it.
@MainActor
package final class PretendSafari: NSObject, SafariBridge, WKNavigationDelegate {
    package struct Tab { package let web: WKWebView; package var address: String, window: Int, isPrivate = false }
    /// How it writes an address: the real one gives some the way they were typed.
    package var written: (String) -> String = { $0 }
    package var pages: [Tab] = [], log: [String] = [], shown: [Int: Int] = [:], front = 7, missing: Switch?
    package var isInFront = true
    /// The text of a made-up page. Without one, the real page is loaded.
    package var page: ((URL) -> String?)?
    /// Only the first `n` of the tabs that should close do, as when Safari asks something.
    package var stuck = false
    /// As on a Mac: the user sees one window at a time, or another app. So often macOS goes to an old window of Safari's instead of the one that was asked for, or
    /// nowhere at all when there is none.
    package var misses = 0, minimised: Set<Int> = [], sincePressed = Double.infinity
    package func isSeen(_ window: Int) -> Bool { isInFront && front == window && !minimised.contains(window) }
    /// Windows on another Space.
    package var far: Set<Int> = []
    package func isNear(_ window: Int) -> Bool { isSeen(window) || !far.contains(window) }
    /// For tests: what happens to a page right before a script gets to it.
    package var beforeRun: ((String) async -> Void)?
    /// How long it is busy before it gets to a script.
    package var delay = 0.0
    package init(page: ((URL) -> String?)? = nil) { self.page = page }

    @discardableResult package func add(_ u: URL, window: Int = 7, isPrivate: Bool = false, at i: Int? = nil) -> SafariTab {
        _ = NSApplication.shared
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: c)
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 Safari/605.1.15"
        w.navigationDelegate = self
        let own = pages.indices.filter { pages[$0].window == window }, index = min(i ?? own.count, own.count)
        pages.insert(.init(web: w, address: written(u.absoluteString), window: window, isPrivate: isPrivate), at: index < own.count ? own[index] : (own.last.map { $0 + 1 } ?? pages.count))
        load(u, in: w)
        return .init(window: window, index: index + 1)
    }
    /// Where a server sends an address on to.
    package var leads: (URL) -> URL = { $0 }
    /// How long a server takes to answer a click. As in Safari the tab has the new address by then, and the old page, which knows that it is being left.
    package var answers = 0.0
    private func load(_ address: URL, in w: WKWebView) {
        let u = leads(address)
        if answers > 0, let i = pages.firstIndex(where: { $0.web === w }), w.url != nil {
            pages[i].address = written(address.absoluteString)
            w.evaluateJavaScript("dispatchEvent(new Event('beforeunload'));0")
            Task { [answers] in try? await Task.sleep(for: .seconds(answers)); if let i = pages.firstIndex(where: { $0.web === w }), pages[i].address == written(address.absoluteString) { show(u, in: w) } }
        } else { show(u, in: w) }
    }
    private func show(_ u: URL, in w: WKWebView) {
        if let i = pages.firstIndex(where: { $0.web === w }) { pages[i].address = written(u.absoluteString) }
        if let page { w.loadHTMLString(page(u) ?? "<h1>Private things of \(u.host() ?? "")</h1>", baseURL: u) } else { w.load(URLRequest(url: u)) }
    }
    package func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard page != nil, a.navigationType != .other || a.request.url.map({ written($0.absoluteString) }) != pages.first(where: { $0.web === w })?.address, let u = a.request.url, u.scheme == "https" else { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        load(u, in: w)
    }
    package func webView(_ w: WKWebView, didCommit _: WKNavigation!) { if page == nil, let i = pages.firstIndex(where: { $0.web === w }), let u = w.url { pages[i].address = written(u.absoluteString) } }

    private func place(_ t: SafariTab) -> Int? { let own = pages.indices.filter { pages[$0].window == t.window }; return own.indices.contains(t.index - 1) ? own[t.index - 1] : nil }
    private func ready(_ s: String) throws { log.append(s); if let missing, !(missing == .javascript && s != "run") { throw Missing(missing) } }

    package func open(_ url: URL, alone: Bool) async throws -> SafariTab {
        try ready("open \(url.absoluteString)")
        let w = alone ? (pages.map(\.window).max() ?? 6) + 1 : pages.contains { $0.window == front && !$0.isPrivate } ? front : (pages.first { !$0.isPrivate }?.window ?? front + 1), t = add(url, window: w)
        shown[w] = t.index // seen only once it is shown
        if pages.count == 1 { front = w }
        return t
    }
    package func open(_ url: URL, in window: Int) async throws -> SafariTab {
        try ready("tab \(url.absoluteString)")
        guard pages.contains(where: { $0.window == window }) else { throw Failure("there is no such window") }
        if shown[window] == nil { shown[window] = 1 }
        return add(url, window: window)
    }
    package func tabs() async throws -> [OpenTab] {
        try ready("tabs")
        return Set(pages.map(\.window)).sorted { ($0 == front ? -1 : $0) < ($1 == front ? -1 : $1) }.flatMap { w in
            pages.filter { $0.window == w }.enumerated().map { i, p in OpenTab(tab: .init(window: w, index: i + 1), address: p.address, title: p.web.title ?? "", isShown: (shown[w] ?? 1) == i + 1, isPrivate: p.isPrivate) }
        }
    }
    package func at(_ t: SafariTab) async throws -> (address: String, others: [String])? {
        try ready("at")
        guard let i = place(t) else { return nil }
        if page == nil, let u = pages[i].web.url { pages[i].address = written(u.absoluteString) }
        return (pages[i].address, pages.indices.filter { pages[$0].window == t.window && $0 != i }.map { pages[$0].address })
    }
    package func go(_ url: URL, in t: SafariTab, from: String) async throws {
        try ready("go \(url.absoluteString)")
        guard let i = place(t), pages[i].address == from else { throw Failure("the tab has changed") }
        load(url, in: pages[i].web)
    }
    /// For tests: what the user does right after a tab has come to the front.
    package var afterShow: (() -> Void)?
    package func show(_ t: SafariTab, from: String) async throws {
        try ready("show \(t.window) \(t.index)")
        guard let i = place(t), pages[i].address == from else { throw Failure("the tab has changed") }
        shown[t.window] = t.index
        minimised.remove(t.window)
        if misses > 0 { misses -= 1; if let old = pages.first(where: { $0.window != t.window }) { (front, isInFront) = (old.window, true) }; return }
        (front, isInFront) = (t.window, true)
        if let f = afterShow { afterShow = nil; f() }
    }
    package func run(_ script: String, in t: SafariTab) async throws -> String? {
        try ready("run")
        guard let i = place(t) else { throw Failure("there is no such tab") }
        ran.append(pages[i].address)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        await beforeRun?(script)
        do { return try await pages[i].web.evaluateJavaScript(script) as? String }
        // The page was replaced in this very moment. Safari gives nothing back then, and that is what the real one makes of it.
        catch let e as NSError where e.domain == WKErrorDomain && e.code == WKError.javaScriptResultTypeIsUnsupported.rawValue { return "" }
    }
    /// The pages in which a script was run.
    package var ran: [String] = []
    package func close(_ some: [OpenTab]) async throws {
        try ready("close \(some.count)")
        for t in some.sorted(by: { $0.tab.index > $1.tab.index }).dropLast(stuck ? 1 : 0) { if let i = place(t.tab), pages[i].address == t.address {
            pages.remove(at: i)
            // The one in front stays there, whatever closes beside it.
            let w = t.tab.window, n = shown[w] ?? 1
            shown[w] = max(1, min(t.tab.index < n ? n - 1 : n, pages.filter { $0.window == w }.count))
        } }
    }
}
