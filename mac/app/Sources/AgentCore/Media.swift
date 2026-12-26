import AppKit
import CoreAudio

/// The play, next and previous keys of the keyboard. macOS gives them to whatever was playing last: music, or a video in the browser. Pressing them for
/// the user needs macOS's permission. What is playing can't be read, only which players make a sound right now.
package enum Media: String, Sendable, CaseIterable {
    case play, pause, next, previous

    /// NX_KEYTYPE_PLAY, _NEXT and _PREVIOUS.
    private var key: Int { switch self { case .play, .pause: 16; case .next: 17; case .previous: 18 } }
    private func press() {
        for down in [true, false] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: down ? 0xA00 : 0xB00), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | (down ? 0xA : 0xB) << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    struct NotPaused: Error { let text: String }
    package static let nothing = "I pressed play, but nothing started."
    /// What was done, in words for the user, and only what is true. `sounding` tells which players make a sound, and `press` presses the key.
    @MainActor static func run(_ m: Media, sounding: () async -> Set<pid_t>, press: () -> Void, within limit: Double = 3) async throws -> String {
        let before = await sounding()
        func wait(_ done: (Set<pid_t>) -> Bool) async throws -> Bool {
            let end = Date().addingTimeInterval(limit)
            repeat { try await Task.sleep(for: .milliseconds(30)); if done(await sounding()) { return true } } while Date() < end
            return false
        }
        switch m {
        case .pause:
            // It is the same key as play, and would start something.
            if before.isEmpty { return "Nothing is playing right now." }
            press()
            var isWrong = false
            if try await wait({ isWrong = !$0.subtracting(before).isEmpty; return isWrong || $0.isEmpty }), !isWrong { return "Paused." }
            if isWrong { press(); throw NotPaused(text: "That didn’t work: the pause key went to another player, so I took it back.") }
            // Some keep their sound open for a while after it, so this is no failure.
            return "I pressed pause, but I can still hear something playing."
        case .play:
            if !before.isEmpty { return "It’s playing already." }
            press()
            return try await wait { !$0.isEmpty } ? "Playing." : nothing
        case .next, .previous:
            press()
            return m == .next ? "I pressed “next” for what is playing." : "I pressed “previous” for what is playing."
        }
    }
    @MainActor package func run() async throws -> String {
        guard Access.isAllowed else { throw Missing(.accessibility) }
        return try await Self.run(self, sounding: { await Task.detached { Self.players() }.value }, press: press)
    }

    package static func isSilent() async -> Bool { await Task.detached { players().isEmpty }.value }

    /// Players and browsers, with the processes of theirs that make the sound. Calls and games keep their sound open all the time and don't count.
    private static let names = ["com.apple.Music", "com.apple.podcasts", "com.apple.TV", "com.apple.QuickTimePlayerX", "com.apple.Safari", "com.apple.WebKit", "com.spotify.", "com.google.Chrome", "org.chromium.", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.",
                                "org.mozilla.", "com.operasoftware.", "com.vivaldi.", "app.zen-browser.", "org.videolan.vlc", "com.colliderli.iina", "com.tidal.", "com.amazon.music", "com.deezer.", "com.soundcloud.", "com.plexapp.", "tv.plex.", "com.netflix.", "io.mpv"]
    /// Which of them are heard right now. This only reads what macOS says, and opens no device.
    static func players() -> Set<pid_t> {
        func read<T>(_ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ value: T) -> T? {
            var at = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size = UInt32(MemoryLayout<T>.size), v = value
            return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(id, &at, 0, nil, &size, $0) } == noErr ? v : nil
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &at, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &at, 0, nil, &size, &ids) == noErr else { return [] }
        return Set(ids.compactMap { id -> pid_t? in
            guard read(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1, let p = read(id, kAudioProcessPropertyPID, pid_t(0)), p != getpid(),
                  let n = read(id, kAudioProcessPropertyBundleID, nil as Unmanaged<CFString>?)??.takeRetainedValue() as String?, names.contains(where: n.hasPrefix) else { return nil }
            return p
        })
    }
}
