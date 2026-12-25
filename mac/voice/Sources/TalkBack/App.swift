import AppKit
import os
import PhononTTS
import Security
import TalkCore

enum Settings {
    static var voice: String { get { UserDefaults.standard.string(forKey: "voice") ?? "Harper" } set { UserDefaults.standard.set(newValue, forKey: "voice") } }
    static var askHaiku: Bool { get { UserDefaults.standard.object(forKey: "askHaiku") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "askHaiku") } }
    /// With several people. Off: it answers everything, as with one.
    static var onlyWhenSpokenTo: Bool { get { UserDefaults.standard.object(forKey: "onlyWhenSpokenTo") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "onlyWhenSpokenTo") } }
    /// In a group Haiku also tells who is spoken to. Off at first: then only what is taken as meant for it goes online.
    static var closerLook: Bool { get { UserDefaults.standard.bool(forKey: "closerLook") } set { UserDefaults.standard.set(newValue, forKey: "closerLook") } }
    /// Spoken tasks go to Understudy, always when this is its voice. Only the app itself reads this; see `UnderstudyLink`.
    static var spokenTasks: Bool { get { App.isInside || UserDefaults.standard.bool(forKey: "spokenTasks") } set { UserDefaults.standard.set(newValue, forKey: "spokenTasks") } }
    static var saveTranscripts: Bool { get { UserDefaults.standard.object(forKey: "saveTranscripts") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "saveTranscripts") } }
    /// Seconds to keep listening after a task or result before ending (15, 30, 60 or 120). Read when needed.
    static var listensFor: Double {
        get { let n = UserDefaults.standard.integer(forKey: "listensFor"); return KeepListening.choices.contains(n) ? Double(n) : KeepListening.defaultSeconds }
        set { UserDefaults.standard.set(Int(newValue), forKey: "listensFor") }
    }
    /// Never inside Understudy, where nothing can switch it on or off.
    static var saveSound: Bool { get { !App.isInside && UserDefaults.standard.bool(forKey: "saveSound") } set { UserDefaults.standard.set(newValue, forKey: "saveSound") } }
}

@_silgen_name("csops") private func csops(_ pid: pid_t, _ what: UInt32, _ into: UnsafeMutableRawPointer, _ size: Int) -> Int32

@main enum App {
    /// What the user knows it as: Understudy when it is the voice inside that, or Talk Back.
    static let name = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "Talk Back"
    /// Phonon keeps compiled copies beside its models, so they live in Application Support, not inside the signed app.
    static func models() throws -> URL {
        guard let bundled = Bundle.main.url(forResource: "Models", withExtension: nil) else { throw TalkError("The voice model is missing from the app.") }
        return try PhononModels.install(bundled: bundled)
    }

    /// The voice inside Understudy. It has no window and none of the tests, and only Understudy's own line can start a call. That it is the voice stands in its signature: the
    /// Info.plist of `Bundle.main` can be another one, when a link leads to this program. What can't be read counts as yes, because that allows less.
    static let isInside = info.map { ($0["UnderstudyVoice"] as? Int ?? 0) > 3 } ?? true
    /// The code of the VoiceEngine that came with this app. The build writes it down.
    static let voiceEngine = info?["VoiceEngineCode"] as? String
    private static let info: [String: Any]? = {
        var me: SecCode?, fixed: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &fixed) == errSecSuccess, let fixed, SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [CFString: Any])?[kSecCodeInfoPList] as? [String: Any]
    }()
    /// The fingerprint of the signed code a process runs, as macOS keeps it for the running program. Whatever happens to its file meanwhile doesn't change it.
    static func code(_ pid: pid_t) -> String? {
        var state: UInt32 = 0, code = [UInt8](repeating: 0, count: 20)
        guard csops(pid, 0 /* CS_OPS_STATUS */, &state, 4) == 0, state & 1 /* CS_VALID */ != 0, state & 0x1000_0000 /* CS_DEBUGGED */ == 0, csops(pid, 5 /* CS_OPS_CDHASH */, &code, 20) == 0 else { return nil }
        return code.map { String(format: "%02x", $0) }.joined()
    }
    /// Whether a process runs this very program.
    static func isOwn(_ pid: pid_t) -> Bool { path(pid) != nil && path(pid) == path(getpid()) && code(pid) != nil && code(pid) == code(getpid()) }
    static func path(_ pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: 4096); guard proc_pidpath(pid, &path, 4096) > 0 else { return nil }
        return path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    static func main() {
        signal(SIGPIPE, SIG_IGN)        // a helper that is gone mustn't take the app along
        let args = Array(CommandLine.arguments.dropFirst())
        #if !MIC_TESTS      // Built only for a test, see scripts/build.sh: any program could start such a mode, and listen with this app's permission.
        if ["--call", "--start", "--sound-check"].contains(args.first) { print("This app has no test modes that use the microphone."); exit(1) }
        #endif
        if isInside, !Voice.isOn, !["--engine", "--status", "--set-key"].contains(args.first) { print("This is the voice of Understudy, which starts it by itself."); exit(1) }
        switch args.first {
        case "--voice": if Voice.isOn { Voice.run() }; exit(1)
        case "--status": Voice.status()
        case "--simulate":
            setvbuf(stdout, nil, _IOLBF, 0)
            Task { do { try await Simulation.run(Array(args.dropFirst())); exit(0) } catch { print("failed: \(error)"); exit(1) } }
            dispatchMain()
        #if MIC_TESTS
        case "--sound-check":
            setvbuf(stdout, nil, _IOLBF, 0)
            MainActor.assumeIsolated {
                let a = NSApplication.shared, sign = CallSign(end: { exit(1) }, open: {}); a.setActivationPolicy(.accessory)
                Task { sign.show(true); if args.contains("off") { await SoundCheck.offCheck() } else if args.contains("rest") { await SoundCheck.restCheck() } else { await SoundCheck.run() }; exit(0) }; a.run()
            }
        #endif
        case "--picture":       // draws the window and the settings into a folder without showing them, to check the layout
            MainActor.assumeIsolated { _ = NSApplication.shared; TalkWindow.picture(into: URL(fileURLWithPath: args[1])) }
        #if MIC_TESTS
        case "--call":          // --call FOLDER SECONDS: a real call without the window, with its transcript and sound in FOLDER. See the README.
            setvbuf(stdout, nil, _IOLBF, 0)
            Task { @MainActor in await SoundCheck.call(URL(fileURLWithPath: args[1]), seconds: Double(args[2]) ?? 30); exit(0) }
            dispatchMain()
        #endif
        case "--engine":        // the other half of `Call`
            Task { await Engine.run(test: args.count > 1 ? URL(fileURLWithPath: args[1]) : nil, sound: args.count > 2 ? URL(fileURLWithPath: args[2]) : nil) }
            dispatchMain()
        case "--set-key":       // the key comes in through standard input, so it never shows up in a process list
            let ok = KeyStore.save(String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? "")
            print(ok ? "saved" : "couldn't save"); exit(ok ? 0 : 1)
        default:                // --box FOLDER WAV: waits for a private Understudy to ask for a call, like the app that the user's key has opened. See the README.
            // Opened for the user's key: no window and no icon in the Dock. Decided before macOS shows anything.
            let box = args.first == "--box" && args.count > 2, unseen = box || args.isEmpty && UnderstudyLink.isAwaited(UnderstudyLink.socket)
            MainActor.assumeIsolated { let a = NSApplication.shared, d = AppDelegate(unseen: unseen, test: box ? (URL(fileURLWithPath: args[1]), URL(fileURLWithPath: args[2])) : nil); a.delegate = d; a.setActivationPolicy(unseen ? .accessory : .regular); withExtendedLifetime(d) { a.run() } }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let unseen: Bool, test: (URL, URL)?
    private var window: TalkWindow?, calls: Calls!
    init(unseen: Bool, test: (URL, URL)?) { self.unseen = unseen; self.test = test }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.mainMenu = menu(); calls = Calls(test: test.map { (folder: $0.0, sound: $0.1) }, open: { [weak self] in self?.open() })
        if unseen { return }
        open()
        #if MIC_TESTS
        // --start FOLDER SECONDS: starts a call by itself, for tests, and ends it after that time.
        let args = CommandLine.arguments; if args.count > 3, args[1] == "--start" { window?.test(URL(fileURLWithPath: args[2]), seconds: Double(args[3]) ?? 30) }
        #endif
    }
    private func open() {
        if window == nil { window = TalkWindow(calls) }
        NSApp.setActivationPolicy(.regular); window?.makeKeyAndOrderFront(nil); NSApp.activate()
    }
    /// Opened again while it runs: by the user, or by Understudy for the key because the line was down.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows { return true }
        // While there is a line, Understudy would have used that, and asking on a second one would end the first, and a call with it.
        if !calls.isConnected, UnderstudyLink.isAwaited(UnderstudyLink.socket) { calls.reconnect() } else { open() }
        return false
    }

    /// Quitting or closing the window in a call ends the call first, so its transcript is complete.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let work = calls.finish() else { return .terminateNow }
        Task { await work.value; NSApp.reply(toApplicationShouldTerminate: true) }; return .terminateLater
    }
    /// A call from the user's key goes on without the window; Understudy shows it.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { if calls.isAsked { NSApp.setActivationPolicy(.accessory); return false }; return true }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: title); m.items = items; i.submenu = m; bar.addItem(i) }
        func item(_ t: String, _ a: Selector?, _ k: String) -> NSMenuItem { NSMenuItem(title: t, action: a, keyEquivalent: k) }
        add("Talk Back", [item("Settings…", #selector(TalkWindow.openSettings), ","), item("Show Transcripts", #selector(TalkWindow.showTranscripts), "t"), .separator(), item("Hide Talk Back", #selector(NSApplication.hide), "h"), item("Quit Talk Back", #selector(NSApplication.terminate), "q")])
        add("Edit", [item("Cut", #selector(NSText.cut), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste), "v"), item("Select All", #selector(NSText.selectAll), "a")])
        add("Window", [item("Close", #selector(NSWindow.performClose), "w"), item("Minimize", #selector(NSWindow.performMiniaturize), "m")])
        return bar
    }
}

/// For lines that hold only times and nothing of a call. macOS hides the text of everything written with `NSLog`, and these have to be readable afterwards (../bench/voice/last_call.sh).
func logTimes(_ format: String, _ values: any CVarArg...) {
    let text = String(format: format, arguments: values); os.Logger(subsystem: "dev.understudy.voice", category: "times").notice("\(text, privacy: .public)")
}
