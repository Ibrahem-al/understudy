import AppKit
import AudioToolbox
import CoreAudio

/// The few things of the Mac itself that change when the user asks: how loud it is, how bright, and dark mode. All of them can be put back in a second. Everything else
/// in System Settings is only opened for them.
package enum Knob: Equatable, Sendable {
    /// In percent of the whole.
    package enum To: Equatable, Sendable { case at(Int), by(Int), on, off }
    case volume(To), brightness(To), dark(Bool)

    /// What a model asked for: `to` is a number, "up", "down", "on" or "off".
    package init?(_ what: String, _ to: String) {
        let t = to.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " %").union(.whitespaces)), n = Int(t).map { min(max($0, 0), 100) }
        let way: To? = t.hasPrefix("+") || t.hasPrefix("-") ? Int(t).map { .by(min(max($0, -100), 100)) } : n.map { .at($0) } ?? ["up": .by(Self.step), "down": .by(-Self.step), "on": .on, "off": .off][t]
        guard let way else { return nil }
        switch (what, way) {
        case ("volume", _): self = .volume(way)
        case ("mute", .on): self = .volume(.off)
        case ("mute", .off): self = .volume(.on)
        case ("brightness", .at), ("brightness", .by): self = .brightness(way)
        case ("dark_mode", .on): self = .dark(true)
        case ("dark_mode", .off): self = .dark(false)
        default: return nil
        }
    }
    /// Two presses of the key.
    static let step = 12
    /// Whether the user has said anything about it. A page has no business in how loud it is here.
    func isMeant(in goal: String) -> Bool {
        let words = switch self {
        case .volume: "volume|sounds?|audio|loud(er|ly)?|quiet(er|ly)?|(un)?mute|silen(t|ce)|hear|noise|speakers?|music|(turn|lower|raise|bring) (it|that|this)"
        case .brightness: "bright(er|ness|en)?|dark(er|ness)?|dim(mer)?|screen|display|glare"
        case .dark: "dark|light|theme|appearance|night"
        }
        return !Words.matches(#"\b("# + words + #")\b"#, goal).isEmpty
    }
}
extension Words {
    /// "Turn it up a bit", "set the volume to 30", "dark mode on". `t` is in small letters, without "please" and the like around it.
    static func knob(_ t: String) -> Knob? {
        func all(_ p: String) -> [String]? { matches("^(?:\(p))$", t).first }
        let sound = "(?:(?:the |my |this )?(?:volume|sound|audio)(?: (?:level|of (?:the|my|this) (?:mac|computer|laptop|video|music)|on (?:the|my|this) (?:mac|computer|laptop)))?)", it = "(?:it|this|that|the (?:video|music|song|movie|tv)|\(sound))"
        let screen = "(?:(?:the |my |this )?(?:screen|display|monitor))", light = "(?:(?:the |my )?(?:(?:screen|display) )?brightness(?: of (?:the|my) (?:screen|display))?)"
        let some = "( (?:just )?(?:a (?:little |tiny )?(?:bit|little|touch|notch|tad)|slightly|some|a lot|way|much|all the way|by [0-9]{1,3} ?(?:%|percent)?))?", number = "([0-9]{1,3} ?(?:%|percent)?|half(?: way)?|max(?:imum)?|full|zero|the max(?:imum)?|the minimum|min(?:imum)?)"
        /// How far, from what they have said about it.
        func far(_ s: String) -> Int {
            if let n = matches("[0-9]+", s).first { return min(Int(n[0]) ?? Knob.step, 100) }
            return s.contains("all the way") ? 100 : s.contains("a lot") || s.contains("way") || s.contains("much") ? 25 : s.isEmpty || s.contains("some") ? Knob.step : 6
        }
        func at(_ s: String) -> Int { matches("[0-9]+", s).first.flatMap { Int($0[0]) }.map { min($0, 100) } ?? (s.hasPrefix("half") ? 50 : s.contains("max") || s.contains("full") ? 100 : 0) }
        func signed(_ s: String, _ down: Bool) -> Knob.To { .by(down ? -far(s) : far(s)) }

        if all("(?:mute|silence)(?: \(it)| (?:the |my |this )?(?:mac|computer|laptop))?|(?:turn|switch) (?:off \(sound)|\(sound) off)|(?:sound|volume|audio) off") != nil { return .volume(.off) }
        if all("unmute(?: \(it)| (?:the |my |this )?(?:mac|computer|laptop))?|(?:turn|switch) (?:(?:back )?on \(sound)|\(sound) (?:back )?on)|(?:sound|volume|audio) on") != nil { return .volume(.on) }
        if let m = all("(?:(?:set|turn|put|change|make|bring|get) )?\(sound)(?: (?:up|down))? (?:to|at) \(number)|volume \(number)") { return .volume(.at(at(m[1] + m[2]))) }
        if let m = all("(?:turn|crank|bring|put) (?:\(it)(?: back)? (up|down)|(up|down) \(it))\(some)") { return .volume(signed(m[3], (m[1] + m[2]) == "down")) }
        if let m = all("(?:turn|crank|bring|put) \(it) all the way (up|down)") { return .volume(.by(m[1] == "down" ? -100 : 100)) }
        if let m = all("(?:volume|sound|audio) (up|down)\(some)") { return .volume(signed(m[2], m[1] == "down")) }
        if let m = all("(increase|raise|decrease|lower|reduce) \(sound)\(some)") { return .volume(signed(m[2], ["decrease", "lower", "reduce"].contains(m[1]))) }
        if let m = all("(?:make \(it) )?((?:a (?:little |tiny )?(?:bit |little )?|much |way )?)(louder|quieter|softer)") { return .volume(signed(m[1].trimmingCharacters(in: .whitespaces), m[2] != "louder")) }

        if let m = all("(?:(?:set|turn|put|change|make|bring|get) )?\(light)(?: (?:up|down))? (?:to|at) \(number)") { return .brightness(.at(at(m[1]))) }
        if let m = all("(?:turn|bring|put) (?:\(light)(?: back)? (up|down)|(up|down) \(light))\(some)") { return .brightness(signed(m[3], (m[1] + m[2]) == "down")) }
        if let m = all("brightness (up|down)\(some)") { return .brightness(signed(m[2], m[1] == "down")) }
        if let m = all("(increase|raise|decrease|lower|reduce) \(light)\(some)") { return .brightness(signed(m[2], ["decrease", "lower", "reduce"].contains(m[1]))) }
        if let m = all("make \(screen) ((?:a (?:little |tiny )?(?:bit |little )?|much |way )?)(brighter|darker|dimmer)|(brighten|dim) \(screen)\(some)") { return .brightness(signed((m[1] + m[4]).trimmingCharacters(in: .whitespaces), ["darker", "dimmer", "dim"].contains(m[2] + m[3]))) }

        let on = "(?:(?:turn|switch) on|enable|activate|use|(?:switch|change|go|put it|set it) (?:back )?(?:to|in|into))", off = "(?:(?:turn|switch) off|disable|deactivate|get out of)", of = "(?: (?:on|for) (?:the|my|this) (?:mac|computer|laptop))?"
        if all("(?:\(on) )?(?:the )?dark (?:mode|theme)(?: on)?\(of)|(?:turn|switch) (?:the )?dark (?:mode|theme) (?:back )?on\(of)|\(off) (?:the )?light (?:mode|theme)\(of)") != nil { return .dark(true) }
        if all("(?:\(on) )?(?:the )?light (?:mode|theme)(?: on)?\(of)|(?:turn|switch) (?:the )?dark (?:mode|theme) (?:back )?off\(of)|dark mode off|\(off) (?:the )?dark (?:mode|theme)\(of)") != nil { return .dark(false) }
        return nil
    }
    /// "Open the Wi-Fi settings".
    static func settings(_ t: String) -> SettingsPage? {
        let go = "(?:open up|open|show me|show|pull up|bring up|go to|take me to|get me to)", app = "(?: (?:in|on|of|from) (?:the )?(?:system settings|system preferences|settings|(?:my|this|the) mac|(?:my|this|the) computer))?"
        guard let m = matches("^\(go) (?:up )?(?:the |my )?(.+?) (?:settings|preferences|settings page)\(app)$|^\(go) (?:the )?(?:settings|preferences) (?:for|of) (?:the |my )?(.+?)$", t).first, !["system", "mac", "the"].contains(m[1]) else { return nil }
        return SettingsPage(named: m[1] + m[2])
    }
}

@MainActor
package struct Knobs {
    /// Between 0 and 1. nil when what plays the sound has no volume of its own, such as a monitor.
    var volume: () -> (level: Double, isMuted: Bool)?, setVolume: (_ level: Double?, _ isMuted: Bool?) -> Bool
    /// nil for a screen that can't be changed from here.
    var brightness: () -> Double?, setBrightness: (Double) -> Bool
    var isDark: () -> Bool, setDark: (Bool) -> Bool
    /// What works on this Mac, for the voice.
    package var names: [String] { ["volume"] + (brightness() == nil ? [] : ["brightness"]) + ["dark"] }

    /// Does it and says how it is now, in words for the user. nil when it didn't work.
    package func turn(_ k: Knob) -> (isDone: Bool, text: String) {
        func percent(_ d: Double) -> Int { Int((d * 100).rounded()) }
        func after(_ now: Double, _ to: Knob.To) -> Double { switch to { case .at(let n): Double(n) / 100; case .by(let n): min(max(now + Double(n) / 100, 0), 1); case .on, .off: now } }
        switch k {
        case .volume(let to):
            guard let now = volume() else { return (false, "What plays the sound has its own volume, and I can’t change that from here.") }
            // Turned down it stays off if it was, and turned up or set to something it is heard again.
            let isHeard = switch to { case .on: true; case .off: false; case .at(let n), .by(let n): n > 0 }
            // A sound that is on at nothing isn't what "on" means.
            let new: Double? = switch to { case .off: nil; case .on: now.level < 0.01 ? 0.3 : nil; case .at, .by: after(now.level, to) }
            guard setVolume(new, to == .off ? true : now.isMuted && isHeard ? false : nil), let then = volume() else { return (false, "The volume didn’t change.") }
            let isOff = then.isMuted || percent(then.level) == 0
            return (isOff != isHeard || to != .off && !isHeard, isOff ? "The sound is off." : "The volume is at \(percent(then.level)) percent.")
        case .brightness(let to):
            guard let now = brightness() else { return (false, "I can’t change the brightness of this screen from here.") }
            // Never quite dark, or they couldn't see how to undo it.
            guard setBrightness(max(after(now, to), 0.05)), let then = brightness() else { return (false, "The brightness didn’t change.") }
            return (true, "The brightness is at \(percent(then)) percent.")
        case .dark(let on):
            if isDark() == on { return (true, "Dark mode is \(on ? "on" : "off") already.") }
            guard setDark(on) else { return (false, "Dark mode didn’t change.") }
            return (true, "Dark mode is \(on ? "on" : "off").")
        }
    }

    // MARK: The real ones

    /// None of these needs a permission. For the screen and dark mode macOS has nothing public that works without one, so they are looked up, and missing if they are gone.
    package static let real = Knobs(volume: { Sound.now() }, setVolume: { Sound.set($0, $1) }, brightness: { Screen.now() }, setBrightness: { Screen.set($0) }, isDark: { Theme.isDark() }, setDark: { Theme.set($0) })

    /// For a private copy and for tests: nothing on this Mac changes.
    package static func pretend(_ level: Double = 0.5, isMuted: Bool = false, light: Double? = 0.5, isDark: Bool = false, _ did: @escaping (String) -> Void = { _ in }) -> Knobs {
        var (v, m, b, d) = (level, isMuted, light, isDark)
        return Knobs(volume: { (v, m) }, setVolume: { v = $0 ?? v; m = $1 ?? m; did("volume \(v) \(m)"); return true }, brightness: { b }, setBrightness: { b = $0; did("brightness \($0)"); return true }, isDark: { d }, setDark: { d = $0; did("dark \($0)"); return true })
    }

    private enum Sound {
        static func device() -> AudioObjectID? {
            var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), d = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
            return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &at, 0, nil, &size, &d) == noErr && d != 0 ? d : nil
        }
        private static func at(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain) }
        private static let main = kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mute = kAudioDevicePropertyMute
        private static func canSet(_ d: AudioObjectID, _ s: AudioObjectPropertySelector) -> Bool { var a = at(s), can = DarwinBoolean(false); return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &can) == noErr && can.boolValue }
        static func now() -> (level: Double, isMuted: Bool)? {
            guard let d = device(), canSet(d, main) else { return nil }
            var a = at(main), v = Float32(0), size = UInt32(MemoryLayout<Float32>.size), b = at(mute), m = UInt32(0), other = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr else { return nil }
            return (Double(v), canSet(d, mute) && AudioObjectGetPropertyData(d, &b, 0, nil, &other, &m) == noErr && m != 0)
        }
        static func set(_ level: Double?, _ isMuted: Bool?) -> Bool {
            guard let d = device() else { return false }
            var isDone = true
            if let level { var a = at(main), v = Float32(level); isDone = AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr }
            if let isMuted {
                // Some headphones can't be switched off, only turned down.
                if canSet(d, mute) { var a = at(mute), m = UInt32(isMuted ? 1 : 0); isDone = AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) == noErr && isDone }
                else if isMuted { var a = at(main), v = Float32(0); isDone = AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr }
            }
            return isDone
        }
    }
    nonisolated private static func look<T>(_ framework: String, _ name: String, as: T.Type) -> T? {
        dlopen("/System/Library/PrivateFrameworks/\(framework).framework/\(framework)", RTLD_LAZY).flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: T.self) }
    }
    private enum Screen {
        private static let get = look("DisplayServices", "DisplayServicesGetBrightness", as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
        private static let put = look("DisplayServices", "DisplayServicesSetBrightness", as: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
        static func now() -> Double? { var f = Float(-1); return put != nil && get?(CGMainDisplayID(), &f) == 0 && f >= 0 ? Double(f) : nil }
        static func set(_ d: Double) -> Bool { put?(CGMainDisplayID(), Float(d)) == 0 }
    }
    private enum Theme {
        private static let get = look("SkyLight", "SLSGetAppearanceThemeLegacy", as: (@convention(c) () -> Bool).self)
        private static let put = look("SkyLight", "SLSSetAppearanceThemeLegacy", as: (@convention(c) (Bool) -> Void).self)
        static func isDark() -> Bool { get?() ?? (UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark") }
        static func set(_ on: Bool) -> Bool { put?(on); return put != nil && isDark() == on }
    }
}

/// The pages of System Settings that are opened for the user when they ask. What is on them stays up to the user.
package enum SettingsPage: String, CaseIterable, Sendable {
    case wifi, bluetooth, network, vpn, sound, displays, brightness, battery, notifications, focus, appearance, wallpaper, dock, screensaver, keyboard, trackpad, mouse, printers, language, clock, storage, sharing, updates, general, about, siri, spotlight, accessibility, privacy, lockscreen, loginitems, screentime, timemachine, airdrop, accounts

    private var id: String {
        switch self {
        case .wifi: "com.apple.wifi-settings-extension"
        case .bluetooth: "com.apple.BluetoothSettings"
        case .vpn: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension"
        case .displays, .brightness: "com.apple.Displays-Settings.extension"
        case .dock: "com.apple.Desktop-Settings.extension"
        case .wallpaper, .screensaver: "com.apple.Wallpaper-Settings.extension"
        case .printers: "com.apple.Print-Scan-Settings.extension"
        case .language: "com.apple.Localization-Settings.extension"
        case .clock: "com.apple.Date-Time-Settings.extension"
        case .storage: "com.apple.settings.Storage"
        case .updates: "com.apple.Software-Update-Settings.extension"
        case .general: "com.apple.systempreferences.GeneralSettings"
        case .about: "com.apple.SystemProfiler.AboutExtension"
        case .privacy: "com.apple.settings.PrivacySecurity.extension"
        case .lockscreen: "com.apple.Lock-Screen-Settings.extension"
        case .loginitems: "com.apple.LoginItems-Settings.extension"
        case .screentime: "com.apple.Screen-Time-Settings.extension"
        case .timemachine: "com.apple.Time-Machine-Settings.extension"
        case .airdrop: "com.apple.AirDrop-Handoff-Settings.extension"
        case .accounts: "com.apple.Internet-Accounts-Settings.extension"
        default: "com.apple.\(rawValue.prefix(1).uppercased() + rawValue.dropFirst())-Settings.extension"
        }
    }
    package var url: URL { URL(string: "x-apple.systempreferences:" + id)! }
    /// What the user calls it, in small letters and nothing between the words.
    private var others: [String] {
        switch self {
        case .wifi: ["wi-fi", "wireless"]
        case .network: ["internet", "ethernet"]
        case .sound: ["audio", "volume", "speaker", "speakers", "output"]
        case .displays: ["display", "screen", "monitor", "resolution", "night shift"]
        case .battery: ["power", "energy", "charging"]
        case .notifications: ["notification"]
        case .focus: ["do not disturb"]
        case .appearance: ["dark mode", "theme"]
        case .wallpaper: ["background", "desktop picture"]
        case .dock: ["desktop", "desktop and dock", "menu bar", "stage manager", "widgets"]
        case .screensaver: ["screen saver"]
        case .trackpad: ["touchpad"]
        case .printers: ["printer", "printers and scanners", "scanner"]
        case .language: ["language and region", "region"]
        case .clock: ["date and time", "date", "time", "time zone"]
        case .updates: ["software update", "update", "macos update", "software updates"]
        case .privacy: ["privacy and security", "security"]
        case .lockscreen: ["lock screen"]
        case .loginitems: ["login items", "startup", "startup items"]
        case .screentime: ["screen time"]
        case .timemachine: ["time machine", "backup"]
        case .airdrop: ["handoff", "airdrop and handoff"]
        case .accounts: ["internet accounts"]
        default: []
        }
    }
    package init?(named s: String) {
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "&", with: "and").filter { $0.isLetter } }
        let n = plain(s)
        guard !n.isEmpty, let p = Self.allCases.first(where: { p in ([p.rawValue] + p.others).contains { plain($0) == n } }) else { return nil }
        self = p
    }
    /// Whether the user's words are about it, or about settings at all.
    func isMeant(in goal: String) -> Bool {
        // What people say about a thousand other things.
        let names = ([rawValue] + others).filter { !["about", "general", "time", "date", "background", "power", "output", "accounts"].contains($0) }.map(NSRegularExpression.escapedPattern)
        return !Words.matches(#"\b("# + (["settings?", "preferences"] + names + also).joined(separator: "|") + #")\b"#, goal.replacingOccurrences(of: "’", with: "'")).isEmpty
    }
    /// What they speak of when they mean it.
    private var also: [String] {
        switch self {
        case .bluetooth: ["air ?pods?", "headphones?", "earbuds?", "headset", "pair(ing)?"]
        case .storage: ["(disk|free|enough|hard drive) (space|storage)", "(space|storage)\\b.{0,30}\\b(left|free|full)", "how much (space|storage)", "disk", "(is|computer|mac|macbook|laptop|hard drive|drive)('?s)?( almost| nearly)? full", "(out of|low on) (space|storage)"]
        case .wallpaper: ["(desktop|mac|mac's|screen|computer|laptop|my|new|different) background", "background (picture|image|photo|of (my|the) (desktop|screen|mac|computer))"]
        case .battery: ["low power", "power (mode|saving|saver|use|usage|consumption)", "sav(e|ing) power"]
        case .sound: ["(output|input)( device)?", "microphones?", "mic"]
        case .about: ["about (this|my|the) (mac|computer|macbook|laptop)", "(mac ?os|os|system|which|what) version", "version of mac ?os", "serial number", "what mac", "which mac", "how much (ram|memory)"]
        case .clock: ["(date|time) (and|&) (date|time)", "(12|24|twelve|twenty.four).hour", "(my|the) time'?s wrong", "clock", "(wrong|change|set|fix|adjust|correct)( the| my)?( \\w+)? (time|date)", "(time|date) (is |on (my|this|the) (mac|computer|laptop)|shown)"]
        case .accounts: ["(mail|google|icloud|e-?mail|internet|outlook|exchange|my) accounts?", "accounts? (on|of|in) (this|my|the) (mac|computer|laptop)"]
        case .updates: ["up to date", "updates?"]
        default: []
        }
    }
}
