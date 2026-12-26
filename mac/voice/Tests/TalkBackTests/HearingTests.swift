import Foundation
import Testing
import Synchronization
@testable import TalkBack

private final class Reader: WordReader {
    let answer: String?
    let sounds = Mutex([[Float]]())
    init(_ answer: String? = nil) { self.answer = answer }
    func transcribe(_ samples: [Float], limit: Double) async throws -> String {
        sounds.withLock { $0.append(samples) }
        guard let answer else { throw TalkError("Stopped") }
        return answer
    }
    func stop() {}
}

@Suite struct HearingTests {
    @Test(arguments: [true, false]) func retriesTheSameSoundBeforeSwitching(recovers: Bool) async {
        let first = Reader(), next = Reader(recovers ? "Hello" : nil), attempts = Mutex(0), failures = Mutex(0)
        let ears = Ears(parakeet: first, restart: { next }, fallback: { _ in
            attempts.withLock { $0 += 1 }; throw TalkError("Unavailable")
        })
        await ears.onFailure { failures.withLock { $0 += 1 } }
        let sound = [Float](repeating: 0.1, count: 3_200)
        await ears.utteranceBegan(0)
        await ears.hear(sound)
        let words = await ears.words()
        #expect(words == (recovers ? "Hello" : ""))
        #expect(first.sounds.withLock { $0 == [sound] })
        #expect(next.sounds.withLock { $0 == [sound] })
        #expect(attempts.withLock { $0 } == (recovers ? 0 : 1))
        #expect(failures.withLock { $0 } == (recovers ? 0 : 1))
        await ears.stop()
    }

    @Test(arguments: [true, false]) func exhaustedSoundDeviceRetriesEndTheCallWithWhy(recovers: Bool) async {
        let queue = DispatchQueue(label: "test.sound.retry"), tries = Mutex(0), events = Mutex([String]()), done = Mutex(false)
        SoundDevices.retry(5, delay: 0.005, on: queue, active: { true }, work: {
            let n = tries.withLock { $0 += 1; return $0 }
            if !recovers || n < 3 { throw TalkError("No microphone is available.") }
            done.withLock { $0 = true }
        }, failed: { error in
            Call.soundFailed(error.localizedDescription) { event in
                switch event {
                case .problem(let p): events.withLock { $0.append("problem:\(p)") }
                case .over: events.withLock { $0.append("over") }; done.withLock { $0 = true }
                default: break
                }
            }
        })
        for _ in 0..<200 where !done.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(done.withLock { $0 })
        #expect(tries.withLock { $0 } == (recovers ? 3 : 5))
        #expect(events.withLock { $0 } == (recovers ? [] : ["problem:No microphone is available.", "over"]))
        // Stopping mid-retry ends retries without reporting a failure.
        if !recovers {
            let stopTries = Mutex(0), stopFailed = Mutex(false), alive = Mutex(true)
            SoundDevices.retry(5, delay: 0.005, on: queue, active: { alive.withLock { $0 } }, work: {
                let n = stopTries.withLock { $0 += 1; return $0 }
                if n == 2 { alive.withLock { $0 = false } }
                throw TalkError("Gone")
            }, failed: { _ in stopFailed.withLock { $0 = true } })
            try? await Task.sleep(for: .milliseconds(60))
            #expect(stopTries.withLock { $0 } == 2 && !stopFailed.withLock { $0 })
            let fallback = Mutex([String]())
            Call.soundFailed("  ") { event in
                switch event {
                case .problem(let p): fallback.withLock { $0.append("problem:\(p)") }
                case .over: fallback.withLock { $0.append("over") }
                default: break
                }
            }
            for _ in 0..<100 where fallback.withLock({ $0.count }) < 2 { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(fallback.withLock { $0 } == ["problem:The sound device stopped working.", "over"])
        }
    }
}
