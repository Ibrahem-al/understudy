import AgentCore
import AppKit

/// Talks to the user's Safari through Apple events, in a process of its own: a page that hangs then can't freeze the app, and Stop ends what it does at once.
/// The two talk over an unnamed connection, and the helper works for nobody but the app that started it.
/// Needs two things from the user: macOS asks whether Understudy may control Safari, and for reading and clicking Safari must allow JavaScript from Apple Events.
@MainActor
final class SafariHelper: SafariBridge {
    /// The other half, and our end of the line to it.
    private final class Half {
        let process = Process(), line: FileHandle
        init(_ program: URL, _ arguments: [String], got: @escaping @MainActor (Half, Data) -> Void, ended: @escaping @MainActor (Half) -> Void) throws {
            var ends: [Int32] = [-1, -1]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw Failure("the connection to Safari can’t be made") }
            ends.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
            line = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true)
            let its = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
            (process.executableURL, process.arguments) = (program, arguments)
            (process.standardInput, process.standardOutput, process.standardError) = (its, its, FileHandle.nullDevice)
            signal(SIGPIPE, SIG_IGN)
            try process.run()
            try its.close()
            let out = line
            Thread.detachNewThread { [weak self] in
                var rest = Data()
                while case let d = out.availableData, !d.isEmpty {
                    rest += d
                    while let end = rest.firstIndex(of: 10) {
                        let line = Data(rest[rest.startIndex..<end])
                        rest = Data(rest[(end + 1)...])
                        DispatchQueue.main.async { MainActor.assumeIsolated { if let self { got(self, line) } } }
                    }
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { if let self { ended(self) } } }
            }
        }
        deinit { if process.isRunning { process.terminate() } }
    }
    private struct Request { let n: Int, line: Data, done: CheckedContinuation<[String: Any], Error> }
    private let program: URL, arguments: [String]
    private var half: Half?, last = 0
    /// Of all tasks, in the order they came. The other half does one after the other, so only the first one has been sent.
    private var requests: [Request] = []

    init(_ program: URL = Bundle.main.executableURL!, _ arguments: [String] = ["safari"]) { (self.program, self.arguments) = (program, arguments) }

    /// Starts the other half before it is needed. Safari hears nothing of it.
    func start() { Task { _ = try? await ask(["do": "ready"]) } }
    /// Everything ends. The next request starts it again.
    func stop() {
        let all = requests
        (requests, half) = ([], nil)
        all.forEach { $0.done.resume(throwing: Failure("the connection to Safari ended")) }
    }
    private func send() {
        while let r = requests.first {
            do {
                if half?.process.isRunning != true { half = try Half(program, arguments, got: { [weak self] in self?.got($0, $1) }, ended: { [weak self] in self?.ended($0) }) }
                return try half!.line.write(contentsOf: r.line)
            } catch {
                half = nil
                requests.removeFirst().done.resume(throwing: Failure("the connection to Safari ended"))
            }
        }
    }
    private func ended(_ h: Half) {
        guard h === half else { return }
        half = nil
        if !requests.isEmpty { requests.removeFirst().done.resume(throwing: Failure("the connection to Safari ended")) }
        send()
    }
    private func got(_ h: Half, _ line: Data) {
        guard h === half, let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let n = d["n"] as? Int, requests.first?.n == n else { return }
        let c = requests.removeFirst().done
        if let m = Self.missing(d) { c.resume(throwing: m) } else if let e = d["error"] as? String { c.resume(throwing: Failure(e)) } else { c.resume(returning: d) }
        send()
    }
    /// The task that asked was stopped. What hasn't reached Safari yet, such as while macOS still asks the user, must not happen after that, so the other half ends with it.
    /// What other tasks have asked for goes to a new one.
    private func drop(_ n: Int) {
        guard let i = requests.firstIndex(where: { $0.n == n }) else { return }
        if i == 0 { half = nil }
        requests.remove(at: i).done.resume(throwing: CancellationError())
        if i == 0 { send() }
    }

    func ask(_ d: [String: Any]) async throws -> [String: Any] {
        try Task.checkCancellation()
        last += 1
        let n = last, line = try JSONSerialization.data(withJSONObject: d.merging(["n": n]) { $1 }) + [10]
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                requests.append(.init(n: n, line: line, done: c))
                if requests.count == 1 { send() }
            }
        } onCancel: { Task { @MainActor in self.drop(n) } }
    }

    private static func missing(_ d: [String: Any]) -> Error? { (d["missing"] as? String).flatMap(Switch.init).map { Missing($0) } }
    private func place(_ d: [String: Any]) throws -> SafariTab {
        guard let w = d["window"] as? Int, let i = d["index"] as? Int else { throw Failure("Safari didn’t open the page") }
        return .init(window: w, index: i)
    }
    func open(_ url: URL, alone: Bool) async throws -> SafariTab {
        // Never into a private window. With only those open, a new one.
        let w = alone ? 0 : try await tabs().first { !$0.isPrivate }?.tab.window ?? 0
        // As Safari writes it, to know it again.
        return try await place(ask(["do": "open", "url": Self.written(url), "window": w]))
    }
    func open(_ url: URL, in window: Int) async throws -> SafariTab { try await place(ask(["do": "open", "url": Self.written(url), "window": window])) }
    private static func written(_ url: URL) -> String { url.path().isEmpty && url.query() == nil && url.fragment() == nil ? url.absoluteString + "/" : url.absoluteString }
    func tabs() async throws -> [OpenTab] {
        (try await ask(["do": "tabs"])["windows"] as? [[String: Any]] ?? []).flatMap { w in
            let id = w["id"] as? Int ?? 0, shown = w["shown"] as? Int ?? 0, isPrivate = PrivateWindow.isOne(w["name"] as? String ?? "")
            return zip(w["addresses"] as? [String] ?? [], w["titles"] as? [String] ?? []).enumerated().map { i, t in OpenTab(tab: .init(window: id, index: i + 1), address: t.0, title: t.1, isShown: i + 1 == shown, isPrivate: isPrivate) }
        }
    }
    func at(_ tab: SafariTab) async throws -> (address: String, others: [String])? {
        var all = try await ask(["do": "at", "window": tab.window])["addresses"] as? [String] ?? []
        guard all.indices.contains(tab.index - 1) else { return nil }
        return (all.remove(at: tab.index - 1), all)
    }
    func go(_ url: URL, in tab: SafariTab, from: String) async throws { try await still(ask(["do": "go", "window": tab.window, "index": tab.index, "from": from, "url": url.absoluteString])) }
    func show(_ tab: SafariTab, from: String) async throws { try await still(ask(["do": "show", "window": tab.window, "index": tab.index, "from": from])) }
    private func still(_ d: [String: Any]) throws { guard d["ok"] as? Bool == true else { throw Failure("the tab changed just now") } }
    func run(_ script: String, in tab: SafariTab) async throws -> String? { try await ask(["do": "run", "window": tab.window, "index": tab.index, "script": script])["result"] as? String }
    func close(_ tabs: [OpenTab]) async throws { _ = try await closing(tabs) }
    func closing(_ tabs: [OpenTab]) async throws -> [OpenTab] {
        // From the end, so that the others keep their places.
        var accepted: [OpenTab] = []
        for t in tabs.sorted(by: { $0.tab.index > $1.tab.index }) {
            if try await ask(["do": "close", "window": t.tab.window, "index": t.tab.index, "from": t.address])["ok"] as? Bool == true { accepted.append(t) }
        }
        return accepted
    }
    var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Safari" }
    /// Safari's own number for a window is the one macOS has for it. Its places and numbers can be read without a permission.
    func isSeen(_ window: Int) -> Bool {
        guard let p = NSWorkspace.shared.frontmostApplication, p.bundleIdentifier == "com.apple.Safari" else { return false }
        func list(_ o: CGWindowListOption) -> [Int] {
            (CGWindowListCopyWindowInfo([o, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
                guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == p.processIdentifier, (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), b.width >= 400, b.height >= 250 else { return nil }
                return (w[kCGWindowNumber as String] as? NSNumber)?.intValue
            }
        }
        // Should a later Safari count in another way, being in front has to be enough.
        return list(.optionOnScreenOnly).first == window || !list(.optionAll).contains(window)
    }
    func isNear(_ window: Int) -> Bool {
        // In full screen a new window comes on another Space as well.
        if isSeen(window) || NSApp.currentSystemPresentationOptions.contains(.fullScreen) { return true }
        return (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).contains { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == window }
    }
    var sincePressed: Double { Hand.pressed() }

    // MARK: The other side, in its own process

    /// Nothing but `showtab` brings Safari to the front. Before the page is there, macOS would go to whatever window of Safari's was used last, such as an old one in
    /// full screen, and the new page would open on another Space, unseen.
    static let source = """
    on isthere()
      return application "Safari" is running
    end isthere
    on addressof(t)
      tell application "Safari"
        set a to URL of t
      end tell
      if a is missing value then return ""
      return a as text
    end addressof
    on isstill(t, was)
      considering case
        return (my addressof(t)) is was
      end considering
    end isstill
    on newwindow(u)
      if application "Safari" is not running then
        -- It brings its windows of last time back, and those must not be taken for the new one.
        launch application "Safari"
        set many to -1
        repeat with pass from 1 to 30
          delay 0.1
          tell application "Safari" to set now to count of windows
          if now is many and pass > 4 then exit repeat
          set many to now
        end repeat
      end if
      tell application "Safari"
        set was to id of every window
        make new document with properties {URL:u}
        repeat with pass from 1 to 60
          set fresh to {}
          repeat with n in (get id of every window)
            if was does not contain (contents of n) then set end of fresh to contents of n
          end repeat
          repeat with n in fresh
            try
              set t to current tab of window id (contents of n)
              if my isstill(t, u) or (pass > 15 and (count of fresh) is 1) then return {contents of n, index of t}
            end try
          end repeat
          delay 0.05
        end repeat
      end tell
      return {0, 0}
    end newwindow
    on opentab(u, i)
      if i is 0 then return my newwindow(u)
      tell application "Safari"
        set t to make new tab at end of tabs of window id i with properties {URL:u}
        return {i, index of t}
      end tell
    end opentab
    on listtabs()
      set found to {}
      tell application "Safari"
        repeat with n in (get id of every window)
          try
            set w to contents of n
            if (count of tabs of window id w) > 0 then set end of found to {w, name of window id w, index of current tab of window id w, URL of every tab of window id w, name of every tab of window id w}
          end try
        end repeat
      end tell
      return found
    end listtabs
    on tabsin(w)
      tell application "Safari"
        if not (exists window id w) then return {}
        return URL of every tab of window id w
      end tell
    end tabsin
    on gotab(w, i, was, u)
      tell application "Safari"
        set t to tab i of window id w
        if not my isstill(t, was) then return false
        set URL of t to u
      end tell
      return true
    end gotab
    on showtab(w, i, was)
      tell application "Safari"
        set t to tab i of window id w
        if not my isstill(t, was) then return false
        if miniaturized of window id w then set miniaturized of window id w to false
        set current tab of window id w to t
        set index of window id w to 1
        activate
      end tell
      return true
    end showtab
    on closetab(w, i, was)
      tell application "Safari"
        if not (exists window id w) then return false
        if i > (count of tabs of window id w) then return false
        set t to tab i of window id w
        if not my isstill(t, was) then return false
        ignoring application responses
          close t
        end ignoring
      end tell
      return true
    end closetab
    on runscript(w, i, s)
      try
        with timeout of 10 seconds
          tell application "Safari" to set r to do JavaScript s in tab i of window id w
        end timeout
        if r is missing value then return ""
        return r as text
      on error m number n
        if n is -2763 or n is -2753 then return ""
        error m number n
      end try
    end runscript
    """

    static func serve() {
        let script = NSAppleScript(source: source)!
        func call(_ name: String, _ args: [NSAppleEventDescriptor] = []) throws -> NSAppleEventDescriptor {
            func code(_ s: String) -> FourCharCode { s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
            let e = NSAppleEventDescriptor(eventClass: code("ascr"), eventID: code("psbr"), targetDescriptor: .null(), returnID: -1, transactionID: 0), list = NSAppleEventDescriptor.list()
            for a in args { list.insert(a, at: list.numberOfItems + 1) }
            e.setDescriptor(NSAppleEventDescriptor(string: name), forKeyword: code("snam"))
            e.setParam(list, forKeyword: code("----"))
            var error: NSDictionary?
            let r = script.executeAppleEvent(e, error: &error)
            if let error { throw problem(error[NSAppleScript.errorNumber] as? Int ?? 0, error[NSAppleScript.errorMessage] as? String ?? "", in: name) }
            return r
        }
        func int(_ d: NSAppleEventDescriptor?) -> Int { Int(d?.int32Value ?? 0) }
        func text(_ s: Any?) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: s as? String ?? "") }
        func list(_ d: NSAppleEventDescriptor?) -> [String] { guard let d else { return [] }; return d.descriptorType == typeAEList ? (0..<d.numberOfItems).map { d.atIndex($0 + 1).flatMap { $0.descriptorType == typeType ? "" : $0.stringValue } ?? "" } : [d.stringValue ?? ""] }
        var isKnown = false
        while let line = readLine() {
            guard isKnown ? Peer.isStillStarter : Peer.isStarter(0) else { exit(1) }
            isKnown = true
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            var reply: [String: Any] = ["n": d["n"] ?? 0]
            let w = NSAppleEventDescriptor(int32: Int32(d["window"] as? Int ?? 0)), i = NSAppleEventDescriptor(int32: Int32(d["index"] as? Int ?? 0)), was = text(d["from"])
            do {
                let what = d["do"] as? String ?? ""
                // Asking a closed Safari would open it. Only a page that is to be shown may do that.
                let isThere = try what == "open" || call("isthere").booleanValue
                switch what {
                case "open":
                    let r = try call("opentab", [text(d["url"]), w])
                    if int(r.atIndex(1)) != 0 { (reply["window"], reply["index"]) = (int(r.atIndex(1)), int(r.atIndex(2))) }
                case "tabs" where isThere:
                    let r = try call("listtabs")
                    reply["windows"] = (0..<r.numberOfItems).compactMap { k -> [String: Any]? in r.atIndex(k + 1).map { ["id": int($0.atIndex(1)), "name": $0.atIndex(2)?.stringValue ?? "", "shown": int($0.atIndex(3)), "addresses": list($0.atIndex(4)), "titles": list($0.atIndex(5))] } }
                case "at" where isThere:
                    reply["addresses"] = try list(call("tabsin", [w]))
                case "go" where isThere: reply["ok"] = try call("gotab", [w, i, was, text(d["url"])]).booleanValue
                case "show" where isThere: reply["ok"] = try call("showtab", [w, i, was]).booleanValue
                case "close" where isThere: reply["ok"] = try call("closetab", [w, i, was]).booleanValue
                case "run" where isThere: reply["result"] = try call("runscript", [w, i, text(d["script"])]).stringValue ?? ""
                default: break
                }
            } catch let m as Missing { reply["missing"] = m.what.rawValue } catch { reply["error"] = "\(error)" }
            guard let out = try? JSONSerialization.data(withJSONObject: reply) else { continue }
            FileHandle.standardOutput.write(out + [10])
        }
    }
    /// What went wrong, from macOS's number for it. Safari has 8 for the switch in its own settings.
    static func problem(_ n: Int, _ s: String, in name: String) -> Error {
        if n == -1743 { return Missing(.automation) }
        if name == "runscript", n == 8 || s.contains("Apple Event") { return Missing(.javascript) }
        return Failure(n == -1712 ? "Safari took too long to answer" : "Safari didn’t do that (\(n))")
    }
}
