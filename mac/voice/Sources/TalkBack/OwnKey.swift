import AppKit
import Carbon.HIToolbox
import TalkCore

/// Sees for itself that the user presses Understudy's shortcut, so that a program posing as Understudy can't switch the microphone on by itself. macOS tells every app about a
/// shortcut that has asked for it, without any permission; the press still belongs to Understudy, and nothing starts here because of it alone. A press that isn't seen that way, because
/// this app was opened only then, still counts if macOS says that keys were pressed at that moment.
@MainActor final class OwnKey {
    private var key: EventHotKeyRef?, handler: EventHandlerRef?, shortcut = "", pressed: Date?, startCounts = true
    /// macOS has told this app about the shortcut before, so it will again, and nothing less counts.
    private var isTold = false, deafUntil = Date.distantPast


    /// Whether it was pressed just now. Waits a moment, because Understudy may be told first. One press is good for one call.
    func wasPressed() async -> Bool {
        watch()
        for _ in 0..<35 {
            if let p = pressed, p.timeIntervalSinceNow > -6 { forget(); return true }
            let opened = Self.age
            if startCounts, opened < 10, now(opened) { startCounts = false; forget(); return true }
            if !isTold, now(0) { forget(); return true }
            try? await Task.sleep(for: .milliseconds(20)); if Task.isCancelled { return false }
        }
        NSLog("Talk Back: asked to listen, but the user didn't press \(shortcut) (last key \(Int(Self.since(.keyDown))) s ago)"); return false
    }
    /// The press has had its effect, or was for ending a call. News of the same press may still be on its way.
    func forget() { pressed = nil; deafUntil = Date(timeIntervalSinceNow: 0.3) }
    /// Understudy is gone, so its shortcut belongs to other apps again.
    func leave() { if let key { UnregisterEventHotKey(key) }; key = nil; shortcut = ""; isTold = false }

    private func now(_ opened: Double) -> Bool {
        KeyProof.fits(opened: opened, key: Self.since(.keyDown), modifier: Self.since(.flagsChanged), modifierIsDown: !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: [.maskAlternate, .maskCommand, .maskControl]))
    }
    private static func since(_ t: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: t) }
    /// Seconds since this process began.
    private static var age: Double {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()], p = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&name, 4, &p, &size, nil, 0) == 0 else { return .infinity }
        let t = p.kp_proc.p_starttime; return Date().timeIntervalSince1970 - Double(t.tv_sec) - Double(t.tv_usec) / 1e6
    }

    /// Asks macOS for the shortcut that Understudy has now. For as long as it is there.
    func watch() {
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Understudy/settings.json")
        let set = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any])?["shortcut"] as? String ?? KeyProof.usual
        guard set != shortcut, KeyProof.known.contains(set) else { return }
        leave(); shortcut = set
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, e, me in
                // What a program presses carries its number.
                let press: CGEvent? = e.flatMap(CopyEventCGEvent)?.takeRetainedValue()
                MainActor.assumeIsolated {
                    let own = Unmanaged<OwnKey>.fromOpaque(me!).takeUnretainedValue(); own.isTold = true
                    if let press, press.getIntegerValueField(.eventSourceUnixProcessID) == 0, Date() > own.deafUntil { own.pressed = Date() }
                }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let parts = set.split(separator: "+").map(String.init), code = parts.last == "return" ? kVK_Return : kVK_Space
        let mods = parts.dropLast().reduce(0) { $0 | (["option": optionKey, "shift": shiftKey, "command": cmdKey, "control": controlKey][$1] ?? 0) }
        if RegisterEventHotKey(UInt32(code), UInt32(mods), EventHotKeyID(signature: 0x5442_4B59, id: 1), GetApplicationEventTarget(), 0, &key) != noErr { key = nil; NSLog("Talk Back: can't watch \(set)") }
    }
}
