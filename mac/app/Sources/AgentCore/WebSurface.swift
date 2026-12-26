import AppKit
import PDFKit
import WebKit

/// A web page in a private, hidden browser: the same engine as Safari, without the user's logins, or with their login for one site.
/// It has no window, so nothing it does can show, make a sound or take the keyboard.
@MainActor
package final class WebSurface: NSObject, Surface, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    /// The reader runs apart from the page's own scripts, which can neither see nor change it.
    private static let world = WKContentWorld.world(name: "understudy")
    /// Controls in the n-th embedded frame have ids from n × 100,000.
    private static let span = 100_000
    /// Ids of the buttons this file adds: OK, Cancel, the dialog's field, Save this PDF.
    private static let ok = 90_001, cancel = 90_002, field = 90_003, savePDF = 90_004

    private struct Dialog { let kind: String, text: String; var value: String; let answer: (Bool, String) -> Void }
    private struct Document { let name: String, text: String, pages: Int, file: URL }

    private let web: WKWebView, askedByUser: Bool, folder: URL, login: Accounts.Pass?
    /// Another page has been asked for and isn't there yet. Until it is, the one before it can still be read, under the new address.
    private var arriving = false, coming: WKNavigation?
    private var loading = false, problem: String?, notes: [String] = []
    private var dialog: Dialog?, document: Document?, reading: Set<ObjectIdentifier> = []
    private var frames: [(token: String, info: WKFrameInfo)] = [], shown: [Int] = []
    private var waiting: [Int: () -> Void] = [:], calls = 0
    private var saving: [ObjectIdentifier: URL] = [:]
    /// With a login: the last page asked for, always on its site, whether the site sent us off to sign in, or to its own page for that, and files that
    /// it keeps on another site.
    private var aim: URL?, sentOff = false, sentToSignIn = false, files: Set<ObjectIdentifier> = [], fetching = 0
    /// The address that is being loaded, which a redirect comes from, and whether that is a download.
    private var asking: URL?, isDownload = false
    private var downloadFailed: Date?
    package private(set) var loads = 0

    package init(_ url: URL, askedByUser: Bool = false, login: Accounts.Pass? = nil, downloads: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")) {
        (self.askedByUser, self.login, folder) = (askedByUser, login, downloads)
        let c = WKWebViewConfiguration()
        c.websiteDataStore = login?.web ?? .nonPersistent()
        c.applicationNameForUserAgent = "Version/26.2 Safari/605.1.15" // some sites refuse a browser without a version
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.allowsAirPlayForMediaPlayback = false
        c.preferences.inactiveSchedulingPolicy = .none
        // A page without a window has its timers slowed down, which makes many sites crawl.
        Self.set(c.preferences, "_setHiddenPageDOMTimerThrottlingEnabled:", false)
        Self.set(c.preferences, "_setPageVisibilityBasedProcessSuppressionEnabled:", false)
        Self.set(c.preferences, "_setUsesPageCache:", false) // it would keep pages that were left loaded
        // Runs scripts without compiling them. That halves the memory of heavy sites for about the same CPU time, and shuts out a whole class of
        // attacks by pages, which matters where agents open whatever they find.
        if #available(macOS 26.4, *) { c.defaultWebpagePreferences.securityRestrictionMode = .maximizeCompatibility }
        c.userContentController.addUserScript(WKUserScript(source: Self.awake, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        c.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: c)
        super.init()
        c.userContentController.add(Weak(self), contentWorld: Self.world, name: "frame")
        web.navigationDelegate = self
        web.uiDelegate = self
        Self.set(web, "_setPageMuted:", 1)
        Self.set(web, "_setOverrideDeviceScaleFactor:", CGFloat(1)) // a quarter of the pixels of a Retina display, which nobody would see
        login?.over = { [weak self] in self?.takenBack() }
        go(url)
    }

    /// Settings of WebKit that Apple keeps private. One that a later macOS no longer has is left out, and costs only memory or speed.
    private static func method(_ o: NSObject, _ name: String) -> IMP? {
        let s = NSSelectorFromString(name)
        return o.responds(to: s) ? class_getInstanceMethod(type(of: o), s).map(method_getImplementation) : nil
    }
    private static func set(_ o: NSObject, _ name: String, _ v: Bool) { if let m = method(o, name) { unsafeBitCast(m, to: (@convention(c) (AnyObject, Selector, Bool) -> Void).self)(o, NSSelectorFromString(name), v) } }
    private static func set(_ o: NSObject, _ name: String, _ v: Int) { if let m = method(o, name) { unsafeBitCast(m, to: (@convention(c) (AnyObject, Selector, Int) -> Void).self)(o, NSSelectorFromString(name), v) } }
    private static func set(_ o: NSObject, _ name: String, _ v: CGFloat) { if let m = method(o, name) { unsafeBitCast(m, to: (@convention(c) (AnyObject, Selector, CGFloat) -> Void).self)(o, NSSelectorFromString(name), v) } }

    /// The page's controller would otherwise keep the page alive for ever.
    private final class Weak: NSObject, WKScriptMessageHandler {
        weak var target: WebSurface?
        init(_ t: WebSurface) { target = t }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
    }

    /// Pages that don't need the login get a window without it.
    package func go(to url: URL) async -> Bool { login == nil && move(to: url) }
    /// Not from a page that is off limits, also when another one has been asked for already: on the way to another "#…" of it nothing loads, and it would go on showing the same under that address.
    package func goSignedIn(to url: URL) async -> Bool { login.map { !$0.isOver && $0.refusal(url) == nil } == true && ([web.url, web.backForwardList.currentItem?.url].allSatisfy { offLimits($0) == nil }) && move(to: url) }
    private func move(to url: URL) -> Bool {
        if let d = dialog { dialog = nil; d.answer(false, "") }
        go(url)
        return true
    }
    private func go(_ url: URL) {
        (loading, problem, document, sentOff, sentToSignIn, asking, isDownload) = (true, nil, nil, false, false, nil, false)
        // To begin with the front page, because the address may be one that only signs people in.
        if login?.refusal(url) == nil { aim = URL(string: "/", relativeTo: url)?.absoluteURL }
        // To another place on the same page nothing is loaded, but only when that page is there already.
        func bare(_ u: URL?) -> String? {
            guard let u, var c = URLComponents(url: u.standardized, resolvingAgainstBaseURL: true) else { return nil }
            (c.fragment, c.scheme, c.host) = (nil, c.scheme?.lowercased(), c.host?.lowercased())
            if c.path.isEmpty { c.path = "/" }
            if c.port == (c.scheme == "https" ? 443 : 80) { c.port = nil }
            return c.string
        }
        arriving = arriving || url.fragment == nil || bare(url) != bare(web.url)
        coming = url.isFileURL ? web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) : web.load(URLRequest(url: url))
    }

    package var address: String { web.url?.absoluteString ?? "" }
    package var place: String { web.url.flatMap { $0.isFileURL ? "a local page" : $0.host() } ?? "the page" }
    package var link: String? { web.url.flatMap { $0.scheme == "https" ? $0.absoluteString : nil } }

    /// The processes WebKit runs for this page, to measure them.
    package var helpers: (page: pid_t, gpu: pid_t, network: pid_t) {
        func pid(_ o: NSObject, _ k: String) -> pid_t { o.responds(to: NSSelectorFromString(k)) ? (o.value(forKey: k) as? NSNumber)?.int32Value ?? 0 : 0 }
        return (pid(web, "_webProcessIdentifier"), pid(web, "_gpuProcessIdentifier"), pid(web.configuration.websiteDataStore, "_networkProcessIdentifier"))
    }
    // MARK: Loading

    package func webView(_: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { (loading, arriving, coming, document) = (true, true, n, nil) }
    package func webView(_: WKWebView, didCommit n: WKNavigation!) { loads += 1; if n == nil || coming == nil || n === coming { arriving = false } }
    package func webView(_: WKWebView, didFinish n: WKNavigation!) { loading = false; if n != nil, n === coming { arriving = false } }
    package func webView(_: WKWebView, didFail _: WKNavigation!, withError e: Error) { failed(e) }
    package func webView(_: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        if n == nil || coming == nil || n === coming { arriving = false } // not when only the one before it was given up
        failed(e)
    }
    private func failed(_ e: Error) {
        loading = false
        // 102: it became a download. Cancelled: another page took its place.
        if (e as NSError).code != 102, (e as NSError).code != NSURLErrorCancelled { problem = "The page did not load: \(e.localizedDescription)" }
    }
    package func webViewWebContentProcessDidTerminate(_: WKWebView) {
        (loading, arriving, problem, dialog) = (false, false, "The page crashed. Open it again.", nil)
        release()
    }

    package func webView(_: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url, let scheme = u.scheme?.lowercased() else { return decisionHandler(.cancel) }
        // The page's scripts still run while it is being closed.
        if isClosing || login?.isOver == true { return decisionHandler(u.absoluteString == "about:blank" && a.targetFrame?.isMainFrame ?? false ? .allow : .cancel) }
        guard ["https", "http", "about", "blob", "data", "file"].contains(scheme) else {
            problem = "This link opens another app (\(scheme):), which isn't possible here."
            return decisionHandler(.cancel)
        }
        if a.targetFrame?.isMainFrame ?? true {
            // A web page must not lead to files on this Mac.
            if scheme == "file", web.url.map({ !$0.isFileURL }) ?? false { return decisionHandler(.cancel) }
            if let login {
                // A link that says "download" becomes an ordinary one when it leads to another site.
                // It comes back at once, also after it has failed because of that.
                let wasDownload = isDownload && downloadFailed.map { $0.timeIntervalSinceNow > -1 } ?? true
                downloadFailed = nil
                isDownload = a.shouldPerformDownload
                let redirected = wasDownload && !isDownload && a.navigationType == .other || a.responds(to: NSSelectorFromString("_isRedirect")) && a.value(forKey: "_isRedirect") as? Bool == true
                // A file it offers for download has the page's own origin, and doesn't replace the page.
                if let no = login.refusal(u), !(a.shouldPerformDownload && ["blob", "data"].contains(scheme)) {
                    loading = false
                    if SignedOut.looksLikeSignIn(u, away: true), a.navigationType == .other || redirected { sentOff = true }
                    else if redirected, a.request.httpMethod == "GET", SignedOut.looksLikeFile(u), mayLeave(from: asking, to: u) { fetch(u) }
                    problem = "Not opened: \(no)."
                    return decisionHandler(.cancel)
                }
                // Not when only the end of the address changes, such as a slash that was missing.
                sentToSignIn = redirected && SignedOut.looksLikeSignIn(u) && (sentToSignIn || asking.map { !SignedOut.looksLikeSignIn($0) } ?? true)
                asking = u
                if !redirected, a.request.httpMethod == "GET", !SignedOut.looksLikeSignIn(u), !SignedOut.looksLikeSignOut(u) { aim = u }
            }
            if let no = Rules.site(u, askedByUser: askedByUser, signedIn: login != nil) { problem = "Not opened: \(no)."; loading = false; return decisionHandler(.cancel) }
            (problem, sentOff) = (nil, false)
        // The login is good for all of the site, so a part that is off limits mustn't come in through a frame either.
        } else if let login, login.frameRefusal(u) ?? Rules.site(u, askedByUser: askedByUser, signedIn: Logins.site(u.host() ?? "") == login.site) != nil { return decisionHandler(.cancel) }
        decisionHandler(a.shouldPerformDownload ? .download : .allow)
    }
    package func webView(_: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        if isClosing || login?.isOver == true { return decisionHandler(r.response.url?.absoluteString == "about:blank" ? .allow : .cancel) }
        // It should never get this far.
        if r.isForMainFrame, let login, r.response.url.map({ login.refusal($0) != nil }) ?? true { return decisionHandler(.cancel) }
        let http = r.response as? HTTPURLResponse
        let attached = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        decisionHandler(attached || !r.canShowMIMEType || (r.isForMainFrame && r.response.mimeType == "application/pdf") ? .download : .allow)
    }

    // MARK: With the user's login

    /// Whether a file may be fetched from another site when this one redirects there. Not from a page that lets others sign in with this login, and
    /// not to an address with a code in it: whoever gets that could be signed in as the user.
    private func mayLeave(from: URL?, to u: URL) -> Bool {
        login?.isSecure(u) == true && Rules.site(u, askedByUser: askedByUser) == nil && from.map { !SignedOut.looksLikeSignIn($0, away: true) } ?? false
            && !SignedOut.looksLikeSignIn(u, away: true) && !SignedOut.carriesACode(u)
    }
    private func hasCookies(for u: URL) async -> Bool {
        let theirs = Logins.site(u.host() ?? "")
        return await web.configuration.websiteDataStore.httpCookieStore.allCookies().contains { Accounts.belongs($0.domain, to: theirs) }
    }
    /// Many sites keep their files on another one and only redirect there. That is followed like a picture in the page: without that
    /// site's cookies, and never as a page.
    private func fetch(_ u: URL) {
        fetching += 1
        Task {
            defer { fetching -= 1 }
            guard await !hasCookies(for: u), login?.isOver == false, !isClosing else { return }
            let d = await web.startDownload(using: URLRequest(url: u))
            files.insert(ObjectIdentifier(d))
            d.delegate = self
        }
    }
    /// The same for every download with the login: on the site, or once from there to another one, and never back.
    package func download(_ d: WKDownload, decidedPolicyForHTTPRedirection from: HTTPURLResponse, newRequest r: URLRequest) async -> WKDownload.RedirectPolicy {
        guard let login else { return .allow }
        guard let u = r.url, !login.isOver, !isClosing else { return .cancel }
        let isAway = files.contains(ObjectIdentifier(d))
        if login.refusal(u) == nil { return !isAway && Rules.site(u, askedByUser: askedByUser, signedIn: true) == nil ? .allow : .cancel }
        guard r.httpMethod ?? "GET" == "GET", mayLeave(from: from.url, to: u), await !hasCookies(for: u) else { return .cancel }
        files.insert(ObjectIdentifier(d))
        return .allow
    }

    package var signedOut: URL? {
        get async {
            guard let login, !login.isOver, !arriving, dialog == nil, document == nil else { return nil }
            // By its address alone it could be an article about signing in, or a file with that name.
            let isThere = web.url.map { $0.host() != nil && SignedOut.looksLikeSignIn($0) } ?? false
            // Right after signing in, being sent to such an address says little: then it needs a field for a name or a password.
            var isOut = sentOff || isThere && sentToSignIn && !login.isFresh
            if !isOut, isThere { isOut = (try? await run(SignedOut.wantsName)) as? Bool == true }
            if !isOut, !login.isFresh { isOut = (try? await run(SignedOut.wantsPassword)) as? Bool == true }
            guard isOut else { return nil }
            login.ended()
            // Never the page on show, which may be another site's already.
            return aim ?? URL(string: "https://\(login.site)/")
        }
    }
    /// The user signed out of the site here: nothing of it stays, not even what the page still has in memory.
    private func takenBack() {
        isHalted = true
        if let d = dialog { dialog = nil; d.answer(false, "") }
        release()
        (web.uiDelegate, document) = (nil, nil)
        leavePage()
    }
    /// The page goes, and until it has gone it can't open anything. Without us as its delegate WebKit would let it.
    private func leavePage() {
        isClosing = true
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
    }
    private var isClosing = false
    /// Stopped: an action that is under way is not finished.
    private var isHalted = false
    static let more = "⟦more⟧"
    /// What is to be pressed says more than it did before the field was left.
    static let renamed = "⟦renamed⟧"
    static let unclear = "the page asked something while this was being done, so it may have happened or not. Answer that, look, and do it again only if it hasn't happened"
    package func halt() { isHalted = true }
    /// Waits while the user has paused the work.
    var goesOn: () async throws -> Bool = { true }
    package func leaveField(for a: Action) async throws -> Left {
        guard closed == nil, dialog == nil, let (frame, b) = try? await route(a) else { return .nothing }
        let was = try await run("window.__agent?__agent.leave(\(json(b))):false", in: frame) as? Bool
        if dialog != nil { return .question }
        guard was == true else { return .nothing } // a page can change by itself all the time, and that is not about a field
        try await settle()
        return dialog == nil ? .field : .question
    }
    /// Why nothing may be read or done here, or nil.
    private var closed: String? {
        // The address is the new page's already, and what could be read is still the old one. A question of the old page can keep the new one away.
        if login?.isOver != true, arriving, dialog == nil { return "the new page hasn't come yet. Look again in a moment" }
        return offLimits
    }
    private var offLimits: String? { offLimits(web.url) }
    private func offLimits(_ u: URL?) -> String? {
        guard let login else { return nil }
        if login.isOver { return "the user took back the login for \(login.site), so this window is closed" }
        // Asked anew each time, because a page can change its address without loading another one.
        return u.flatMap { $0.absoluteString == "about:blank" ? nil : login.refusal($0) ?? Rules.site($0, askedByUser: askedByUser, signedIn: true) }
    }

    // MARK: Downloads and PDFs

    package func webView(_: WKWebView, navigationAction _: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self; loading = false }
    package func webView(_: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) {
        d.delegate = self
        loading = false
        let attached = (r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        if !attached, r.response.mimeType == "application/pdf" { reading.insert(ObjectIdentifier(d)) }
    }

    /// A name that can't leave the folder or replace a file.
    static func free(_ suggested: String, in folder: URL) -> URL {
        var name = suggested.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(120))
        if name.isEmpty { name = "download" }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var u = folder.appendingPathComponent(name), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : "." + ext)); n += 1 }
        return u
    }

    package func download(_ d: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        if isClosing || login?.isOver == true { return nil } // the window has gone, or the login
        let temporary = reading.contains(ObjectIdentifier(d))
        let to = temporary ? FileManager.default.temporaryDirectory.appendingPathComponent("understudy-\(UUID().uuidString)") : folder
        try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        if files.remove(ObjectIdentifier(d)) != nil {
            // It turned out to be a page, which must not open here.
            let type = response.mimeType?.lowercased() ?? ""
            guard (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true || !["text/", "image/"].contains(where: type.hasPrefix) && !["html", "json", "xml"].contains(where: type.contains) else { return nil }
            problem = nil
        }
        let u = Self.free(suggestedFilename, in: to)
        saving[ObjectIdentifier(d)] = u
        return u
    }
    package func downloadDidFinish(_ d: WKDownload) {
        isDownload = false // it led nowhere else
        guard let u = saving.removeValue(forKey: ObjectIdentifier(d)) else { return }
        if reading.remove(ObjectIdentifier(d)) != nil {
            let pdf = PDFDocument(url: u)
            document = Document(name: u.lastPathComponent, text: pdf?.string ?? "", pages: pdf?.pageCount ?? 0, file: u)
        } else { mark(u); notes.append("Downloaded to the user's Downloads folder: \(u.lastPathComponent)") }
    }
    package func download(_ d: WKDownload, didFailWithError e: Error, resumeData _: Data?) {
        downloadFailed = Date()
        // Then the page already says why it didn't open.
        if files.remove(ObjectIdentifier(d)) != nil || login != nil && (e as NSError).code == NSURLErrorCancelled { return }
        saving.removeValue(forKey: ObjectIdentifier(d))
        reading.remove(ObjectIdentifier(d))
        notes.append("The download failed: \(e.localizedDescription)")
    }
    /// macOS then warns before it opens a program from the web, as it does for Safari's downloads.
    private func mark(_ file: URL) {
        var u = file, v = URLResourceValues()
        v.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Understudy", kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        try? u.setResourceValues(v)
    }

    // MARK: Things a page tries to open

    package func webView(_: WKWebView, createWebViewWith _: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures _: WKWindowFeatures) -> WKWebView? {
        // A new tab opens in place.
        if let u = a.request.url, ["http", "https"].contains(u.scheme ?? "") { (coming, arriving) = (web.load(a.request), true) } else if let u = a.request.url, u.isFileURL, web.url?.isFileURL == true { go(u) }
        return nil
    }
    private func show(_ kind: String, _ text: String, _ value: String = "", _ answer: @escaping (Bool, String) -> Void) {
        dialog = Dialog(kind: kind, text: text, value: value, answer: answer)
        release()
    }
    package func webView(_: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame _: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) { show("alert", m) { _, _ in completionHandler() } }
    package func webView(_: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame _: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) { show("confirm", m) { y, _ in completionHandler(y) } }
    package func webView(_: WKWebView, runJavaScriptTextInputPanelWithPrompt m: String, defaultText d: String?, initiatedByFrame _: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) { show("prompt", m, d ?? "") { y, t in completionHandler(y ? t : nil) } }
    package func webView(_: WKWebView, runOpenPanelWith _: WKOpenPanelParameters, initiatedByFrame _: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        notes.append("The page asked for a file. Choosing files isn't possible here.")
        completionHandler(nil)
    }
    package func webView(_: WKWebView, requestMediaCapturePermissionFor _: WKSecurityOrigin, initiatedByFrame _: WKFrameInfo, type _: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }

    // MARK: Scripts

    package func userContentController(_: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let t = m.body as? String, !m.frameInfo.isMainFrame, frames.count < 500 else { return }
        frames.append((t, m.frameInfo))
    }

    /// While a page shows a dialog its scripts stand still, so calls made then come back empty instead of waiting for ever.
    private func release() { let w = waiting.values; waiting = [:]; w.forEach { $0() } }

    private func run(_ s: String, in frame: WKFrameInfo? = nil, page: Bool = false) async throws -> Any? {
        guard dialog == nil else { return nil }
        calls += 1
        let n = calls
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<Any?, Error>) in
            waiting[n] = { c.resume(returning: nil) }
            web.evaluateJavaScript(s, in: frame, in: page ? .page : Self.world) { [weak self] r in
                guard let self, waiting.removeValue(forKey: n) != nil else { return }
                switch r {
                case .success(let v): c.resume(returning: v is NSNull ? nil : v)
                // A script that returns nothing, or a page that was replaced meanwhile.
                case .failure(let e): if (e as NSError).domain == WKErrorDomain, [WKError.javaScriptResultTypeIsUnsupported.rawValue, WKError.javaScriptInvalidFrameTarget.rawValue].contains((e as NSError).code) { c.resume(returning: nil) } else { c.resume(throwing: e) }
                }
            }
        }
    }

    /// What a practice page recorded about itself.
    package func state(_ expression: String = "window.__state") async -> [String: Any] {
        let s = try? await run("JSON.stringify(\(expression))", page: true) as? String
        return s.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
    }

    // MARK: Reading

    package func view() async throws -> View {
        if let closed { return View(lines: ["(\(closed))"]) }
        if let d = dialog {
            var v = View(lines: ["Page: \(web.title ?? "") (\(place))", "-- the page asks, and waits for an answer --", d.text])
            if d.kind == "prompt" { v.lines.append("[\(Self.field) field = \"\(d.value)\"]") }
            v.lines.append("[\(Self.ok) button \"OK\"]" + (d.kind == "alert" ? "" : " [\(Self.cancel) button \"Cancel\"]"))
            return v
        }
        let extra = notes.suffix(5) + [problem].compactMap { $0 }
        if let d = document {
            let lines = d.text.split(separator: "\n").map(String.init)
            return View(lines: ["PDF: \(d.name), \(d.pages) pages (\(address))", "[\(Self.savePDF) button \"Save this PDF to Downloads\"]"]
                        + (lines.isEmpty ? ["(it has no readable text; it may be a scan)"] : Array(lines.prefix(600)) + (lines.count > 600 ? ["(\(lines.count - 600) more lines not shown)"] : [])) + extra)
        }
        shown = []
        guard let main = try await read(nil, 0) else { return View(lines: ["(empty page)"] + extra) }
        var v = View(lines: ["Page: \(web.title ?? "") (\(address.hasPrefix("file") ? "local" : address))"], items: main.items)
        if let login { v.lines[0] += " - signed in to \(login.site) as the user" }
        try await add(main.lines, to: &v, depth: 0, at: .zero)
        v.lines += extra
        if let closed { return View(lines: ["(\(closed))"]) } // another page may have come while this one was read
        return v
    }

    static let leading = "const s=new Set();for(const a of document.links){if(a.protocol=='https:'&&a.hostname!==location.hostname&&a.href.length<2000)s.add(a.href);if(s.size>=600)break}return[...s]"
    /// Where this page leads to on other sites, as in the user's own Safari.
    func leads() async -> [String] { closed != nil ? [] : (try? await run("(()=>{\(Self.leading)})()")) as? [String] ?? [] }

    private func read(_ frame: WKFrameInfo?, _ base: Int) async throws -> View? {
        guard let s = try await run("window.__agent?JSON.stringify(__agent.view(\(base))):null", in: frame) as? String, let d = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return nil }
        return View(lines: d["lines"] as? [String] ?? [], items: (d["items"] as? [[Double]] ?? []).map { Item(id: Int($0[0]), rect: CGRect(x: $0[1], y: $0[2], width: $0[3], height: $0[4]), named: $0[5] == 1) })
    }

    /// To the very end, also of a list that loads more whenever it gets there. Such a list can go on for ever, so not for longer than this.
    private func toEnd(in frame: WKFrameInfo?) async throws -> String? {
        var limit = Date().addingTimeInterval(20)
        let here = loads
        func height() async throws -> Int? { closed == nil && dialog == nil && loads == here && !isHalted ? try await run("window.__agent?__agent.end():null", in: frame) as? Int : nil }
        guard var last = try await height() else { return closed ?? "the page changed meanwhile, so this may not be the end. Look" }
        var still = Date()
        while still.timeIntervalSinceNow > -2 {
            try await Task.sleep(for: .milliseconds(80))
            // The time of a pause doesn't count.
            let t = Date()
            guard try await goesOn() else { return "the user has just said something new, so it stopped before the end" }
            (limit, still) = (limit + Date().timeIntervalSince(t), still + Date().timeIntervalSince(t))
            guard let h = try await height() else { return closed ?? "the page changed meanwhile, so this may not be the end. Look" }
            if h > last { (last, still) = (h, Date()) }
            if Date() > limit { return "it loads more and more, so this is not the end. What has come so far can be searched with find; scroll to the end again to go on" }
        }
        return nil
    }

    /// Everything the page has loaded that contains this, also out of view.
    package func find(_ text: String) async throws -> String? {
        // A page that wants a sign-in is for the user alone.
        func refuse() async throws { if let closed { throw Failure(closed) }; if login != nil, await signedOut != nil { throw Failure("the login has ended, and signing in is up to the user") } }
        try await refuse()
        if dialog != nil || document != nil { return nil }
        _ = try await view() // which frames there are
        var count = 0, lines: [String] = []
        for f in [nil] + shown.map(Optional.some) {
            guard let s = try? await run("window.__agent?JSON.stringify(__agent.find(\(f.map { ($0 + 1) * Self.span } ?? 0),\(Self.quoted(text)))):null", in: f.map { frames[$0].info }) as? String,
                  let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], let n = d["count"] as? Int, n > 0 else { continue }
            count += n
            lines += (f == nil ? [] : ["-- embedded frame --"]) + (d["lines"] as? [String] ?? [])
        }
        try await refuse() // another page may have come while this one was read
        guard count > 0 else { return "\"\(text)\" is nowhere in what the page has loaded, also not out of view." }
        return "\"\(text)\" is there \(count == 1 ? "once" : "\(count) times") in all that the page has loaded, also out of view:\n" + lines.joined(separator: "\n")
    }
    private static func quoted(_ s: String) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed)) ?? Data("\"\"".utf8), as: UTF8.self) }

    /// Puts what an embedded frame shows where the frame is.
    private func add(_ lines: [String], to v: inout View, depth: Int, at origin: CGPoint) async throws {
        for l in lines {
            guard l.hasPrefix("⟦frame "), l.hasSuffix("⟧") else { v.lines.append(l); continue }
            let p = l.dropFirst(7).dropLast().split(separator: " ")
            guard depth < 3, p.count == 3, let x = Double(p[1]), let y = Double(p[2]), let n = frames.lastIndex(where: { $0.token == p[0] }) else { continue }
            guard let inner = try? await read(frames[n].info, (n + 1) * Self.span), !inner.lines.isEmpty else { continue }
            shown.append(n)
            let here = CGPoint(x: origin.x + x, y: origin.y + y)
            v.items += inner.items.map { Item(id: $0.id, rect: $0.rect.offsetBy(dx: here.x, dy: here.y), named: $0.named) }
            v.lines.append("-- embedded frame --")
            try await add(inner.lines, to: &v, depth: depth + 1, at: here)
            v.lines.append("-- end of frame --")
        }
    }

    package func settle() async throws {
        let end = Date().addingTimeInterval(8), soft = Date().addingTimeInterval(1)
        var last = -1, still = 0, idle = 0
        while Date() < end {
            try await Task.sleep(for: .milliseconds(25))
            if dialog != nil || document != nil { return }
            // A page that was refused never starts, and nothing else says that it isn't coming.
            idle = web.isLoading ? 0 : idle + 1
            if arriving, idle > 3 { arriving = false }
            if arriving { still = 0; continue }
            if !saving.isEmpty || fetching > 0 || !files.isEmpty { still = 0; continue } // a download, for as long as the limit allows
            // A page counts as loaded once it can be read and has its styles (without them, closed menus look open), even if pictures are still coming.
            let ready = try? await run("window.__agent&&(document.readyState=='complete'||document.readyState!='loading'&&__agent.styled())&&!__agent.blank()?__agent.changes:-1") as? Int
            guard var n = ready, n >= 0 else { still = 0; if problem != nil, !loading { return }; continue }
            for f in shown where frames.indices.contains(f) { n += (try? await run("window.__agent?__agent.changes:0", in: frames[f].info) as? Int) ?? 0 }
            still = n == last ? still + 1 : 0
            last = n
            if still >= 2 || Date() > soft { return }
        }
    }

    // MARK: Acting

    /// The frame an action belongs in, with the action in that frame's own ids and places.
    private func route(_ a: Action) async throws -> (WKFrameInfo?, Action) {
        var a = a, frame: WKFrameInfo?
        if let i = a.id {
            guard i >= Self.span else { return (nil, a) }
            return (frames.indices.contains(i / Self.span - 1) ? frames[i / Self.span - 1].info : nil, a)
        }
        guard a.x != nil || ["type", "key"].contains(a.kind) else { return (nil, a) }
        for _ in 0..<3 {
            guard let s = try await run("__agent.inside(\(json(a)))", in: frame) as? String else { break }
            let p = s.split(separator: " ")
            guard p.count == 3, let n = frames.lastIndex(where: { $0.token == p[0] }) else { break }
            frame = frames[n].info
            if let x = a.x, let y = a.y { (a.x, a.y) = (x - (Double(p[1]) ?? 0), y - (Double(p[2]) ?? 0)) }
        }
        return (frame, a)
    }

    /// The page, as it calls itself, that a step was last judged on. The step is for no other one, and only the page can check that without a gap.
    private var judged: String?
    private func json(_ a: Action, on page: String? = nil) -> String {
        let d: [String: Any] = ["page": page ?? NSNull(), "kind": a.kind, "id": a.id ?? NSNull(), "text": a.text ?? NSNull(), "x": a.x ?? NSNull(), "y": a.y ?? NSNull(), "guarded": a.guarded]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: d)) ?? Data("{}".utf8), as: UTF8.self)
    }

    package func about(_ a: Action) async throws -> Control? {
        judged = "" // no page is another page too
        guard closed == nil else { return nil } // not even a name from there
        if let d = dialog {
            judged = nil
            let no = a.id == Self.cancel || (a.kind == "key" && a.text?.lowercased().hasPrefix("esc") == true) || d.kind == "alert"
            return no || a.kind == "set" ? nil : Control(role: "dialog", name: d.text)
        }
        let (frame, b) = try await route(a)
        guard let s = try await run("window.__agent?JSON.stringify({page:__agent.page,control:__agent.about(\(json(b)))}):null", in: frame) as? String, let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return nil }
        judged = d["page"] as? String // also when nothing is there yet
        return (d["control"] as? [String: Any]).flatMap { Control($0) }
    }

    package func row(_ a: Action) async throws -> String {
        guard closed == nil, dialog == nil else { return "" }
        let (frame, b) = try await route(a)
        return try await run("window.__agent?__agent.row(\(json(b))):''", in: frame) as? String ?? ""
    }
    package func mark() async throws -> View {
        var v = try await view()
        guard closed == nil, dialog == nil else { return v }
        for f in [nil] + frames.suffix(40).map({ Optional($0.info) }) { if let t = try? await run("window.__agent?__agent.mark():''", in: f) as? String { v.lines.append(t) } }
        return v
    }

    package func act(_ a: Action) async throws -> String? {
        if let no = a.kind == "goto" ? offLimits : closed { return no } // from a page that hangs there must be a way out
        if login != nil, !["goto", "scroll"].contains(a.kind), await signedOut != nil { return "the login has ended, and signing in is up to the user" }
        if let d = dialog, a.kind != "goto" {
            // It came up after the step was judged, so nobody has judged this answer.
            if judged != nil { judged = nil; return "the page has just asked something. Look, and then click [\(Self.ok)] or [\(Self.cancel)]" }
            let key = a.kind == "key" ? (a.text ?? "").lowercased() : ""
            switch (a.kind, a.id) {
            case ("set", Self.field), ("type", _): dialog!.value = a.text ?? ""; return nil
            case ("click", Self.ok): dialog = nil; d.answer(true, d.value); return nil
            case ("click", Self.cancel): dialog = nil; d.answer(false, ""); return nil
            case _ where ["return", "enter"].contains(key): dialog = nil; d.answer(true, d.value); return nil
            case _ where key.hasPrefix("esc"): dialog = nil; d.answer(false, ""); return nil
            default: return "the page waits for an answer first: click [\(Self.ok)] or [\(Self.cancel)]"
            }
        }
        if let d = document, a.id == Self.savePDF {
            let u = Self.free(d.name, in: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do { try FileManager.default.copyItem(at: d.file, to: u) } catch { return "it could not be saved: \(error.localizedDescription)" }
            mark(u)
            notes.append("Saved to the user's Downloads folder: \(u.lastPathComponent)")
            return nil
        }
        if a.kind == "goto" {
            if a.text?.lowercased() == "back" { guard web.canGoBack else { return "there is no page to go back to" }; if let n = web.goBack() { (coming, arriving) = (n, true) }; document = nil; return nil }
            guard let t = a.text, let u = URL(string: t), u.scheme == "https" else { return "goto needs a full https address, or back" }
            if let no = Rules.site(u, askedByUser: askedByUser, signedIn: login != nil) ?? login?.refusal(u) { return no }
            if let d = dialog { dialog = nil; d.answer(false, "") }
            go(u)
            return nil
        }
        let page = a.kind == "scroll" ? nil : judged // that one isn't judged
        judged = nil
        let (frame, b) = try await route(a)
        var wrong = try await run("window.__agent?__agent.act(\(json(b, on: page))):'the page is not ready'", in: frame) as? String
        if wrong == nil, dialog != nil, a.kind != "scroll" { return Self.unclear }
        while wrong == Self.more {
            if let closed { return closed }
            guard !isHalted, !Task.isCancelled, dialog == nil else { return "it was stopped before this was done" }
            wrong = try await run("window.__agent?__agent.finish(\(page.map(Self.quoted) ?? "null")):'the page is not ready'", in: frame) as? String
            guard wrong == Self.renamed else { continue }
            // Something else can be at this place by now.
            guard b.id != nil else { return a.kind == "double_click" ? "what it says changed during this, so it may be done only in part. Look again" : "what it says changed when the field before it was left, so nothing was pressed. Look again" }
            // "Close" can have become "Close account". That something is harmless was said about the old name.
            let c = try await about(a)
            judged = nil
            switch Rules.judge(a, c, place: place) {
            case .fine: wrong = Self.more
            case .never(let k): return "NOT DONE: \(k)"
            case .ask(let k), .unsure(let k): return "NOT DONE: it now says \"\((c?.name ?? "").prefix(60))\", which \(k.words). Look, and ask the user first if it is still the right one"
            }
        }
        if wrong == nil, dialog != nil, a.kind == "double_click" { return Self.unclear }
        guard wrong == nil, a.kind == "scroll", a.text?.range(of: "end|bottom", options: [.regularExpression, .caseInsensitive]) != nil else { return wrong }
        return try await toEnd(in: frame)
    }

    package func spot(_ a: Action) async throws -> CGRect? {
        guard closed == nil, dialog == nil, document == nil, let i = a.id, let r = try await view().items.first(where: { $0.id == i })?.rect else { return nil }
        // Looked up by its place alone, also through frames, and then compared.
        var p = Action(["do": "click"])
        (p.x, p.y) = (r.midX, r.midY)
        var (frame, q) = try await route(p)
        q.id = i
        return try await run("window.__agent?__agent.same(\(json(q))):false", in: frame) as? Bool == true ? r : nil
    }
    private static let asks = "the page asks something and waits for the answer"
    package func picture() async throws -> CGImage {
        if arriving, dialog != nil { throw Failure("the page asks something, and the next page hasn't come yet") }
        if let closed { throw Failure(closed) }
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = 1200
        // While a page asks something WebKit draws nothing, and its answer never comes. The question can also come up in the middle of this.
        if dialog != nil { throw Failure(Self.asks) }
        calls += 1
        let n = calls, i: NSImage? = try await withCheckedThrowingContinuation { r in
            waiting[n] = { r.resume(returning: nil) }
            web.takeSnapshot(with: c) { [weak self] i, e in
                guard self?.waiting.removeValue(forKey: n) != nil else { return }
                if let e { r.resume(throwing: e) } else { r.resume(returning: i) }
            }
        }
        if let closed { throw Failure(closed) }
        guard let i else { throw Failure(dialog != nil ? Self.asks : "the page has crashed or was just being replaced") }
        let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
        i.draw(in: NSRect(x: 0, y: 0, width: 1200, height: 800))
        NSGraphicsContext.restoreGraphicsState()
        guard let g = b.cgImage else { throw Failure("no picture") }
        return g
    }

    package var hint: String { login.map { "This window is signed in to \($0.site) as the user, and stays on that site. Open pages that don't need the login without account." } ?? "" }

    package func close() async {
        isHalted = true
        if let d = dialog { dialog = nil; d.answer(false, "") }
        release()
        web.uiDelegate = nil
        leavePage()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        if let f = document?.file { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
        await login?.leave()
    }

    /// WebKit sends focus, blur and the change before it only to a page in a window that has the keyboard (focusin and focusout always), so out of
    /// sight a calendar or a list of suggestions that opens on focus would stay shut, and a form that checks a field when it is left would never
    /// check it. `sync` sends the page what it has missed. For both scripts: each hears from the events what the other has sent already.
    private static let focusing = #"""
    const active=()=>{let e=document.activeElement;while(e?.shadowRoot?.activeElement)e=e.shadowRoot.activeElement;return e};
    let focused=null,isTyped=false;addEventListener('focus',e=>{if(e.target!==window){focused=e.composedPath()[0];isTyped=false}},true);let blurs=0;addEventListener('blur',e=>{if(e.target!==window){focused=null;blurs++}},true);
    addEventListener('input',e=>{if(e.isTrusted)isTyped=true},true);addEventListener('change',()=>{isTyped=false},true);
    // Fields can pass the keyboard back and forth for ever.
    let depth=0;const sync=()=>{if(depth>8)return;depth++;try{tell()}finally{depth--}};
    const tell=()=>{let n=active();if(!n||n===document.body||n===document.documentElement||/^I?FRAME$/.test(n.tagName))n=null;if(n===focused)return;const was=focused,say=(e,k,other)=>e.dispatchEvent(new FocusEvent(k,{composed:true,view:window,relatedTarget:other}));
      if(was){const typed=isTyped;focused=null;if(was.isConnected){if(typed&&/^(INPUT|TEXTAREA)$/.test(was.tagName))was.dispatchEvent(new Event('change',{bubbles:true}));say(was,'blur',n)}}
      if(n&&active()===n)say(n,'focus',was)};
    """#

    /// Runs with the page's own scripts. A page without a window is told it is hidden and gets no animation frames, and many sites then stay
    /// half loaded. This gives them both, at a slower pace, and keeps every page silent and free of pickers.
    static let awake = "(()=>{" + focusing + #"""
    const now=performance.now.bind(performance),later=setTimeout.bind(window);let q=new Map(),id=0,due=0;
    const tick=()=>{due=0;const c=q;q=new Map();const t=now();for(const f of c.values())try{f(t)}catch(e){later(()=>{throw e})}};
    window.requestAnimationFrame=f=>{q.set(++id,f);due||=later(tick,30);return id};window.cancelAnimationFrame=i=>{q.delete(i)};
    for(const[k,v]of[['hidden',false],['visibilityState','visible']])Object.defineProperty(Document.prototype,k,{get:()=>v,configurable:true});
    Document.prototype.hasFocus=()=>true;
    window.IntersectionObserver=class{constructor(cb,o={}){this.cb=cb;this.root=o.root||null;this.rootMargin=o.rootMargin||'0px';this.thresholds=[].concat(o.threshold??0);this.m=this.rootMargin.split(/\s+/).map(parseFloat);this.s=new Map();this.t=0}
      observe(e){if(!this.s.has(e))this.s.set(e,null);this.plan(0)}unobserve(e){this.s.delete(e)}disconnect(){this.s.clear();clearTimeout(this.t);this.t=0}takeRecords(){return[]}
      plan(d){if(!this.t&&this.s.size)this.t=later(()=>{this.t=0;this.check();this.plan(250)},d)}
      check(){const m=this.m,g=i=>m[i]??m[i-2]??m[0]??0,R=this.root?.getBoundingClientRect?.()||new DOMRect(0,0,innerWidth,innerHeight),r=new DOMRect(R.x-g(3),R.y-g(0),R.width+g(1)+g(3),R.height+g(0)+g(2)),out=[];
        for(const[e,was]of this.s){const b=e.getBoundingClientRect(),x=Math.max(b.left,r.left),y=Math.max(b.top,r.top),w=Math.min(b.right,r.right)-x,h=Math.min(b.bottom,r.bottom)-y,on=e.isConnected&&w>=0&&h>=0&&(b.width>0||b.height>0),a=b.width*b.height,k=on?(a?w*h/a:1):0,step=on?this.thresholds.filter(t=>k>=t).length+1:0;
          if(step!==was){this.s.set(e,step);out.push({target:e,isIntersecting:on,intersectionRatio:k,boundingClientRect:b,intersectionRect:on?new DOMRect(x,y,w,h):new DOMRect(),rootBounds:r,time:now()})}}
        if(out.length)try{this.cb(out,this)}catch(e){later(()=>{throw e})}}};
    const none=(p,...names)=>{for(const n of names)if(p&&n in p)p[n]=function(){return Promise.reject(new DOMException('not allowed','NotAllowedError'))}};
    none(HTMLVideoElement.prototype,'requestPictureInPicture','webkitSetPresentationMode','webkitEnterFullscreen','webkitEnterFullScreen');none(Element.prototype,'requestFullscreen','webkitRequestFullscreen','webkitRequestFullScreen');
    for(const c of[HTMLInputElement,window.HTMLSelectElement])if(c?.prototype.showPicker)c.prototype.showPicker=()=>{};
    const click=HTMLElement.prototype.click;HTMLInputElement.prototype.click=function(){if(this.type!='color')click.call(this)};
    for(const k of['focus','blur']){const f=HTMLElement.prototype[k];HTMLElement.prototype[k]=function(...a){f.apply(this,a);sync()}}
    window.print=()=>{};addEventListener('play',e=>{try{e.target.muted=true}catch{}},true)})();
    """#

    static let script = "(()=>{if(window.__agent)return;" + focusing + #"""
    const A=window.__agent={n:0,base:0,changes:0,last:Date.now(),page:Math.random().toString(36).slice(2)},ids=new WeakMap(),els=new Map(),roots=new WeakSet(),sources=[];
    const seen=new MutationObserver(()=>{A.changes++;A.last=Date.now()}),watch=r=>{if(!roots.has(r)){roots.add(r);seen.observe(r,{subtree:true,childList:true,attributes:true,characterData:true})}};watch(document);
    if(top!==self){const t=Math.random().toString(36).slice(2)+Math.random().toString(36).slice(2);webkit.messageHandlers.frame.postMessage(t);parent.postMessage({understudyFrame:t},'*')}
    addEventListener('message',e=>{const t=e.data&&typeof e.data=='object'&&e.data.understudyFrame;if(typeof t=='string'){sources.push([e.source,t]);A.changes++;e.stopImmediatePropagation()}},true);
    const frameOf=f=>/^I?FRAME$/.test(f?.tagName||'')?sources.findLast(s=>s[0]===f.contentWindow)?.[1]:null;
    const idOf=e=>{let i=ids.get(e);if(!i){i=++A.n;ids.set(e,i);els.set(i,e)}return A.base+i},clean=t=>(t||'').replace(/\s+/g,' ').trim(),cut=(t,n)=>t.length>n?t.slice(0,n)+'…':t;
    const kids=e=>{if(e.shadowRoot){watch(e.shadowRoot);return e.shadowRoot.childNodes}if(e.tagName=='SLOT'){const a=e.assignedNodes({flatten:true});if(a.length)return a}return e.childNodes};
    const up=e=>e.assignedSlot||e.parentElement||e.getRootNode?.()?.host||null,within=(a,b)=>{for(;b;b=up(b))if(a===b)return true;return false};
    const at=(x,y)=>{let h=document.elementFromPoint(x,y);while(h?.shadowRoot){const i=h.shadowRoot.elementFromPoint(x,y);if(!i||i===h)break;h=i}return h};
    const ROLES=/^(button|link|tab|menuitem|menuitemradio|menuitemcheckbox|checkbox|radio|switch|option|combobox|textbox|slider|searchbox|treeitem)$/;
    const shown=(e,s)=>s.display!='none'&&s.visibility!='hidden'&&+s.opacity!=0;
    function text(e,d=0){if(e.nodeType==3)return e.data;if(e.nodeType!=1||d>8||/^(SCRIPT|STYLE)$/.test(e.tagName)||!shown(e,getComputedStyle(e)))return'';let t='';for(const c of kids(e))t+=' '+text(c,d+1);return t}
    function role(e,s){const t=e.tagName,r=e.getAttribute('role');if(r&&ROLES.test(r))return r;if(t=='A'&&e.hasAttribute('href'))return'link';if(t=='BUTTON'||t=='SUMMARY')return'button';
      if(t=='INPUT')return e.type=='hidden'?null:/^(checkbox|radio)$/.test(e.type)?e.type:/^(submit|button|reset|image)$/.test(e.type)?'button':'field';if(t=='SELECT')return'select';if(t=='TEXTAREA'||e.isContentEditable&&!e.parentElement?.isContentEditable)return'field';
      if(s.cursor=='pointer'&&t!='LABEL'&&t!='BODY'&&t!='HTML'&&t!='SLOT'){const p=up(e),over=p&&getComputedStyle(p).cursor=='pointer';if(!over||e.onclick||e.hasAttribute('onclick')||(!clean(e.innerText)&&e.querySelector?.('svg,img')&&clean(p.innerText)&&!p.closest('a[href],button,summary')))return t=='TR'?'row':'clickable'}return null}
    const label=e=>clean(e.labels?.[0]?.innerText);
    const name=e=>clean(e.getAttribute('aria-label'))||clean((e.getAttribute('aria-labelledby')||'').split(' ').map(i=>i&&e.getRootNode().getElementById?.(i)?.innerText).join(' '))||(/^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName)?(/^(submit|button|reset)$/.test(e.type)?e.value||(e.type=='submit'?'Submit':''):e.placeholder?'e.g. '+e.placeholder:''):dotted(e)?'':clean(e.innerText)||clean(text(e)))||clean(e.title)||clean(e.alt)||clean(e.querySelector?.('img[alt],svg title')?.alt||e.querySelector?.('svg title')?.textContent);
    const nameOf=e=>/^(checkbox|radio)$/.test(e.type)?clean(e.getAttribute('aria-label'))||label(e):name(e),called=(e,n)=>[n,label(e),e.name,e.id].join(' ');
    const isCard=e=>(/^(INPUT|TEXTAREA)$/.test(e.tagName)||e.isContentEditable)&&(/^cc-/.test(e.autocomplete||'')||/card.?(number|no\b)|\bcvv|\bcvc|security.?code|\biban\b|routing.?number|account.?number|kartennummer|prüfziffer|num[eé]ro de carte|cryptogramme|n[uú]mero de (la )?tarjeta|n[uú]mero do cart|numero (della )?carta|kaartnummer|kortnummer|kontonummer|numer karty|číslo karty|kart numaras|номер карт|رقم البطاقة|מספר כרטיס|カード番号|卡号|卡號|카드 ?번호/i.test(called(e,nameOf(e))));
    // Dots instead of letters, without being a field for a password.
    const dotted=e=>{const s=getComputedStyle(e);return(s.webkitTextSecurity||'none')!='none'||/text-security/i.test(s.fontFamily)};
    // A field that keeps to itself what is in it, whichever way.
    const hides=e=>e.type=='password'||(e.isContentEditable||e.tagName=='TEXTAREA'||e.tagName=='INPUT'&&!/^(button|submit|reset|image|checkbox|radio|file|range|color|hidden)$/.test(e.type))&&dotted(e);
    function describe(e,r,label){let o=`[${idOf(e)} ${r}`;if(label)o+=` "${cut(label,90)}"`;if(r=='field'||r=='textbox'){const v=e.value??e.innerText??'';o+=` = "${e.type=='password'||dotted(e)||e.tagName=='INPUT'&&isCard(e)?((e.value??v.trim())?'•••':''):cut(v,300)}"`+(e.type=='date'?' (yyyy-mm-dd)':e.type=='password'||dotted(e)?' (password)':e.type=='file'?' (file)':'')}
      if(r=='select')o+=` = "${clean(e.selectedOptions[0]?.text)}" options: ${cut([...e.options].map(x=>clean(x.text)).join(', '),700)}`;if(/^(checkbox|radio)$/.test(e.type))o+=e.checked?' (on)':' (off)';
      for(const a of['checked','selected','expanded','pressed','current']){const v=e.getAttribute('aria-'+a);if(v&&v!='false')o+=` (${a}${v=='true'?'':': '+v})`}if(e.disabled||e.getAttribute('aria-disabled')=='true')o+=' (disabled)';
      if(!label&&!/field|select|checkbox|radio|row/.test(r)){const b=e.getBoundingClientRect();o+=` (no label${e.className&&typeof e.className=='string'?', class "'+cut(e.className,40)+'"':''}, at ${Math.round(b.x+b.width/2)},${Math.round(b.y+b.height/2)})`}return o+']'}
    A.rests=()=>seen.disconnect();
    // Of Google's page of web results only the search and the results: around them stand the name of whoever is signed in, where they are, and in the field what they have looked for before.
    const results=()=>{if(location.hostname!='www.google.com'||location.pathname!='/search'||new URLSearchParams(location.search).get('udm')!='14')return null;
      const all=[...document.querySelectorAll('textarea[name=q],input[name=q]:not([type=hidden]),#topstuff,#search,#botstuff')];return all.filter(e=>!all.some(x=>x!==e&&x.contains(e)))};
    // In front of the user, things move by themselves, and not by us.
    A.view=(base,all)=>{A.base=base||0;if(!A.live)for(const a of document.getAnimations?.()||[])try{a.finish()}catch{try{a.cancel()}catch{}}
      const lines=[],items=[];let buf='',above=0,below=0;const flush=()=>{const t=clean(buf).replace(/^\| ?|\|$/g,'').trim();if(t)lines.push(t);buf=''},M=all?Infinity:innerHeight*.6;
      const walk=e=>{if(e.nodeType==3){buf+=e.data;return}if(e.nodeType!=1||/^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|HEAD)$/.test(e.tagName))return;const s=getComputedStyle(e);if(!shown(e,s))return;const b=e.getBoundingClientRect();
        if(!all&&b.height&&s.position!='fixed'){if(b.bottom<-M){above++;return}if(b.top>innerHeight+M){below++;return}}if(e.tagName.toLowerCase()=='svg')return;
        if(/^I?FRAME$/.test(e.tagName)){const t=frameOf(e);if(t&&b.width>30&&b.height>20){flush();lines.push(`⟦frame ${t} ${Math.round(b.x)} ${Math.round(b.y)}⟧`)}return}
        const cell=/^(TD|TH)$/.test(e.tagName),block=!cell&&!/^(inline|contents)/.test(s.display);if(block)flush();if(cell)buf+=' | ';if(/^H[1-6]$/.test(e.tagName))buf+='# ';
        const r=role(e,s),sub=kids(e);if(r){const inner=[...e.children].some(c=>[c,...c.querySelectorAll('*')].some(x=>role(x,getComputedStyle(x))));const label=inner||r=='row'?'':name(e);items.push([idOf(e),b.x,b.y,b.width,b.height,label||inner||r=='row'?1:0]);
          if(inner||r=='row'){buf+=` [${idOf(e)} ${r}] `;for(const c of sub)walk(c)}else buf+=' '+describe(e,r,label)+' '}else for(const c of sub)walk(c);if(block)flush()};
      if(document.body)for(const e of results()||[document.body])walk(e);flush();if(above)lines.unshift('(more above: scroll up)');if(below)lines.push('(more below: scroll down)');return{lines:all?lines:lines.map(l=>cut(l,1200)).slice(0,400),items}};
    // A list may count its pages in the address. With another address and less in it, it is another page.
    A.end=()=>{const t=A.scroller;if(!t?.isConnected)return null;const h=t.scrollHeight;if(A.at!==location.href&&h<A.tall)return null;A.at=location.href;A.tall=h;t.scrollTo({top:h,behavior:'instant'});return h};
    // Every line with this text, also out of view, with its neighbours while there are few. What we write around a control ourselves doesn't count.
    const OURS=/\[\d+ (?:button|link|tab|menuitem|menuitemradio|menuitemcheckbox|checkbox|radio|switch|option|combobox|textbox|slider|searchbox|treeitem|field|select|clickable|row)(?=[ \]])|" options: |(?: \((?:(?:on|off|disabled|password|file|yyyy-mm-dd|checked|selected|expanded|pressed|current)(?:: [a-zA-Z]+)?|no label(?:, class "[^"]*")?, at -?\d+,-?\d+)\))+\]/g;
    A.find=(base,text)=>{const q=clean(text).toLowerCase();if(!q)return{count:0,lines:[]};const all=A.view(base,true).lines.filter(l=>!l.startsWith('⟦frame ')),hits=[];let count=0;all.forEach((l,i)=>{const n=l.replace(OURS,' ').toLowerCase().split(q).length-1;if(n){hits.push(i);count+=n}});
      const out=[],near=hits.length<=12?1:0;let last=-1;for(const h of hits.slice(0,60))for(let i=Math.max(last+1,h-near);i<=Math.min(all.length-1,h+near);i++){if(last>=0&&i>last+1&&near)out.push('…');const l=all[i],f=l.replace(OURS,m=>' '.repeat(m.length)).toLowerCase().indexOf(q),k=Math.max(0,(f<0?l.toLowerCase().indexOf(q):f)-200);out.push(l.length<=500?l:(k?'…':'')+l.slice(k,k+500)+(k+500<l.length?'…':''));last=i}
      if(hits.length>60)out.push(`(${hits.length-60} more lines with it)`);return{count,lines:out}};
    // Google sends a page with nothing on it first, which finds out what browser this is and then loads the real one.
    A.blank=()=>!!results()&&!document.querySelector('#search,#topstuff,#botstuff')&&performance.now()<5000;
    A.styled=()=>[...document.querySelectorAll('link[rel~=stylesheet]')].every(l=>l.sheet||l.disabled||!matchMedia(l.media||'all').matches);
    A.inside=a=>{const e=a.x!=null?at(a.x,a.y):active(),t=frameOf(e);if(!t)return null;const b=e.getBoundingClientRect();return`${t} ${Math.round(b.x+e.clientLeft)} ${Math.round(b.y+e.clientTop)}`};
    A.same=a=>{const e=els.get(a.id-A.base),h=at(a.x,a.y);return!!e&&!!h&&within(e,h)};
    const target=a=>a.id!=null?els.get(a.id-A.base):a.x!=null?at(a.x,a.y):active();
    const box=e=>{for(let p=e;p;p=up(p))if(p.matches?.('dialog,[role=dialog],[role=alertdialog]'))return true;return false};
    A.mark=()=>{const old=A.old=new WeakSet(),go=r=>{for(const e of r.querySelectorAll('*')){if(e.checkVisibility?.({opacityProperty:true,visibilityProperty:true,checkOpacity:true,checkVisibilityCSS:true})??true)old.add(e);if(e.shadowRoot)go(e.shadowRoot)}};go(document);return clean(document.body?.innerText).slice(0,200000)};
    const control=a=>{const e=target(a);if(e&&e!==document.body&&/click/.test(a.kind))for(let p=e,n=0;p&&n<6;p=up(p),n++)if(role(p,getComputedStyle(p))||p.tagName=='LABEL')return p;return e};
    // All that tells one box from another that looks the same: its text, whether some of that is outside of buttons and links, and what its links, pictures and fields hold.
    const ROW='tr,li,article,[role=row],[role=listitem],[role=article],[role=option],[role=treeitem]',DIALOG='dialog,[role=dialog],[role=alertdialog]';
    const told=p=>{let t='',x='',bare=false,count=0;const go=(e,d,c)=>{if(d>60||t.length>6000||++count>4000)return;if(e.nodeType==3){t+=e.data+' ';if(!c&&/[\p{L}\p{N}]/u.test(e.data))bare=true;return}
      if(e.nodeType!=1||/^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE)$/.test(e.tagName))return;const s=getComputedStyle(e);if(!shown(e,s))return;const r=role(e,s);if(r&&!/^(row|clickable)$/.test(r))c=true;
      if(e.tagName=='IMG'){x+=' '+(e.alt||'')+' '+(e.getAttribute('src')||'').slice(0,300);if(!c)bare=true}else if(e.tagName=='A')x+=' '+(e.getAttribute('href')||'').slice(0,300);
      else if(/^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName)&&e.type!='password'){const isBox=/^(checkbox|radio)$/.test(e.type),v=isBox?(e.checked?'on':'off'):String(e.value).slice(0,300);x+=' '+v;if(v&&!isBox&&!/^(button|submit|reset|image)$/.test(e.type))bare=true}
      for(const k of kids(e))go(k,d+1,c)};go(p,0,false);
      // Time goes by while the user reads the question.
      const text=clean(t).replace(/\b(\d+|a few|an?|one) ?(s|secs?|seconds?|m|mins?|minutes?|moment) ago\b|\bjust now\b/gi,'now'),more=clean(x);
      return{text,more,bare,whole:t.length<=6000&&count<=4000,all:cut(text,5000)+(more?' | '+more:'')}};
    // The row or box a control belongs to. In a dialog that is the dialog. Elsewhere it is the smallest one that says more than its buttons do, and then as much as belongs to this control alone.
    A.row=a=>{const e=control(a);if(!e||e===document.body)return'';for(let p=e,n=0;p&&n<40;p=up(p),n++)if(p.matches?.(DIALOG)){const s=told(p);if(s.whole&&s.text.length<=1500)return s.all;break}
      const own=told(e);if(e.matches(ROW)&&/^(row|clickable|option|treeitem)?$/.test(role(e,getComputedStyle(e))||''))return own.all;const same=x=>x.tagName==e.tagName&&x.type==e.type&&x.value==e.value&&x.title==e.title&&x.innerHTML==e.innerHTML&&['class','aria-label'].every(n=>x.getAttribute(n)==e.getAttribute(n));
      const twins=[...e.getRootNode().querySelectorAll(e.tagName.toLowerCase())].filter(x=>x!==e&&same(x)&&(x.checkVisibility?.()??true)),most=twins.length?1500:200;let best='',isKnown=false;
      for(let p=up(e),n=0;p&&n<14;p=up(p),n++){if(best&&p===document.body)break;const s=told(p);if(best&&!s.whole)break;if(twins.some(x=>within(p,x))){best||=s.all;if(best)break;continue}
        if(s.text.length<=own.text.length+1&&s.more.length<=own.more.length+1)continue;const isRow=p.matches?.(ROW);if(best&&s.text.length>(isRow||!isKnown&&(twins.length||s.bare&&p.matches?.('form,[role=form]'))?3000:isKnown?most:600))break;best=s.all;isKnown||=s.bare;if(isRow)break}
      return best};
    const around=e=>{let t='';for(let p=e,n=0;p&&n<14;p=up(p),n++){const s=clean(p.innerText);if(s.length>3000)break;if(s)t=s;if(p.matches?.('dialog,[role=dialog],[role=alertdialog]')||/cookie|already exists|overwrit/i.test(s))break}return cut(t,3000)};
    A.about=a=>{let e=control(a);if(!e||e===document.body)return null;const click=/click/.test(a.kind);
      if(e.tagName=='LABEL'&&/^(checkbox|radio)$/.test(e.control?.type))e=e.control;
      const n=nameOf(e),words=called(e,n),f=e.form,b=f&&(f.querySelector('button:not([type]),button[type=submit],input[type=submit],input[type=image]')||[...f.elements].find(x=>x.type=='submit'));
      const unnamed=n||typeof e.className!='string'?n:(/(trash|delete|remove|send|share)/i.exec(e.className+' '+(e.querySelector?.('[class],[href]')?.getAttribute('class')||''))||[''])[0];
      return{role:role(e,getComputedStyle(e))||e.tagName.toLowerCase(),name:cut(unnamed||(click?clean(text(e)):''),200),secret:hides(e)||!!f&&a.kind=='key'&&[...f.elements].some(hides),
        card:isCard(e),message:(e.tagName=='TEXTAREA'||e.isContentEditable)&&/message|comment|reply|post|chat|write|tweet|happening|e?mail|nachricht|kommentar|antwort|mensaje|comentario|respuesta|mensagem|comentário|messaggio|commento|risposta|bericht|reactie|besked|svar|meddelande|melding|viesti|komment|wiadomo|zpráv|správ|mesaj|yorum|üzenet|μήνυμα|σχόλι|сообщени|комментар|повідомлен|коментар|ответ|pesan|komentar|tin nhắn|bình luận|رسالة|تعليق|הודעה|תגובה|संदेश|टिप्पणी|ข้อความ|メッセージ|コメント|返信|消息|评论|評論|留言|訊息|메시지|댓글/i.test(words),submits:b?name(b)||'Submit':null,around:around(e),dialog:box(e),old:!!A.old?.has(e),language:(e.closest?.('[lang]')||document.documentElement).lang||''}};
    const fire=(e,C,t,o={})=>e.dispatchEvent(new C(t,{bubbles:true,cancelable:true,composed:true,view:window,...o}));
    // As a mouse does it: the keyboard goes to the nearest one around it that takes it, and otherwise leaves the field it was in.
    const enter=e=>{const was=active();for(let p=e;p;p=up(p)){if(p===was||p.shadowRoot&&within(p,was))return;p.focus?.({preventScroll:true});if(active()!==was)return sync()}if(was&&was!==document.body)was.blur?.();sync()};
    const next=back=>{const all=[],go=r=>{for(const e of r.querySelectorAll('*')){if(e.tabIndex>=0&&!e.disabled&&(e.checkVisibility?.({visibilityProperty:true})??true))all.push(e);if(e.shadowRoot)go(e.shadowRoot)}};go(document);const i=all.indexOf(active()),e=i<0&&back?all.at(-1):all[i+(back?-1:1)];if(e)e.focus();else active()?.blur?.();sync()};
    // What presses, writes or sends comes in a second call (A.rest, A.finish). Before it the page hears that a field is left or entered, and if it asks
    // something then, or the user stops, the second call never comes. In one call the script would go on by itself as soon as the question is gone.
    const MORE='⟦more⟧',RENAMED='⟦renamed⟧',GONE='it went away while this was being done. Look at what has happened before you do it again';
    A.finish=page=>{if(page!=null&&page!=A.page||!A.rest)return'the page was loaded anew just now, so this was not finished';const r=A.rest;A.rest=null;const w=r();return w??(A.rest?MORE:null)};
    // Before the user is asked about a step: what comes from leaving a field has then happened, and what they agree to is what will be there.
    A.leave=a=>{const f=active(),e=target(a);if(!f||f===document.body||e&&(within(f,e)||within(e,f)))return false;f.blur?.();sync();if(e&&(!e.isConnected||!(e.checkVisibility?.()??true))){f.focus?.();sync()}return true};
    // `says` is what is to be pressed. Leaving a field can put something else in its place, such as in a table that sorts itself. What it says of itself
    // when the mouse comes, such as a hint or a menu that opens in it, doesn't count. `exact` is for a yes, which is about this and nothing else.
    const words=t=>t.split(/\s+/).filter(Boolean),CHANGED='what it says changed when the field before it was left, so nothing was pressed. Look again';
    function press(e,x,y,then,says,exact){const was=exact&&says?words(says()):[],o={clientX:x,clientY:y,button:0};fire(e,PointerEvent,'pointerover',o);fire(e,MouseEvent,'mouseover',o);fire(e,MouseEvent,'mousemove',o);fire(e,PointerEvent,'pointerdown',o);
      const f=active(),n=blurs,go=fire(e,MouseEvent,'mousedown',o),before=says?.(),has=new Set(words(before||''));if(!was.every(w=>has.has(w)))return CHANGED;if(go)enter(e);const left=says&&(blurs>n||f&&f!==document.body&&f!==active());let told=null;/* a field can take the keyboard straight back */
      A.rest=()=>{if(!e.isConnected)return GONE;const now=says&&(left||exact)?says():before;if(now!==before){if(exact)return CHANGED+', and ask again if it is still the right one';if(!(' '+now+' ').includes(' '+before+' '))return CHANGED;if(told===null){told=now;A.rest=go2;return RENAMED}if(now!==told)return CHANGED}
        fire(e,PointerEvent,'pointerup',o);fire(e,MouseEvent,'mouseup',o);e.click?e.click():fire(e,MouseEvent,'click',o);sync();A.rest=then||null;return null};const go2=A.rest;return null}
    // Whether what is typed now ends up in it. Something that takes no keyboard leaves it where it was, such as in a password field.
    const holds=e=>{const n=active();return!!n&&(within(e,n)||n.isContentEditable&&within(n,e))};
    // Something that a page keeps closed even to its own scripts, such as some cookie notices. Nobody can press Close in there, so it is worked around like with the
    // keyboard. It shows by having no size of its own where something of it is.
    const sealed=h=>{const b=h.getBoundingClientRect();return!h.shadowRoot&&/^(div|span|section|aside|.*-.*)$/i.test(h.tagName)&&(!b.width||!b.height)};
    A.act=a=>{A.rest=null;const w=act(a);if(w!=null)A.rest=null;return w??(A.rest?MORE:null)};
    const act=a=>{if(a.page!=null&&a.page!=A.page)return'the page was loaded anew just now, so nothing was done';let e=null;if(a.id!=null){e=els.get(a.id-A.base);if(!e||!e.isConnected)return`[${a.id}] is no longer on the page`}
      switch(a.kind){
      case'double_click':case'click':{const dbl=a.kind[0]=='d',click=(e,x,y)=>{const c=control(a)||e,own=c.isContentEditable||c.tagName=='TEXTAREA'||c.tagName=='INPUT'&&!/^(button|submit|reset|image|checkbox|radio)$/.test(c.type);
          // `guarded`: the user has agreed to this row. The second press of two is a part of its own too, and doesn't come when the first brings up a question.
          const first=name(c),second=()=>press(e,x,y,()=>{if(e.isConnected)fire(e,MouseEvent,'dblclick',{clientX:x,clientY:y,detail:2});return null});return press(e,x,y,dbl?()=>{if(!e.isConnected)return GONE;if(!own&&name(c)!==first){A.rest=second;return RENAMED}return second()}:null,own?null:()=>name(c)+(a.guarded?'\n'+A.row({id:idOf(c)}):''),!!a.guarded)};if(a.id==null&&a.x!=null){const h=at(a.x,a.y);if(!h)return'nothing is at that point';let t=h;while(t.tagName&&t.ownerSVGElement)t=t.ownerSVGElement;if(t.tagName.toLowerCase()=='svg')t=up(t);return click(t,a.x,a.y)}
        if(!e)return'click needs an id, or x and y';if(e.disabled)return`[${a.id}] is disabled`;if(e.tagName=='SELECT')return`use set with [${a.id}] and one of its options`;if(e.type=='file')return'choosing files is not possible here';if(e.type=='color')return`use set with [${a.id}] and a color such as #ff0000`;
        let b=e.getBoundingClientRect();if(b.top<0||b.bottom>innerHeight){e.scrollIntoView({block:'center',behavior:'instant'});b=e.getBoundingClientRect()}
        const x=b.x+b.width/2,y=b.y+Math.min(b.height/2,300),h=at(x,y);if(h&&!within(e,h)&&!within(h,e)&&h.closest('label')?.control!=e){const inline=[...e.getClientRects()].some(q=>within(e,at(q.x+q.width/2,q.y+q.height/2)))||sealed(h);if(!inline)return`[${a.id}] is covered by something else: "${cut(clean(h.innerText)||h.tagName.toLowerCase(),60)}"`}return click(e,x,y)}
      case'set':{if(!e)return'set needs an id';if(e.disabled)return`[${a.id}] is disabled`;if(e.type=='file')return'choosing files is not possible here';const t=a.text??'';if(e.tagName=='SELECT'){const L=[...e.options],w=t.toLowerCase(),o=L.find(o=>clean(o.text).toLowerCase()==w)||L.find(o=>clean(o.text).toLowerCase().startsWith(w));if(!o)return`no option "${t}"`;e.value=o.value;e.selectedIndex=o.index;fire(e,Event,'input');fire(e,Event,'change');return null}
        if(/^(checkbox|radio)$/.test(e.type)){const on=/^(on|true|yes|1|checked)$/i.test(t);if(e.checked!=on)e.click();return e.checked==on?null:`[${a.id}] did not change`}
        e.focus();sync();A.rest=()=>{if(!e.isConnected)return GONE;const w=A.about({kind:'set',id:a.id});if(w?.secret||w?.card)return'NOT DONE: this has become a field for a password or for card details, and those are off limits';
        if(e.isContentEditable){if(!holds(e))return`[${a.id}] passes the keyboard on to something else, so nothing was written`;const k=A.about({kind:'type'});if(k?.secret||k?.card)return'NOT DONE: a field for a password or for card details has the keyboard, and those are off limits';document.execCommand('selectAll');document.execCommand('insertText',false,t);return null}if(!('value'in e)||e.tagName=='BUTTON')return`[${a.id}] is not a field; click it instead`;Object.getOwnPropertyDescriptor(e.tagName=='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,t);fire(e,InputEvent,'input',{data:t,inputType:'insertText'});fire(e,Event,'change');return e.value==t||e.tagName=='INPUT'&&e.value==t.replace(/[\r\n]+$/,'')?null:e.type=='date'?`[${a.id}] needs the date as yyyy-mm-dd`:`[${a.id}] now shows "${e.value}"`};return null}
      case'type':{if(e){e.focus?.();sync()}A.rest=()=>{if(e){if(!holds(e))return`[${a.id}] can't be typed into, so nothing was typed. Click the field and use its id`}const w=A.about({kind:'type'});if(e&&active()!==e&&w?.message&&/\n/.test(a.text||''))return'NOT DONE: the keyboard has moved on to a field where Return may send. Use the id of that field';if(w?.secret||w?.card)return'NOT DONE: a field for a password or for card details has the keyboard, and those are off limits';if(/^(date|time|month|week|datetime-local|range|color|checkbox|radio)$/.test(active()?.type))return'this field can not be typed into; use set with its id';document.execCommand('insertText',false,a.text??'');return null};return null}
      case'key':{const back=/^shift ?\+ ?tab$/i.test(a.text||''),k=back?'Tab':{return:'Enter',enter:'Enter',esc:'Escape',escape:'Escape',tab:'Tab',space:' ',up:'ArrowUp',down:'ArrowDown',left:'ArrowLeft',right:'ArrowRight',backspace:'Backspace',delete:'Backspace',home:'Home',end:'End',pageup:'PageUp',pagedown:'PageDown'}[(a.text||'').toLowerCase()]||a.text,code={Enter:13,Escape:27,Tab:9,' ':32,ArrowUp:38,ArrowDown:40,ArrowLeft:37,ArrowRight:39,Backspace:8}[k]||0,t=e||active()||document.body,o={key:k,code:k==' '?'Space':k,keyCode:code,which:code,shiftKey:back};
        const go=fire(t,KeyboardEvent,'keydown',o);if(k=='Enter')fire(t,KeyboardEvent,'keypress',o);fire(t,KeyboardEvent,'keyup',o);if(!go||!/^(Tab|Backspace|Enter| )$/.test(k))return null;A.rest=()=>{if(!t.isConnected)return null;/* the page has acted on the key */if(k=='Tab')next(back);else if(k=='Backspace'){if(e){e.focus?.();if(!holds(e))return`[${a.id}] can't be typed into, so nothing was deleted`}document.execCommand('delete')}else if(k=='Enter'){if(/^(BUTTON|A|SUMMARY)$/.test(t.tagName))t.click();else if(t.form&&t.tagName!='TEXTAREA')t.form.requestSubmit()}else if(k==' '&&/^(BUTTON|SUMMARY)$/.test(t.tagName))t.click();return null};return null}
      case'scroll':{let t=e;while(t&&t.scrollHeight<=t.clientHeight+4)t=up(t);if(/end|bottom/i.test(a.text||'')){A.scroller=t||document.scrollingElement;A.at=location.href;A.tall=0;A.end();return null}(t||document.scrollingElement).scrollBy({top:(/up/i.test(a.text||'')?-1:1)*(t?t.clientHeight:innerHeight)*.85,behavior:'instant'});return null}
      }return`unknown action "${a.kind}"`}})();
    """#
}
