import Foundation
import PhononTTS
import Synchronization
import TalkCore

/// Where the voice goes: the speakers, or a recording in tests. All calls may come from any thread.
protocol Loudspeaker: AnyObject, Sendable {
    /// 24 kHz mono, played right after what is already queued.
    func play(_ samples: [Float])
    /// Drops everything queued and forgets the count of played samples.
    func silence()
    func volume(_ v: Float)
    /// Samples played since the last `silence`.
    var played: Int { get }
}

/// Says a reply piece by piece, and knows how much of it was heard. A held reply is spoken into memory and starts instantly when released.
actor Mouth {
    private struct Piece { let text: String; var start: Int, count: Int }
    private let phonon: Phonon, out: any Loudspeaker
    private var pieces: [Piece] = [], waiting: [String] = [], samples = 0
    private var worker: Task<Void, Never>?, held: [[Float]]?, take = 0, muted = false

    init(_ phonon: Phonon, _ out: any Loudspeaker) { self.phonon = phonon; self.out = out }

    static func load(_ models: URL) async throws -> Phonon { try await Phonon.load(models: models, language: .english) }
    var voices: [String] { phonon.voices }
    func use(voice: String) async throws { if voice != phonon.voice, phonon.voices.contains(voice) { try await phonon.setVoice(voice) } }

    /// Starts a new reply. Held: nothing is heard until `release`.
    func begin(held hold: Bool) { stop(); held = hold ? [] : nil }

    func say(_ text: String) { if muted { pieces.append(Piece(text: text, start: 0, count: 0)); return }; waiting.append(text); if worker == nil { let t = take; worker = Task { await self.work(t) } } }

    /// Not yet, if nothing has been played.
    func hold() { if held == nil, samples == 0 { held = [] } }
    func release() { let h = held; held = nil; for c in h ?? [] { out.play(c) } }

    /// Drops the reply, spoken or not.
    func stop() { take += 1; worker?.cancel(); worker = nil; waiting = []; pieces = []; samples = 0; held = nil; muted = false; out.silence() }
    /// Nothing more is heard of this reply, but it goes on, and what it says counts as said.
    func mute() { let all = pieces.map(\.text) + waiting; stop(); muted = true; pieces = all.map { Piece(text: $0, start: 0, count: 0) } }

    /// Only this was to be said so far: it is broken off, and what comes now is held as at the beginning. False: there is more already.
    func drop(_ filler: String) -> Bool { if said != filler { return false }; begin(held: true); return true }

    /// Nothing left to say or play.
    var done: Bool { worker == nil && waiting.isEmpty && held == nil && out.played >= samples }
    var hasSound: Bool { samples > 0 }
    var isHeld: Bool { held != nil }
    /// Sound is coming out of the speakers right now.
    var audible: Bool { held == nil && out.played < samples }
    var secondsLeft: Double { worker != nil ? 60 : Double(samples - out.played) / Phonon.sampleRate }

    /// The words that were heard so far.
    var heard: String {
        let p = out.played
        return pieces.compactMap { piece -> String? in
            if p >= piece.start + piece.count, piece.count > 0 { return piece.text }
            guard p > piece.start, piece.count > 0 else { return nil }
            let words = piece.text.split(separator: " ")
            let n = Int((Double(p - piece.start) / Double(piece.count) * Double(words.count)).rounded(.down))
            return n > 0 ? words.prefix(n).joined(separator: " ") : nil
        }.joined(separator: " ")
    }
    var said: String { (pieces.map(\.text) + waiting).joined(separator: " ") }

    private func work(_ mine: Int) async {
        while mine == take, !waiting.isEmpty {
            let text = waiting.removeFirst()
            pieces.append(Piece(text: text, start: samples, count: 0))
            let (chunks, feed) = AsyncStream.makeStream(of: [Float].self)
            let speaking = Task { [phonon] in defer { feed.finish() }; do { try await phonon.speak(text) { feed.yield($0) } } catch { NSLog("Talk Back: voice failed: \(error)") } }
            await withTaskCancellationHandler { for await c in chunks { guard mine == take else { break }; got(c) } } onCancel: { speaking.cancel() }
            if mine != take { speaking.cancel(); return }
        }
        if mine == take { worker = nil }
    }

    private func got(_ c: [Float]) {
        samples += c.count; pieces[pieces.count - 1].count += c.count
        if held != nil { held!.append(c) } else { out.play(c) }
    }
}
