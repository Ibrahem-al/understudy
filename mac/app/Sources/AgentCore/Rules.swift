import AppKit

/// What may never be done, and what needs the user's yes first. These hold whatever the model says.
/// `Languages` has the risky words of other languages.
package enum Rules {
    package enum Kind: String, Equatable, Sendable { case pay, send, delete, account, replace, install, agree, release, other
        package var words: String {
            switch self {
            case .pay: "spends money"
            case .send: "sends or publishes something"
            case .delete: "deletes something"
            case .account: "changes an account or who has access"
            case .replace: "replaces a file that already exists"
            case .install: "installs something"
            case .agree: "accepts terms or an agreement"
            case .release: "merges or deploys something"
            case .other: "may be hard to undo"
            }
        }
    }
    package enum Verdict: Equatable { case fine, never(String), ask(Kind), unsure(Kind) }

    // MARK: Places

    private static let money = ["chase.com", "bankofamerica.com", "wellsfargo.com", "citi.com", "capitalone.com", "pnc.com", "truist.com", "td.com", "ally.com", "sofi.com", "navyfederal.org", "usaa.com", "americanexpress.com", "discover.com",
                                "schwab.com", "fidelity.com", "vanguard.com", "etrade.com", "robinhood.com", "webull.com", "coinbase.com", "binance.com", "binance.us", "kraken.com", "paypal.com", "venmo.com", "cash.app", "wise.com", "revolut.com", "zellepay.com",
                                "klarna.com", "affirm.com", "afterpay.com", "chime.com", "stripe.com", "pay.google.com", "wallet.google.com", "hsbc.com", "hsbc.co.uk", "barclays.co.uk", "santander.com", "santander.co.uk", "monzo.com", "n26.com", "creditkarma.com"]
    private static let secrets = ["1password.com", "lastpass.com", "bitwarden.com", "dashlane.com", "keepersecurity.com", "nordpass.com", "passwords.google.com", "myaccount.google.com", "appleid.apple.com", "account.apple.com", "iforgot.apple.com",
                                  "account.microsoft.com", "mysignins.microsoft.com", "account.live.com", "login.gov", "id.me"]
    private static let personal = ["mail.google.com", "gmail.com", "app.hey.com", "app.tuta.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com", "outlook.cloud.microsoft", "outlook.com", "hotmail.com", "mail.yahoo.com", "mail.proton.me", "mail.aol.com", "app.fastmail.com", "icloud.com",
                                   "web.whatsapp.com", "messages.google.com", "messenger.com", "web.telegram.org", "web.snapchat.com"]
    private static let chatting = ["slack.com", "discord.com", "teams.microsoft.com", "teams.live.com", "instagram.com", "facebook.com", "x.com", "twitter.com", "linkedin.com", "snapchat.com", "signal.org", "proton.me"]
    private static let openInfo = ["docs.stripe.com", "newsroom.paypal-corp.com", "exchange.adobe.com"]

    /// A page of those that somebody only passes through to sign in elsewhere, such as login.gov. That is up to the user, and nothing is read there.
    static func isSignInOnTheWay(_ u: URL) -> Bool {
        let h = u.host() ?? ""
        // The front page of login.gov is only called like a place to sign in.
        return u.scheme == "https" && !["login.gov", "www.login.gov"].contains(h) && (["secure.login.gov", "api.id.me"].contains(h) || secrets.contains { h == $0 || h.hasSuffix("." + $0) } && SignedOut.looksLikeSignIn(u, away: true))
    }

    /// Whether a login for this site also opens the user's mail or messages somewhere on it: "google.com" does, because of Gmail.
    package static func holdsMessages(_ site: String) -> Bool { !openInfo.contains(site) && has(site, mailHosts) || (personal + chatting + chatHosts).contains { $0 == site || $0.hasSuffix("." + site) || site.hasSuffix("." + $0) } }

    private static let mailHosts = #"(^|\.)((web)?mail\d*(-[a-z0-9]+)?|e-?mail|outlook|inbox|owa\d*|exchange|zimbra|roundcube|messages?|messaging|messenger|chat)\."#
    /// Where a site has the messages of whoever is signed in, when they are not on a host of their own.
    /// Often behind a language, a number or "my".
    private static let messagePaths = #"^/(([a-z]{2}([-_][a-z]{2,4})?|\d+|i|e|u/\d+|users?/[^/]+|index\.php|apps?|your|web|wc|m|my|me|users?|account|profile|dashboard|guest|hosting|hosts?|sellers?|buyers?|customers?|members?|marketplace|sales|portal)/){0,3}(messages?|messaging|messenger|inbox|chats?|direct[-_]?messages?|dms?|conversations?|team-chat|mailbox|postfach|nachrichten|(web)?mail|owa|roundcube|zimbra)(/|$)"#
    /// Has no messages, and its addresses are full of names other people chose, such as "/go-mail/mail".
    private static let noMessages = ["github.com", "gitlab.com"]
    private static let chatHosts = ["chat.google.com", "voice.google.com", "chat.reddit.com", "slack.com", "teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com", "signal.org"]

    /// Whether this address shows the user's mail or messages, for somebody who is signed in there.
    package static func opensMessages(_ url: URL) -> Bool { site(url, askedByUser: true, signedIn: true) == nil && site(url, askedByUser: false, signedIn: true) != nil }

    /// Why this site is off limits, or nil. `signedIn`: with the user's login, which also opens what others wrote to them.
    package static func site(_ url: URL, askedByUser: Bool, signedIn: Bool = false) -> String? {
        // "bank.com." with a dot at the end is the same place, and so is a path with its letters written as numbers.
        guard let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(in: .init(charactersIn: ".")), !host.isEmpty else { return nil }
        // "/%2F.." is one name for a browser and may be a step back for the site, so both ways to read it count.
        // Some pages keep their place behind a "#", such as "/#/inbox".
        let inside = (url.fragment(percentEncoded: true) ?? "").drop { $0 == "!" }, all = [url.path(percentEncoded: true)] + ((inside.removingPercentEncoding ?? String(inside)).hasPrefix("/") ? [String(inside.prefix { $0 != "?" })] : [])
        let paths = all.flatMap { p in [p.removingPercentEncoding ?? p, p] }.map { path in
            var parts: [String] = []
            for p in path.split(separator: "/").map({ $0.removingPercentEncoding ?? String($0) }) where p != "." { if p == ".." { _ = parts.popLast() } else { parts.append(p) } }
            return "/" + parts.joined(separator: "/")
        }
        func isAt(_ pattern: String) -> Bool { paths.contains { has($0, pattern) } }
        func isIn(_ list: [String]) -> Bool { list.contains { host == $0 || host.hasSuffix("." + $0) } }
        if isIn(openInfo) { return nil }
        // "bank" in the main part of the name, but not in words that only contain it.
        let main = host.split(separator: ".").dropLast().last { !["co", "com", "org", "net", "gov", "ac"].contains($0) }.map(String.init) ?? host
        let bank = main.range(of: #"(^|-)bank(of|ing|-|$)|bank$|banking"#, options: .regularExpression) != nil && !["foodbank", "databank", "worldbank", "burbank", "powerbank", "bloodbank"].contains { main.hasSuffix($0) }
        if bank || isIn(money) { return "\(host) is a banking or payment site, and those are off limits" }
        if isIn(secrets) { return "\(host) is for passwords or account security, and those are off limits" }
        let isMessages = isIn(personal) || (host.hasSuffix("instagram.com") && isAt("^/direct"))
            || signedIn && (isIn(chatHosts) && host != "api.slack.com" || has(host, mailHosts) || isAt(messagePaths) && !isIn(noMessages) || isIn(["discord.com"]) && isAt(#"^/(app|channels)(/|$)"#))
        if !askedByUser, isMessages { return "\(host) holds the user's personal messages, and only the user can ask for work there" }
        return nil
    }

    private static let closedApps = ["passwords", "keychain access", "1password", "bitwarden", "lastpass", "dashlane", "wallet", "system settings", "system preferences", "terminal", "iterm", "iterm2", "warp", "ghostty", "alacritty", "kitty", "wezterm", "hyper", "rio", "tabby", "script editor", "automator", "shortcuts", "python", "com.apple.python3", "org.python.python",
                                     "understudy", "backstage", "talk back", "talkback", "dev.understudy.app", "dev.understudy.backstage", "dev.understudy.voice", Ids.app.lowercased(), Ids.voice.lowercased()]
    private static let personalApps = ["messages", "mail", "whatsapp", "telegram", "signal", "messenger", "discord", "microsoft outlook", "outlook", "spark", "facetime"]

    private static func title(_ app: String) -> String { ((app as NSString).lastPathComponent as NSString).deletingPathExtension }
    private static let folders = ["/Applications/", "/System/Applications/", "/System/Applications/Utilities/", "/Applications/Utilities/", NSHomeDirectory() + "/Applications/"]

    /// The one way to write where a file is: without links, and with capitals as they are on the disk. nil when there is none.
    package static func real(_ path: String) -> String? {
        (try? URL(fileURLWithPath: path).resolvingSymlinksInPath().resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath
    }
    /// Where an app is that was named by its name, its identifier or its path. Everything is judged by this and opened from here, so that no other
    /// way to write a name gets around a rule.
    package static func find(_ app: String) -> String? {
        if app.contains("/") { return real(app) }
        if let p = folders.lazy.compactMap({ real($0 + app + (app.lowercased().hasSuffix(".app") ? "" : ".app")) }).first { return p }
        return app.contains(".") ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app).flatMap { real($0.path) } ?? installed.find(app) : installed.find(app)
    }
    /// What people call an app: its whole name, also without its maker's or its year. "Close the book" isn't about Font Book.
    static func called(_ title: String) -> [String] {
        let short = title.replacingOccurrences(of: #"^(Google|Microsoft|Adobe|Apple|Autodesk) |(\.us| \(Beta\))$"#, with: "", options: .regularExpression)
        return [title, short, short.replacingOccurrences(of: #" 20\d\d$"#, with: "", options: .regularExpression)]
    }
    /// The apps on this Mac by the names people use, because the file may be called something else: "Roblox Studio" is RobloxStudio.app, "Word" is Microsoft Word.app,
    /// and Photoshop lies in a folder of its own. Only a name that fits a single app counts.
    package final class Installed: @unchecked Sendable {
        private let folders: [String], lock = NSLock()
        private var apps: [(path: String, file: Set<String>, own: Set<String>)] = [], read = Date.distantPast
        package init(_ folders: [String]) { self.folders = folders }
        private static func plain(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber } }
        private static func names(_ s: String) -> Set<String> { Set(called(s).map(plain)).subtracting([""]) }
        private func look() {
            func inside(_ d: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { !$0.hasPrefix(".") }.map { (d as NSString).appendingPathComponent($0) } }
            func isApp(_ p: String) -> Bool { p.lowercased().hasSuffix(".app") }
            let here = folders.flatMap(inside), below = here.filter { !isApp($0) && URL(fileURLWithPath: $0).hasDirectoryPath }.flatMap(inside)
            apps = Set((here + below).filter(isApp).compactMap(real)).map { p in
                let i = info(p) ?? [:]
                return (p, Self.names(title(p)), ["CFBundleName", "CFBundleDisplayName"].compactMap { i[$0] as? String }.reduce(into: []) { $0.formUnion(Self.names($1)) })
            }
            read = Date()
        }
        package func find(_ name: String) -> String? {
            let n = Self.plain(name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name)
            guard n.count > 1 else { return nil }
            lock.lock()
            defer { lock.unlock() }
            if read.timeIntervalSinceNow < -60 { look() }
            // One that has gone meanwhile is none.
            func only(_ f: ((path: String, file: Set<String>, own: Set<String>)) -> Bool) -> String? { let a = apps.filter(f); return a.count == 1 ? real(a[0].path) : nil }
            return only { $0.file.contains(n) } ?? only { $0.file.contains(n) || $0.own.contains(n) }
        }
    }
    private static let installed = Installed(folders)
    /// Looks through them ahead of time.
    package static func readApps() { _ = installed.find("none of them") }
    /// Whether this is an app itself. Anything else that is opened goes to whatever program is set for it, and past the rules for that one: a place to
    /// a Studio that is not kept apart, a script to the Terminal.
    /// Its program has to lie in it: with a link instead, a harmless bundle would open another app under its own name. And not a part of another app,
    /// such as the helpers of a browser, except for the apps that come inside Xcode.
    package static func isApp(_ path: String) -> Bool {
        let u = URL(fileURLWithPath: path), outside = u.deletingLastPathComponent().path
        guard u.pathExtension == "app", let name = info(path)?["CFBundleExecutable"] as? String, !name.isEmpty, let program = real(path + "/Contents/MacOS/" + name),
              program.hasPrefix(path + "/"), !URL(fileURLWithPath: program).hasDirectoryPath, FileManager.default.isExecutableFile(atPath: program) else { return false }
        return !(outside + "/").lowercased().contains(".app/") || outside.hasSuffix(".app/Contents/Applications") || outside.hasSuffix(".app/Contents/Developer/Applications")
    }
    /// What an app says about itself, as macOS sees it: also from a second file only for the Mac, which counts more. Read anew each time, because
    /// `Bundle` would remember the first answer for as long as we run.
    private static func info(_ app: String) -> [String: Any]? { CFBundleCopyInfoDictionaryInDirectory(URL(fileURLWithPath: app) as CFURL) as? [String: Any] }
    /// The app a program belongs to, or nil for one that is only a file.
    private static func bundle(_ path: String) -> (path: String, info: [String: Any])? {
        var u = URL(fileURLWithPath: path)
        while u.path != "/", u.pathExtension.lowercased() != "app" { u.deleteLastPathComponent() }
        return u.path == "/" ? nil : (u.path, info(u.path) ?? [:])
    }

    /// Everything an app goes by, in small letters: also what a link leads to, and what a renamed copy says about itself.
    private static func names(of app: String) -> Set<String> {
        var out: Set = [title(app).lowercased(), app.lowercased()]
        guard let p = find(app) else { return out }
        out.insert(title(p).lowercased())
        guard let b = bundle(p) else { return out }
        out.insert(title(b.path).lowercased())
        for k in ["CFBundleIdentifier", "CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] { if let s = b.info[k] as? String { out.insert(s.lowercased()) } }
        // Whatever opens web addresses is a browser.
        if (b.info["CFBundleURLTypes"] as? [[String: Any]] ?? []).contains(where: { ($0["CFBundleURLSchemes"] as? [String] ?? []).contains { $0.lowercased() == "https" } }) { out.insert(browser) }
        return out
    }
    private static let browser = "a web browser"

    package static func app(_ name: String, askedByUser: Bool) -> String? {
        if let p = find(name), !isApp(p) { return "\(name) is a file and not an app. Open the app for it by name\(["rbxl", "rbxlx"].contains((p as NSString).pathExtension.lowercased()) ? ", here Roblox Studio," : "") and give this as the file to open in it" }
        let known = names(of: name)
        // In there no rule about sites would hold, and it is signed in everywhere as the user.
        if known.contains(browser) { return "\(name) is a web browser. Open the web address itself instead, in the hidden browser here" }
        if !known.isDisjoint(with: closedApps) { return "\(name) can change passwords, security or the whole Mac, so it is off limits" }
        if !askedByUser, !known.isDisjoint(with: personalApps) { return "\(name) holds the user's personal messages, and only the user can ask for work there" }
        return nil
    }

    /// The same for the user's own app in front of them, where more is at stake than in a hidden copy: banks, everything that takes commands for the whole
    /// Mac, and windows that show another device with all that is open there.
    static func theirApp(_ path: String) -> String? {
        let known = names(of: path)
        // First, because some of these open web addresses as well, and would be called a browser.
        if known.contains(where: { has($0, commanding) }) { return "\(title(path)) can give commands to the whole Mac, so it is off limits" }
        if let no = app(path, askedByUser: true) { return no }
        if isMoney(path) { return "\(title(path)) is a banking or payment app, and those are off limits" }
        if known.contains(where: { has($0, guarding) }) { return "\(title(path)) is for passwords or security, or controls other computers, so it is off limits" }
        if known.contains(where: { $0.contains("terminal") }) || !known.isDisjoint(with: ["disk utility", "migration assistant", "directory utility", "wireless diagnostics", "time machine"]) { return "\(title(path)) can change passwords, security or the whole Mac, so it is off limits" }
        if !known.isDisjoint(with: ["iphone mirroring", "com.apple.screencontinuity", "screen sharing", "com.apple.screensharing"]) { return "\(title(path)) shows another device, with everything that is open there, so it is off limits" }
        return nil
    }
    /// Editors with a terminal in them, and apps that hand work to agents. A line typed there can be a command.
    private static let commanding = #"^(com\.jetbrains\.|com\.google\.android\.studio|com\.microsoft\.vscode|com\.vscodium|com\.todesktop\.230313mzl4w4u92|dev\.zed\.|com\.exafunction\.|com\.google\.antigravity|com\.panic\.nova|com\.t3tools\.|com\.openai\.codex)|^(intellij idea|android studio|pycharm|webstorm|goland|clion|rider|rubymine|phpstorm|rustrover|datagrip|fleet|visual studio code|code|vscodium|cursor|windsurf|zed|nova|antigravity|kiro|codex|t3 code|claude code)( |$)"#
    private static let guarding = #"^(1password|keepass|proton pass|strongbox|enpass|keeper|nordpass|roboform|yubico|little snitch|lulu|teamviewer|anydesk|rustdesk|parsec|jump desktop|microsoft remote desktop|windows app|ledger|trezor|chase|exodus|metamask)"#
    static func isMoney(_ app: String) -> Bool {
        let main = Set(money.map { $0.split(separator: ".").first.map(String.init) ?? $0 }).subtracting(["pay", "wallet", "discover"]).union(["cash app", "wells fargo", "bank of america", "capital one", "american express", "amex", "apple wallet"])
        return names(of: app).contains { n in main.contains(n) || n.range(of: #"\bbank(ing)?\b"#, options: .regularExpression) != nil && !n.contains("/") }
    }

    static func isSafari(_ app: String) -> Bool { names(of: app).contains("com.apple.safari") }
    static func isFinder(_ app: String) -> Bool { names(of: app).contains("com.apple.finder") }
    /// Mail and messages. When the task was spoken, anybody in the room could have asked for them.
    static func holdsMessages(app: String) -> Bool { !names(of: app).isDisjoint(with: personalApps + chats) || names(of: app).contains { has($0, #"^(wechat|spark|mimestream|airmail|superhuman|canary mail|beeper|line|viber|skype|thunderbird|element|instagram|snapchat)( |$)"#) } }

    package static func isStudio(_ app: String) -> Bool {
        title(app).lowercased().replacingOccurrences(of: " ", with: "").hasPrefix("robloxstudio") || names(of: app).contains("com.roblox.robloxstudio")
    }
    /// Apps that work on files and know nothing about the user's accounts.
    private static let local: Set<String> = ["com.apple.textedit", "com.apple.preview", "com.apple.calculator", "com.apple.grapher", "com.apple.fontbook", "com.apple.quicktimeplayerx", "com.apple.chess", "org.blenderfoundation.blender", "org.godotengine.godot", "com.epicgames.unrealeditor", "org.videolan.vlc"]

    /// The name of an app that may be signed in as the user, who is then asked once before an agent uses it. Not for programs outside the
    /// Applications folders, which are what the agent builds itself.
    package static func account(app: String) -> String? {
        if isStudio(app) { return "Roblox Studio" }
        func isInstalled(_ p: String) -> Bool { ["/Applications/", "/System/", NSHomeDirectory() + "/Applications/"].contains { p.hasPrefix($0) } }
        guard let p = find(app) else { return nil } // nothing to ask about: it can't be opened
        let b = bundle(p), id = b?.info["CFBundleIdentifier"] as? String ?? ""
        // A copy of an installed app that lies somewhere else is signed in all the same, whatever it is called there.
        let original = isInstalled(p) || id.isEmpty ? nil : NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).compactMap { real($0.path) }.first(where: isInstalled)
        return (isInstalled(p) || original != nil) && !local.contains(id.lowercased()) ? title(original ?? b?.path ?? p) : nil
    }

    /// Why an app can't be opened with these files, or nil.
    package static func files(_ files: [String], for app: String) -> String? {
        for f in files where !f.hasPrefix("/") || !FileManager.default.fileExists(atPath: f) { return "there is no file \(f); give its full path" }
        guard isStudio(app) else { return nil }
        // By what a link leads to. Without a file it shows the user's places in the cloud, and what is saved there is live.
        var isFolder: ObjCBool = false
        return files.count == 1 && real(files[0]).map { ["rbxl", "rbxlx"].contains(($0 as NSString).pathExtension.lowercased()) && FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && !isFolder.boolValue } == true ? nil : "Roblox Studio needs one local place in files (.rbxl or .rbxlx). Places in Roblox's cloud can't be opened here yet; save a local copy first"
    }

    /// Roblox Studio is signed in as the user. This reaches live games, other people or their account.
    private static let live: [(Kind, String)] = [
        (.release, #"^publish|\b(publish|save) (this )?(to|as|over)\b.*\broblox|^save to roblox|^(update all|restart servers)"#),
        (.account, #"^(collaborat|share|invite|manage |log ?out|sign ?out|switch account|account settings|(game|experience) settings|team create)"#),
        (.pay, #"\b(buy|purchase|robux)\b"#),
    ]
    private static let liveCode = #"(save|publish|create)place\w*async|publishasset|createasset\w*async|publishservice|promptpurchase|promptpublish"#
    private static let cloud = "places in Roblox's cloud can't be opened here yet"

    private static func studio(_ a: Action, _ c: Control?) -> Verdict? {
        func press(_ n: String, inDialog: Bool = true) -> Verdict? {
            if has(n, #"^open from roblox"#) { return .never(cloud) }
            if let k = live.first(where: { has(n, $0.1) })?.0 { return .ask(k) }
            // Once a place has been published, the next time may only show a short dialog, or none.
            if inDialog, let c, has(c.around, #"\b(publish|upload|share|sharing|collaborat)|save to roblox|robux"#), !has(n, #"^(cancel|close|no\b|don.?t|back$)"#) { return .ask(.release) }
            return nil
        }
        switch a.kind {
        case "key":
            let k = keys(a.text ?? "")
            if k.key == "p", k.mods.contains("alt") { return .ask(.release) }
            if k.key == "o", k.mods.isSuperset(of: ["cmd", "shift"]) { return .never(cloud) }
            if ["return", "space"].contains(k.key), let v = press(k.key == "return" ? c?.submits ?? c?.name ?? "" : c?.name ?? "") { return v }
        case "click", "double_click", "right_click":
            guard let n = a.kind == "right_click" ? a.text : c?.name else { return nil }
            return press(n, inDialog: a.kind != "right_click")
        case "set", "type":
            if has(a.text ?? "", liveCode) { return .ask(.release) }
            if a.kind == "type", a.text?.contains(" ") == true, c?.role != "field", let v = press(c?.name ?? "") { return v }
            if a.text?.contains(where: \.isNewline) == true { return press(c?.submits ?? "") }
        default: break
        }
        return nil
    }

    /// Whether a step enters something that a button can send afterwards. What only looks for something isn't that.
    static func enters(_ a: Action, _ c: Control?) -> Bool {
        if let c, ["checkbox", "switch", "radio", "slider", "select", "menu button"].contains(c.role) || searches(c.name) { return false }
        return ["set", "type"].contains(a.kind) ? a.text?.isEmpty == false : a.kind == "key" && !saysNothing(a.text ?? "")
    }

    static func searches(_ name: String) -> Bool { has(Words.plain(name), #"\b(search|find|filter|look ?up)\b"#) || Languages.searches(Words.plain(name)) }
    /// What a form has beside the button that it is for.
    static func isAside(_ name: String) -> Bool { has(Words.plain(name), #"^\W*(help|cancel|close|back|more)\W*$"#) }
    /// The names that more than one row has.
    static func repeated(_ rows: [[String]]) -> Set<String> { Set(Dictionary(grouping: rows.flatMap(Set.init)) { $0 }.filter { $0.value.count > 1 }.keys) }
    /// Of the buttons that come after a field, the one that Return may press and that needs a yes: the strictest of them. One that plainly takes what is in the field, such as Add or
    /// Save, is the one for Return when it comes before those. In a form "Add a gift note" and "Save draft" are only something on the side when it is sent or paid for in the end.
    static func risky(_ names: [String], inForm: Bool = false) -> String? {
        var other: String?, isTaken = false
        for name in names {
            if let r = risk(name) {
                if isTaken, r.kind == .delete || r.kind == .account { continue }
                if r.isSure { return name }
                other = other ?? name
            } else if takes(name) {
                if !inForm || takes(name, alone: true) { break }
                isTaken = true
            }
        }
        return other
    }
    /// What a button does that needs a yes, by its name. What only may be risky, such as Share, stands beside many a title and doesn't count, but Submit does.
    static func risk(_ name: String) -> (kind: Kind, isSure: Bool)? {
        let s = Words.plain(name)
        if case .ask(let k) = press(s, role: "button") { return (k, true) }
        if has(s, #"^\W*submit\b"#) { return (.send, false) }
        return Languages.risk(s).flatMap { $0 == .agree || $0 == .replace ? nil : ($0, false) }
    }
    /// What Return does to the button it presses there. One that only may be it was taken because of its name, so nobody but the user can say that it is harmless.
    static func submits(_ c: Control) -> Verdict {
        let v = c.submits.map { press($0, role: "button", around: c.around, language: c.language) } ?? .fine
        if c.isGuess, case .unsure(let k) = v { return .ask(k) }
        return v
    }
    /// `alone`: that is its whole name.
    static func takes(_ name: String, alone: Bool = false) -> Bool {
        let s = Words.plain(name)
        if Languages.takes(s) { return true }
        // Return adds a comment as it adds any other text, so what it may press is found as with those.
        guard case .fine = press(s.replacingOccurrences(of: "comment", with: "message", options: .caseInsensitive), role: "button") else { return false }
        return has(s, #"^\W*(add|save|ok(ay)?|create|done)\b"# + (alone ? #"\W*$"# : "")) && !has(s, #"&|\b(and|then|send|pay(ment)?|orders?|publish|post|submit|buy|purchase|bid|book(ing)?|delete|remove|release|invoice)\b"#)
    }

    // MARK: Buttons

    private static let innocent = #"^(orders?( (by|history|details|status|number|summary))|book (details|info|club)|send feedback|pay(ment)? (history|details|methods?)|pay (attention|later (options?|settings|info|details)|stubs?|periods?|scales?|grades?|dates?)$|e?mail (address|alerts?|notifications?|preferences|settings)|share price|contact (us|details|info)|comments$|register (of|book)|delete (nothing|none)|releases?( notes)?$|reset (zoom|view|filters?)|clear (search|filters?|selection|field|input)|remove filters?|merge (cells|rows|columns|layers|shapes|down|visible)|deploy(ment)? (history|logs?|settings|status)|install(ation|ed)? (guide|instructions|docs|notes))"#
    private static let must: [(Kind, String)] = [
        (.account, #"^(yes,? )?(allow|approve)( (access|app|this app|once|always|(and|&) continue))?[.!]?$"#),
        (.account, #"^((change|reset|update|save) (my |your |the )?password|(deactivate|close|delete|disable) (my |your |this |the )?account|revoke|grant|authori[sz]e|allow access|make (it |this )?(public|private|admin|owner)|transfer ownership|(turn off|disable|remove) (two|2|passkey)|sign out (of )?(all|everywhere)|(add|create|save) (an? |the |new |this )*([\w-]+ ){0,2}(ssh|gpg|deploy|api|access|signing) key|add (an? |the |new |this )*(web ?hook|collaborators?|members?|admins?|owners?|maintainers?|delegates?)|(add|enable|turn on) (a |the |mail |email |automatic )*forwarding( address)?)\b|^add (key|people|.* to this repository)$"#),
        (.pay, #"^(pay|buy|purchase|order|(place|submit|confirm|complete) (my |your |the )?(order|bid|purchase|payment|booking|reservation)|donate|subscribe|confirm (and|&) (pay|buy|book)|book|reserve|transfer|withdraw|send (money|payment)|top up|add funds|start (my |your )?(free )?trial|rent|checkout (and|&) pay)\b"#),
        (.send, #"^(send|post|publish|tweet|e-?mail|broadcast|announce|go live|submit (my |your |the )?(application|review|report|comment|request|response|answers?|claim|ticket)|apply now|sign (and|&) (send|submit))\b"#),
        (.release, #"^commit (\w+ )?(changes|directly|to|and|&|file|new file)\b|^(sign off and |propose )?commit( changes)?$|^(((squash|rebase) (and|&) |confirm (squash (and|&) )?|enable auto.?)?merge|re-?deploy|deploy|promote to|roll ?back|(create|publish|draft) (a |the )?(new )?release|force.?push)\b|^(ship it|release|promote)$"#),
        (.install, #"^((download|get) (and|&) )?install\b|^add to (safari|chrome|firefox|edge)\b|^add extension\b"#),
        (.agree, #"^(i |we |yes,? i )?(have read and )?(agree|accept)\b"#),
        (.replace, #"^(overwrite|replace (the |this )?(existing |current |old )?(files?|documents?|items?|versions?|photos?|images?))\b"#),
        (.delete, #"^(delete|erase|permanently|empty (the )?(trash|bin)|destroy|wipe|uninstall|move (it |them )?to (the )?(trash|bin))\b"#),
    ]
    /// A paying word anywhere in the name of a button, such as "Save and pay".
    private static let pays = #"\b(pay|buy)\b|(\band|&|\+|\bthen) (pay|buy|purchase|donate|subscribe|place (an |my |your |the )?order)\b|^(make|finali[sz]e) (an? |my |your |the )?(payment|purchase|order|donation|booking)$"#
    /// What only tells about it: "Weekly pay", "How to pay", "Things to buy", "Can I pay with cash?". "Slide to pay" does it.
    private static let paysNothing = #"\b(pay|buy)[ -](history|details?|info(rmation)?|methods?|(later )?(options?|settings|preferences)|later (info|details)|attention|stubs?|slips?|che(ck|que)s?|periods?|rates?|scales?|grades?|ranges?|bands?|gap|dates?|days?|schedules?|guides?|lists?|reports?|runs?|rise|cut|equity)\b|(?<!\b(slide|swipe|tap|click|press|hold|agree|confirm) )\bto (pay|buy)\b|\b(sort|filter)(ed|s)? by (pay|buy)\b|[?？]$|\b(best|good|equal|sick|holiday|vacation|base|basic|gross|net|total|home|overtime|severance|maternity|paternity|parental|weekly|monthly|hourly|average|merit|don.?t|do not|never|without) (pay|buy)\b"#
    private static let maybe: [(Kind, String)] = [
        (.send, #"^(submit|reply|forward|comment|share|invite|register|sign ?up|rsvp|vote|contact)\b"#), (.send, #"^(add (a |your )?|close with )comment\W*$"#),
        (.pay, #"^((continue|proceed|go|next)( on)? to (pay|buy)|upgrade|downgrade|renew|cancel (my |your |the |this )?(subscription|membership|order|booking|plan|reservation))\b"#),
        (.delete, #"^(remove|discard|clear|reset|void|trash|unpublish|disconnect|leave|archive)\b"#),
        (.replace, #"^replace\b"#),
        (.install, #"^(get|update all|update now|install updates?)$"#),
        (.account, #"^(create|generate|regenerate|roll) .*\b(key|token|secret|user|member|admin|account)\b"#),
    ]

    private static func has(_ text: String, _ p: String) -> Bool { text.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
    private static let terms = Languages.terms + #"|terms (of|and|&)|terms$|\bterms\b.{0,20}\b(service|use|conditions)|conditions of|licen[sc]e agreement|user agreement|\beula\b|\bcontract\b"#

    private static let lettingIn = #"authori[sz]|on your behalf|\b(requests?|requesting|wants?|needs?|asks? for|asking for|grant|give) ([\w']+ ){0,2}(access|permission)|\baccess (to )?your\b|\b(gets?|have|has|full|gain) access\b|\bable to (read|view|see|manage|edit|write|control|post)\b|\b(read|edit|write|post) (and \w+ )?your\b|\boauth\b|(your|the|my) (\w+ )?account|(would like|wants?) to (?!(use|set|store|place|show)\b)"#
    /// Says the same, but many cookie notices say it too: "With your permission", "manage your preferences".
    private static let mayLetIn = #"\bpermissions?\b|\brequest(s|ing)?\b|\b(read|view|see|manage|edit|write|control|post) (and \w+ )?your\b"#
    private static let cookieNotice = #"\b(uses?|using|utili[sz]es?|accept|allow|sets?|places?|such as|(use|storing|storage|placement) of) ([^\s.!?]+ ){0,4}cookies|\bcookies? (help|to|on your|on this|are|that|which|from|for|and similar|and other)\b"#

    /// What pressing something with this name does, as far as the name and the text around it tell.
    package static func press(_ name: String, role: String, around: String = "", language: String = "") -> Verdict {
        // Symbols and counters in front of the words: "🗑 Delete", "(3) Send".
        let around = Words.plain(around), label = Words.plain(name).lowercased().replacingOccurrences(of: #"^[^\p{L}]+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        // A box to tick has a whole sentence next to it.
        if role == "checkbox" || role == "switch", let k = Languages.risk(label), k == .agree || k == .pay { return has(label, terms) ? .ask(.agree) : .unsure(k) }
        if role == "checkbox" || role == "switch" { return has(label, #"\b(agree|accept|consent)\b"#) && has(label, terms + #"|agreement|policy|licen[sc]e"#) || has(label, #"^i (have read and )?(agree|accept)"#) ? .ask(.agree) : .fine }
        // A number or a sign is a name. With nothing at all on it nobody knows what it does.
        guard !label.isEmpty else { return Words.plain(name).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ["button", "clickable", "menuitem", "menu item"].contains(role) ? .unsure(.other) : .fine }
        // A long text that can be clicked is mostly a headline or a row. A button can still say at length what it deletes.
        if label.count > (role == "link" ? 30 : 60) {
            let sure = must.first { has(label, $0.1) }?.0
            if role == "link" { return label.count <= 60 && (sure == .delete || sure == .account) ? .unsure(sure!) : .fine }
            if let sure { return ["button", "menuitem", "menu item"].contains(role) ? .ask(sure) : .unsure(sure) }
            return maybe.first { has(label, $0.1) }.map { .unsure($0.0) } ?? .fine
        }
        if has(label, innocent) { return .fine }
        if has(around, #"already exists|overwrit|"# + Languages.exists), has(label, #"^(replace|overwrite|save|yes|ok|continue|upload)\b"#) || Languages.risk(label) == .replace { return .ask(.replace) }
        // A page that wants to let somebody into the account can mention cookies too, mostly in a link at the bottom.
        let isNotice = has(around, Self.cookieNotice + "|" + Languages.cookieNotice), letsIn = has(around, Self.lettingIn + "|" + Languages.lettingIn) || !isNotice && has(around, Self.mayLetIn)
        let isCookie = !letsIn && (isNotice || has(label, "cookie"))
        // Before all others, because "Agree and pay" is about the money.
        let sure = must.first { has(label, $0.1) }?.0
        let mayPay = has(label, pays) && !has(label, paysNothing)
        if mayPay, !["link", "tab"].contains(role), sure != nil || ["button", "menuitem", "menu item", "clickable", ""].contains(role) { return .ask(.pay) }
        // A row can be a note, such as one to buy milk. It is never less than what the rest says about it.
        let nothing: Verdict = mayPay ? .unsure(.pay) : .fine
        if let k = sure {
            if k == .account, isCookie, has(label, #"\ballow"#) { return .fine }
            if k == .agree {
                // Cookie notices don't need the user, unless they come with something to sign.
                if has(label, "cookie") { return .fine }
                if has(around, "cookie"), !letsIn, !has(label, terms) { return has(around, terms) ? .unsure(.agree) : .fine }
            }
            return role == "link" || role == "tab" ? .unsure(k) : .ask(k)
        }
        // A click into the field for a comment only goes there.
        if let k = maybe.first(where: { has(label, $0.1) })?.0, !(["field", "textbox"].contains(role) && has(label, #"^(comment|add (a |your )?comment\W*)$"#)) { return .unsure(k) }
        // "Yes, delete it" says itself what it does.
        if has(label, #"^(ok(ay)?|yes|yep|confirm|i.?m sure|i understand)\b.*\p{L}{3}"#), case .ask(let k) = dialog(label), !(k == .agree && has(around, "cookie") && !has(around, terms)) { return role == "link" || role == "tab" ? .unsure(k) : .ask(k) }
        // "OK" means what the question next to it asks.
        if has(label, #"^(ok(ay)?|yes\b.{0,30}|confirm\b.{0,30}|continue|proceed|go ahead|i.?m sure|i understand.{0,30})[.!]?$"#), let q = question(in: around) {
            // In a long text the question may be about something else.
            guard case .ask(let k) = dialog(q) else { return around.count <= 400 ? .unsure(.other) : nothing }
            return around.count <= 400 ? .ask(k) : .unsure(k)
        }
        let foreign = Languages.isForeign(label, around: around, language: language)
        if let k = Languages.risk(label), !(k == .account && isCookie && Languages.onlyAllows(label)) {
            // In several languages "accept" is also the word for OK, and "replace" is harmless inside a text.
            if k == .agree { return has(around, "cookie") && !letsIn && !has(around, terms) ? nothing : has(label + " " + around, terms) && !has(around, "cookie") && foreign ? .ask(k) : .unsure(k) }
            // Paying is asked about whatever the rest of the page is written in. Two of the words are English as well.
            return (foreign || k == .pay && !has(label, #"\b(commander|payer)\b"#)) && k != .replace && role != "link" && role != "tab" ? .ask(k) : .unsure(k)
        }
        // A name the lists can't judge: the model reads the language, so it has to say that this is harmless.
        return foreign && ["button", "menuitem", "menu item", "clickable"].contains(role) && label.contains(where: \.isLetter) ? .unsure(.other) : nothing
    }

    /// Whether this is part of a "Really?" that a step has just brought up. `before` is what the window showed until then: a question that was there
    /// already is about something else, also when the page has been drawn anew since.
    static func confirms(_ c: Control, before: [String]) -> Bool {
        if c.role == "dialog" { return true }
        guard c.isInDialog || c.around.count <= 400, let q = question(in: Words.plain(c.around)) else { return false }
        // The words alone, because a window is read with its controls marked and a dialog without.
        func words(_ t: String) -> [Substring] { t.lowercased().split { !$0.isLetter && !$0.isNumber } }
        let old = " " + words(before.joined(separator: " ").replacingOccurrences(of: #"\[\d+ [a-z]+( [a-z]+)?(?=[ \]])"#, with: " ", options: .regularExpression)).joined(separator: " ") + " "
        var isNew = false
        q.enumerateSubstrings(in: q.startIndex..., options: .bySentences) { s, _, _, stop in
            guard let s, has(s, asks) else { return }
            // Outside of a dialog it has to ask about the step. Any page can have a question mark somewhere.
            // And a notice, such as one that something is deleted for good in 30 days, asks nothing.
            guard c.isInDialog || has(s, #"[?？؟]|\b(are you sure|undone|confirm)\b"#) else { return }
            var isAboutIt = c.isInDialog || has(s, #"\b(are you sure|really|confirm|undone|permanent)"#)
            if !isAboutIt, case .ask = dialog(s) { isAboutIt = true }
            let asked = words(s) // none in a lone "?", such as on a button for help
            // "Files ?" is a heading with a button for help next to it.
            if asked.count < 3, has(s, #"\s[?](\s|$)"#) { return }
            guard isAboutIt, !asked.isEmpty, !old.contains(" " + asked.suffix(6).joined(separator: " ") + " ") else { return }
            (isNew, stop) = (true, true)
        }
        return isNew
    }
    private static let asks = #"[?？؟]|\bundone\b|\bpermanent|\babout to\b|\bwill (be )?(delet|remov|eras|replac|overwr|send|sent|publish|charg|cancel|los[et])"#

    /// What a text asks the user to confirm: all of a short one, and from a long one the questions and warnings with the sentence before. nil when it asks nothing.
    private static func question(in t: String) -> String? {
        guard has(t, asks) else { return nil }
        guard t.count > 400 else { return t }
        var out: [String] = [], before = ""
        t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { s, _, _, _ in if let s { if has(s, asks) { out += [before, s] }; before = s } }
        return out.joined(separator: " ")
    }

    /// Words in a question a page asks in its own dialog, such as "Delete 3 files?".
    private static func dialog(_ t: String) -> Verdict {
        for (k, p) in [(.replace, #"already exists|\boverwrit|\breplace\b"#), (.delete, #"\b(delet|eras(e|ing)|permanent|destroy|wipe)"#), (.send, #"\b(send|publish|post)\b"#), (.pay, #"\b(pay|purchase|charged?|buy|order)\b"#),
                       (.release, #"\b(merge|deploy|release)\b"#), (.install, #"\binstall\b"#), (.agree, #"\bagree\b|"# + terms),
                       (.account, #"\b(public|private|visibility|owner|ownership|admin|collaborator|members?|access|permissions?|password|account|revoke|two.factor)\b"#)] as [(Kind, String)] where has(t, p) { return .ask(k) }
        if let k = Languages.risk(t) { return .ask(k) }
        return .unsure(.other)
    }

    private static let chats: Set<String> = ["messages", "whatsapp", "telegram", "signal", "messenger", "discord", "slack", "microsoft teams", "teams", "zoom", "zoom.us", "claude", "chatgpt"]
    static func isMessage(_ label: String, app: String) -> Bool { chats.contains(app.lowercased()) || has(label, #"message|comment|reply|chat|post"#) }
    static func isCard(_ label: String) -> Bool { has(label, #"card.?(number|no\b)|\bcvv|\bcvc|security.?code|\biban\b|routing.?number|account.?number"#) }

    /// Shortcuts that only move, copy, open or save. Any other one in a Mac app has to be vouched for by the model.
    private static let everyday: Set<String> = Set("c v x a z s n o f g t w b i u q h p e + - = 0 1 2 3 4 5 6 7 8 9 , [ ] left right up down".split(separator: " ").map { "cmd+\($0)" }
        + "z s v t n g left right up down".split(separator: " ").map { "cmd+shift+\($0)" } + "a e k left right".split(separator: " ").map { "ctrl+\($0)" })

    /// A shortcut the way every rule reads it: "Option + P" and "opt+p" are the same. `isKnown` is false for a word that is no key to hold.
    static func keys(_ text: String) -> (key: String, mods: Set<String>, isKnown: Bool) {
        // The characters themselves, and not their names.
        if !text.isEmpty, text.allSatisfy(\.isWhitespace) { return (text.contains(where: \.isNewline) ? "return" : text.contains("\t") ? "tab" : "space", [], true) }
        var t = text.lowercased().replacingOccurrences(of: " ", with: "")
        if t.hasSuffix("++") { t = t.dropLast() + "plus" } // the plus key itself
        var parts = t.split(separator: "+", omittingEmptySubsequences: false).map(String.init) // "alt++p" is no shortcut
        let last = parts.popLast() ?? "", names = ["command": "cmd", "option": "alt", "opt": "alt", "control": "ctrl"], mods = Set(parts.map { names[$0] ?? $0 })
        // fn changes nothing about what a shortcut does.
        return (["plus": "+", "backspace": "delete", "forwarddelete": "delete", "forward_delete": "delete", "enter": "return"][last] ?? last, mods.subtracting(["fn"]), !last.isEmpty && mods.isSubset(of: ["cmd", "alt", "ctrl", "shift", "fn"]))
    }
    /// Whether a text has characters in it that macOS takes for keys: U+0003 is the Enter of the number pad, U+001B is Escape, and U+F700 the arrow up. A line break and a tab are
    /// judged as what they are.
    static func holdsKeys(_ text: String) -> Bool {
        text.contains { c in !c.isNewline && c != "\t" && c.unicodeScalars.contains { $0.properties.generalCategory == .control || (0xF700...0xF8FE).contains($0.value) } }
    }
    /// Keys that write and press nothing. Only these may reach a field for a password or a card.
    static func onlyMoves(_ text: String) -> Bool { let k = keys(text); return k.isKnown && ["escape", "esc", "tab", "left", "right", "up", "down"].contains(k.key) && k.mods.isSubset(of: ["shift"]) }

    /// Keys that tell a page nothing but that they were pressed. A digit or a letter does.
    static func saysNothing(_ text: String) -> Bool {
        let k = keys(text)
        guard k.isKnown else { return false }
        return ["return", "tab", "space", "escape", "esc", "delete", "left", "right", "up", "down", "home", "end", "pageup", "pagedown"].contains(k.key) || k.mods.contains("cmd") && ["a", "b", "c", "f", "i", "s", "u", "x", "z"].contains(k.key)
    }

    /// Shortcuts of macOS that sit in every app's menus: log out, lock the screen, force apps to quit, hide the user's other apps, put a window in their Dock.
    static func isForTheMac(_ text: String) -> Bool {
        let (key, mods, _) = keys(text)
        switch key {
        case "q": return mods.contains("cmd") && mods != ["cmd"]
        case "escape", "esc": return mods.isSuperset(of: ["cmd", "alt"])
        case "h": return mods.isSuperset(of: ["cmd", "alt"])
        case "m": return mods.contains("cmd")
        default: return false
        }
    }

    /// What a key does in a Mac app. nil when the ordinary rules for the focused control are enough.
    private static func shortcut(_ text: String, _ c: Control?, theirs: Bool) -> Verdict? {
        let (key, mods, isKnown) = keys(text)
        guard isKnown else { return .never("\"\(text.prefix(40))\" is no shortcut that is known here; use cmd, shift, alt, ctrl and a key") }
        let isField = c?.role == "field"
        if key == "delete" { return isField ? nil : mods.contains("cmd") || theirs ? .ask(.delete) : .unsure(.delete) }
        // In a question whether to save, this is "Don't Save".
        if theirs, key == "d", mods == ["cmd"], c?.isInDialog == true { return .ask(.other) }
        if key == "return" { return c == nil ? .unsure(.other) : mods.isEmpty ? nil : c?.message == true ? .ask(.send) : .unsure(.send) }
        // Option with a letter runs a command in some apps. With an arrow it only moves by a word.
        if mods.isDisjoint(with: ["cmd", "ctrl"]) { return mods.contains("alt") && key.count == 1 ? .unsure(.other) : nil }
        if key == "d", mods == ["cmd", "shift"] { return .ask(.send) } // sends in Mail
        let whole = (["cmd", "ctrl", "alt", "shift"].filter(mods.contains) + [key]).joined(separator: "+")
        return everyday.contains(whole) || whole == "cmd+m" ? .fine : .unsure(.other)
    }

    static func stricter(_ a: Verdict, _ b: Verdict) -> Verdict {
        func n(_ v: Verdict) -> Int { switch v { case .fine: 0; case .unsure: 1; case .ask: 2; case .never: 3 } }
        return n(b) > n(a) ? b : a
    }

    /// Shortcuts that are for the whole Mac out of sight, but fine for an app the user has in front of them: put this window in the Dock.
    private static func isTheirs(_ text: String) -> Bool { let k = keys(text); return k.key == "m" && k.mods == ["cmd"] }

    /// `theirs`: the user's own app, in front of them.
    /// `app`: in a Mac app, where a click or key on something unknown is not taken as harmless. `place` is its name.
    package static func judge(_ a: Action, _ seen: Control?, app: Bool = false, theirs: Bool = false, place: String = "") -> Verdict {
        let v = rule(a, seen, app: app, theirs: theirs, place: place)
        guard app, theirs else { return v }
        // The user's own work is at stake here, and not a copy of it.
        let name = Words.plain(seen?.name ?? ""), isField = seen?.role == "field", isReturn = a.kind == "key" && keys(a.text ?? "").key == "return" || ["type", "set"].contains(a.kind) && a.text?.contains(where: \.isNewline) == true
        let pressed: [String] = switch a.kind {
        case "menu", "right_click": Menus.parts(a.text ?? "")
        case "set": seen?.role == "menu button" ? [a.text ?? ""] : isReturn ? [seen?.submits ?? ""] : []
        case "click", "double_click": isField ? [] : [name]
        case "key", "type": (isReturn ? [seen?.submits ?? ""] : []) + (isField ? [] : [name])
        default: []
        }
        return pressed.compactMap { p in inTheirApps.first { has(p.trimmingCharacters(in: .whitespacesAndNewlines), $0.1) }.map { Verdict.ask($0.0) } }.reduce(a.kind == "drag" ? stricter(v, .unsure(.other)) : v, stricter)
    }
    private static let inTheirApps: [(Kind, String)] = [
        (.delete, #"\bmove\b.{0,60}\bto (the )?(trash|bin|junk)\b|^(delete|erase)\b|^in all accounts|^(trash|bin|junk|papierkorb|corbeille)$"#),
        (.other, #"^(don.?t (save|keep)|close (without|anyway|and discard)|quit (anyway|without)|discard|revert\b|force (quit|close)|nicht (sichern|speichern)|ne pas enregistrer|no guardar|non salvare|open with$)"#),
        (.send, #"^air ?drop\b"#),
        (.release, #"^(commit (and|&) )?push\b"#),
    ]
    /// What something in the user's own app is dropped on.
    static func drop(on text: String) -> Verdict { has(text, #"\b(trash|bin|junk|spam|deleted|papierkorb|corbeille)\b"#) ? .ask(.delete) : .unsure(.other) }
    /// Whether a step opens what is chosen in the Finder.
    static func opens(_ a: Action) -> Bool {
        let k = keys(a.text ?? "")
        return a.kind == "double_click" || a.kind == "key" && k.mods.contains("cmd") && ["o", "down"].contains(k.key) || ["menu", "right_click"].contains(a.kind) && has(a.text ?? "", #"(^|> *)open\b"#)
    }
    /// A program that is opened there runs with everything the user may do.
    static func start(_ text: String) -> Verdict {
        has(text, #"\.(app|command|tool|terminal|pkg|mpkg|dmg|scptd?|applescript|workflow|action|shortcut|sh|zsh|bash|py|rb|pl|jar|prefpane|mobileconfig|webloc|inetloc|fileloc|url)\b|\b(application|unix executable|installer|disk image|script)\b"#) ? .ask(.install) : .unsure(.install)
    }
    private static func rule(_ a: Action, _ seen: Control?, app: Bool, theirs: Bool, place: String) -> Verdict {
        let c = seen.map { var c = $0; (c.name, c.around, c.submits) = (Words.plain(c.name), Words.plain(c.around), c.submits.map(Words.plain)); return c }
        if app {
            if a.kind == "key", !keys(a.text ?? "").isKnown { return shortcut(a.text ?? "", c, theirs: theirs)! }
            if theirs, a.kind == "key", case let k = keys(a.text ?? ""), k.key == "q", k.mods == ["cmd"] { return .never("use the tool app with quit for that, and only when the user has asked for it") }
            // "Delete > All" says in the middle what it does.
            if a.kind == "menu" { let way = Menus.parts(a.text ?? ""); return way.dropFirst(way.count > 1 ? 1 : 0).map { press($0, role: "menu item") }.reduce(.fine, stricter) }
            if a.kind == "key", isForTheMac(a.text ?? ""), !(theirs && isTheirs(a.text ?? "")) { return .never("that shortcut is for the whole Mac or the user's Dock, and not for this app") }
            // Keys type as well. All that is left there is to go somewhere else.
            if a.kind == "key", let c, c.secret || c.card, !onlyMoves(a.text ?? "") {
                return .never(c.secret ? "signing in is up to the user, and a password field has the keyboard" : "a field for card or bank details has the keyboard, and those are off limits")
            }
            if ["type", "set"].contains(a.kind), holdsKeys(a.text ?? "") { return .never("there is a character in it that is a key and no text, such as Enter or Escape. Leave it out, and use key for a key") }
            if isStudio(place), let v = studio(a, c) { return v }
            // The menu that opens holds commands.
            if a.kind == "right_click" { return a.text.map { press($0, role: "menu item") } ?? .fine }
            if a.kind == "set", c?.role == "menu button" { return press(a.text ?? "", role: "menu item") }
            // With another key held, Return can still press what it presses alone.
            if a.kind == "key", let v = shortcut(a.text ?? "", c, theirs: theirs) { return c != nil && keys(a.text ?? "").key == "return" ? stricter(v, rule(Action(["do": "key", "text": "return"]), seen, app: app, theirs: theirs, place: place)) : v }
            // By its number, a window is only brought to the front.
            let isUnknown = c == nil || ["", "window"].contains(c!.role) && (c!.name == "" || theirs) && !(theirs && a.kind == "click" && a.id != nil && c!.role == "window")
            var typed = Verdict.fine
            // A picture or a box can be named "Send" as well.
            if isUnknown, ["click", "double_click", "drag"].contains(a.kind) { return stricter(.unsure(.other), c?.role == "" ? press(c!.name, role: "", around: c!.around, language: c!.language) : .fine) }
            if isUnknown, a.kind == "key", keys(a.text ?? "").key == "space" { return .unsure(.other) }
            if a.kind == "type", let t = a.text, c?.secret != true, c?.card != true {
                // Both of these are keys that do something outside of a text.
                if t.contains("\t") { return .never("a tab moves on to the next field, so what follows would go there. Use set for a text with tabs, or key tab and then look") }
                if t.contains(" "), c?.role != "field" { typed = isUnknown ? .unsure(.other) : press(c!.name, role: c!.role, around: c!.around, language: c!.language) }
            }
            // A new line is Return, and that presses the button the dialog or window has for it. What a long text is set to is typed as well.
            if ["type", "set"].contains(a.kind), a.text?.contains(where: \.isNewline) == true, c?.secret != true, c?.card != true {
                // A letter with paragraphs is only text. In a chat its first line would be sent.
                let v: Verdict = c.map { c in c.message && (a.kind == "type" || chats.contains(place.lowercased())) ? .ask(.send) : submits(c) } ?? .unsure(.send)
                typed = stricter(typed, v)
                // On a button or a link it is the key itself that presses it.
                if a.kind == "type", c?.role != "field" { typed = stricter(typed, rule(Action(["do": "key", "text": "return"]), seen, app: app, theirs: theirs, place: place)) }
            }
            if typed != .fine { return typed }
        }
        guard let c else { return .fine }
        switch a.kind {
        case "set", "type":
            if c.secret { return .never("this field is for a password, and those are off limits: the user has to sign in themselves") }
            if c.card { return .never("this field is for card or bank details, and those are off limits") }
            if a.kind == "set", c.role == "checkbox" || c.role == "switch" { return ["off", "false", "no", "0", "unchecked"].contains((a.text ?? "").lowercased()) ? .fine : press(c.name, role: c.role, around: c.around, language: c.language) }
            if a.kind == "type", a.text?.contains(where: \.isNewline) == true, c.message { return .ask(.send) } // Return sends in most chats
            return .fine
        case "click", "double_click":
            return c.role == "dialog" ? dialog(c.name) : press(c.name, role: c.role, around: c.around, language: c.language)
        case "key":
            let k = keys(a.text ?? "").key
            guard k == "return" || k == "space" else { return .fine }
            if c.role == "dialog" { return dialog(c.name) }
            if k != "space", c.secret { return .never("signing in is up to the user") }
            // In an app Return presses the window's own button, whatever else has the keyboard.
            // In a field for a message Return sends it all the same, also where that button only may send something.
            if app, k != "space", case let v = submits(c), v != .fine { return c.message ? stricter(v, .ask(.send)) : v }
            if ["button", "link", "clickable", "menuitem", "menu item", "tab"].contains(c.role) { return press(c.name, role: c.role, around: c.around, language: c.language) }
            if k == "space" { return ["checkbox", "switch"].contains(c.role) ? press(c.name, role: c.role) : .fine }
            if c.message { return .ask(.send) }
            return submits(c)
        default: return .fine
        }
    }
}
