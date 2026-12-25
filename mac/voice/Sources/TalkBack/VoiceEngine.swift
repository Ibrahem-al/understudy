import Foundation
import Synchronization
import TalkCore

/// The VoiceEngine helper: a small program that holds one of NVIDIA's speech models on the GPU for one call and then quits, so macOS gets
/// all of its memory back: Parakeet for the words, or Nemotron 3 Diarization for who is talking. (Adapted from Voice Dictation in this repo, which also downloads the model file.)
final class VoiceEngine: @unchecked Sendable {
    /// Parakeet: Voice Dictation's copy, or else T3 Code's, the same file.
    static var parakeet: URL? {
        ["Library/Application Support/Voice Dictation/Models/", ".t3/userdata/speech/models/"].map { URL.homeDirectory.appending(path: $0 + "parakeet-unified-en-0.6b-Q8_0.gguf") }
            .first { (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int) == 731_357_568 }
    }

    private let child: Child
    private let queue = DispatchQueue(label: "dev.understudy.voice.parakeet", qos: .userInteractive)

    static func words() throws -> VoiceEngine {
        guard let parakeet else { throw TalkError("The Parakeet speech model isn't on this Mac.") }
        return try VoiceEngine([parakeet.path])
    }
    static func people() throws -> VoiceEngine {
        guard let folder = Bundle.main.url(forResource: "Speakers", withExtension: nil) else { throw TalkError("The speaker model is missing from the app.") }
        return try VoiceEngine(["--people", folder.appending(path: "Nemotron-3-Diarization-Q8_0.gguf").path])
    }

    /// Starts it; it loads the model right away.
    private init(_ arguments: [String]) throws { child = try Child("VoiceEngine", arguments) }

    func stop() { child.stop(SIGKILL) }
    deinit { stop() }

    /// Mono 16 kHz audio to text.
    func transcribe(_ samples: [Float], limit: Double) async throws -> String { String(try await ask(samples, limit: limit).prefix { $0 != "\n" }) }

    /// Goes on listening to who is talking: how far it got, and the last minute.
    func follow(_ samples: [Float]) async throws -> (judged: Int, lastMinute: [WhoTalks.Stretch]) {
        let lines = try await ask(samples, limit: 5).split(separator: "\n").map { $0.split(separator: "\t").compactMap { Int($0) } }
        return (lines.first?.first ?? 0, lines.dropFirst().filter { $0.count == 3 }.map { .init($0[0], $0[1], $0[2]) })
    }

    /// One at a time. If it takes longer than `limit`, the helper is ended and this throws.
    private func ask(_ samples: [Float], limit: Double) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            queue.async { [self] in done.resume(with: Result { try answer(samples, limit) }) }
        }
    }

    private func answer(_ samples: [Float], _ limit: Double) throws -> String {
        let watchdog = DispatchWorkItem { [weak self] in self?.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: watchdog)
        defer { watchdog.cancel() }
        var count = UInt32(samples.count)
        var request = Data(bytes: &count, count: 4); samples.withUnsafeBytes { request.append(contentsOf: $0) }
        try child.input.write(contentsOf: request)
        let size = try read(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard size <= 1 << 20 else { throw TalkError("The speech engine's answer makes no sense.") }
        // "T" and the answer, or "E" and what went wrong.
        let reply = String(decoding: try read(Int(size)), as: UTF8.self)
        guard reply.first == "T" else { throw TalkError(String(reply.dropFirst())) }
        return String(reply.dropFirst())
    }

    private func read(_ count: Int) throws -> Data {
        var d = Data()
        while d.count < count {
            guard let more = try child.output.read(upToCount: count - d.count), !more.isEmpty else { throw TalkError("The speech engine stopped.") }
            d += more
        }
        return d
    }
}
