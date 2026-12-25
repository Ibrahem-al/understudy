import WebKit

/// The page in the sign-in window, where the user signs in by themselves. None of our scripts run in it, and nothing reads it: all it tells
/// is which site it is on. It has the site's store to itself until the user is done.
@MainActor
package final class SignInPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    package let web: WKWebView
    /// Where the page on show really comes from. Empty for one without an address, such as a pop-up that another page filled in.
    package private(set) var host = "", isSecure = false
    /// Why something didn't open, for the user.
    package private(set) var note = ""
    package var changed: () -> Void = {}, closed: () -> Void = {}
    /// A window of its own, such as for "Sign in with Google". False when there is no room for one.
    package var opened: (SignInPage) -> Bool = { _ in false }
    private let plain: Bool

    package convenience init(_ store: WKWebsiteDataStore) { self.init(store, plain: false) }
    /// `plain` is for the practice server in the tests.
    convenience init(_ store: WKWebsiteDataStore, plain: Bool) {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store
        c.applicationNameForUserAgent = "Version/26.2 Safari/605.1.15" // the same as `WebSurface`, or some sites end the login
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        self.init(c, plain: plain)
    }
    private init(_ c: WKWebViewConfiguration, plain: Bool) {
        self.plain = plain
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 640), configuration: c)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
    }
    package func go(_ u: URL) { web.load(URLRequest(url: u)) }
    /// Tried once when the first address can't be reached.
    package var other: URL?
    package func stop() {
        web.stopLoading()
        (web.navigationDelegate, web.uiDelegate) = (nil, nil)
        web.loadHTMLString("", baseURL: nil)
    }

    /// Why a page must not open even here, or nil.
    private func refusal(_ u: URL) -> String? {
        switch u.scheme?.lowercased() {
        case "https": break
        case "http": if !plain { return "\(u.host() ?? "This page") isn’t encrypted (http), so it was not opened." }
        case "about": return nil
        default: return "This link would open something else, which isn’t possible here."
        }
        // "Sign in with Apple" goes through the address that also manages the Apple Account. Only that part of it is let through.
        if u.host()?.lowercased() == "appleid.apple.com", u.path().hasPrefix("/auth/") { return nil }
        return Rules.site(u, askedByUser: true).map { $0 + "." }
    }

    package func webView(_: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url, !a.shouldPerformDownload else { return decisionHandler(.cancel) }
        guard a.targetFrame?.isMainFrame ?? true else { return decisionHandler(.allow) }
        if let no = refusal(u) { note = no; changed(); return decisionHandler(.cancel) }
        note = ""
        decisionHandler(.allow)
    }
    package func webView(_: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) { decisionHandler(r.canShowMIMEType ? .allow : .cancel) }
    /// Only now is the page the one on show. Before this, its address would stand over the content of the page before it.
    package func webView(_: WKWebView, didCommit _: WKNavigation!) {
        (host, isSecure, other) = (web.url?.host() ?? "", web.url?.scheme == "https", nil)
        changed()
    }
    package func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError e: Error) {
        guard (e as NSError).code != NSURLErrorCancelled, (e as NSError).code != 102 else { return }
        if let u = other { other = nil; return go(u) }
        note = "The page did not load: \(e.localizedDescription)"
        changed()
    }
    package func webView(_: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url, u.absoluteString != "", let no = refusal(u) { note = no; changed(); return nil }
        let p = SignInPage(c, plain: plain)
        return opened(p) ? p.web : nil
    }
    package func webViewDidClose(_: WKWebView) { closed() }
    package func webView(_: WKWebView, requestMediaCapturePermissionFor _: WKSecurityOrigin, initiatedByFrame _: WKFrameInfo, type _: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
}
