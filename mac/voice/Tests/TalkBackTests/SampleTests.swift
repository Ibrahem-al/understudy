import Testing
import TalkCore
@testable import TalkBack

@Suite struct SampleTests {
    @Test func samplesStayInTheTrimmedRing() {
        var who = WhoTalks()
        who.update(judged: 92_000, lastMinute: [.init(89_000, 92_000, 1)])
        let count = 640_000
        for offset in 0..<16 {
            let start = 90_000 * 16 + offset
            let ranges = Ears.sampleRanges(who, voice: 1, from: 89_900, to: 91_500, ringStart: start, count: count)
            #expect(Ears.sampleRanges(who, voice: 1, from: 89_900, to: 89_950, ringStart: start, count: count).isEmpty)
            #expect(Ears.sampleRanges(who, voice: 1, from: 89_900, to: 91_500, ringStart: start, count: 0).isEmpty)
            #expect(ranges == [(offset == 0 ? 0 : 16 - offset)..<(24_000 - offset)])
        }
    }
}
