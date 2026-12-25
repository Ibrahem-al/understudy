import AVFoundation
import Foundation
import Security
import Speech
import TalkCore

/// The voice inside Understudy: the same calls, without a window, a menu bar item or a look at the key. Understudy starts this program for the user's key or click and holds the
/// other end of file 3, which no other program can open. See "Version 4" in mac/app/VOICE.md.
enum Voice {
    static let line: Int32 = 3
    static let isOn = Array(CommandLine.arguments.dropFirst()) == ["--voice"]
    @MainActor private static var calls: Calls?

    static func run() -> Never {
        if let why = Peer.refusal(line, privateCopy: UnderstudyLink.isPrivate, starter: true) { NSLog("Talk Back: this isn't Understudy's voice now: \(why)"); exit(1) }
        // The programs of a call must not hold the line open.
        _ = fcntl(line, F_SETFD, FD_CLOEXEC)
        // A private copy can let the call hear a file and keep everything in a folder. Without both of them it never opens the microphone.
        let e = ProcessInfo.processInfo.environment
        let test = UnderstudyLink.isPrivate ? e["VOICE_TEST_FOLDER"].flatMap { f in e["VOICE_TEST_SOUND"].map { (folder: URL(fileURLWithPath: f), sound: URL(fileURLWithPath: $0)) } } : nil
        MainActor.assumeIsolated { calls = Calls(test: test, line: line) }
        dispatchMain()
    }

    /// How loud the user is, from the highest point of the sound, 0 to 1. A quiet room is 0.
    static func loudness(_ peak: Float) -> Double { (Double(min(1, max(0, (20 * log10(max(peak, 0.0001)) + 34) / 28))) * 20).rounded() / 20 }

    /// Prints what this program may use, and never asks for anything. Shows before installing whether everything carries over to a new place.
    static func status() {
        func word(_ s: Int) -> String { ["not asked yet", "restricted", "refused", "allowed"][s] }
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        let own = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Responsible.self)(getpid()) == getpid() }
        print("place: \(Bundle.main.bundlePath)\nname: \(App.name), version \(Bundle.main.infoDictionary?["UnderstudyVoice"] ?? "?")")
        print("counts as a program of its own: \(own.map { $0 ? "yes" : "no, so what follows is about the program that started it" } ?? "can't tell")")
        print("microphone: \(word(AVCaptureDevice.authorizationStatus(for: .audio).rawValue))")
        print("speech recognition: \(["not asked yet", "refused", "restricted", "allowed"][SFSpeechRecognizer.authorizationStatus().rawValue]) (isn't needed)")
        print("saved key: \(KeyStore.isReadable)")
        print("speech model: \(VoiceEngine.parakeet == nil ? "missing" : "there"), voice: \(Settings.voice), transcripts: \(Settings.saveTranscripts ? "kept" : "not kept"), \((try? FileManager.default.contentsOfDirectory(atPath: CallTranscript.standardFolder.path).filter { $0.hasSuffix(".txt") }.count) ?? 0) there")
    }
}
