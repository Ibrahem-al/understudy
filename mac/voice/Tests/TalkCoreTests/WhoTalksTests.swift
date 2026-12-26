import Testing
@testable import TalkCore

private typealias S = WhoTalks.Stretch
private func who(_ judged: Int, _ s: [S]) -> WhoTalks { var w = WhoTalks(); w.update(judged: judged, lastMinute: s); return w }

@Suite struct WhoTalksTests {
    @Test func numbersPeopleByWhoCameFirstAndKeepsTheNumbers() {
        var w = who(3_000, [S(0, 2_000, 4)])
        #expect(w.person(4) == 1); #expect(!w.several)
        w.update(judged: 6_000, lastMinute: [S(0, 2_000, 4), S(2_500, 5_000, 1)])
        #expect(w.several); #expect(w.person(4) == 1); #expect(w.person(1) == 2)
        // Two minutes later only the second one is still in the last minute.
        w.update(judged: 130_000, lastMinute: [S(120_000, 125_000, 1)])
        #expect(w.person(4) == 1); #expect(w.person(1) == 2); #expect(w.stretches.count == 3)
    }

    @Test func aCoughIsNoPerson() {
        let w = who(4_000, [S(0, 2_000, 0), S(2_500, 2_900, 1)])
        #expect(!w.several); #expect(w.person(1) == 0)
    }

    @Test func aShortPauseDoesNotEndATurn() {
        let w = who(9_000, [S(0, 1_000, 0), S(1_500, 2_500, 0), S(4_000, 5_000, 0), S(2_600, 2_700, 1)])
        #expect(w.turns(from: 0, to: 9_000) == [S(0, 2_500, 0), S(4_000, 5_000, 0)])
    }

    /// So that it can be read, and written down, while they go on.
    @Test func cutsALongTurnAtAPauseAndNeverMovesTheCut() {
        let all = (0..<12).map { S($0 * 3_000, $0 * 3_000 + 2_700, 0) }, t = who(40_000, all).turns()
        #expect(t == [S(0, 11_700, 0), S(12_000, 23_700, 0), S(24_000, 35_700, 0)])
        for n in 5...12 { #expect(who(n * 3_000, Array(all.prefix(n))).turns().first == t[0]) }
        #expect(who(60_000, [S(0, 50_000, 3)]).turns().map(\.length) == [15_000, 15_000, 20_000])
    }

    @Test func seesWhoTalksAtTheSameTime() {
        let a = S(0, 3_000, 0), b = S(2_500, 5_000, 1), c = S(4_900, 6_000, 0), w = who(7_000, [a, b, c])
        #expect(WhoTalks.collides(a, in: [a, b, c])); #expect(!WhoTalks.collides(c, in: [a, b, c]))
        #expect(w.alone(0, from: 0, to: 7_000) == [0..<2_400, 5_100..<6_000]); #expect(w.alone(1, from: 0, to: 7_000) == [3_100..<4_800])
    }

    @Test func numbersAreNeverSaid() {
        #expect(Line.withoutLabels("Person 2, it's 29,032 feet.") == "It's 29,032 feet."); #expect(Line.withoutLabels(" Yes, you did, Person 1, and it's in Nepal.") == " Yes, you did, and it's in Nepal.")
        #expect(Line.withoutLabels("Thanks, Person 1!") == "Thanks!"); #expect(Line.withoutLabels("Person 1 wanted tea.") == "One of you wanted tea."); #expect(Line.withoutLabels("A person 2 meters tall.") == "A person 2 meters tall.")
    }
    @Test func labelsOnlyWithSeveralPeople() {
        let l = Line.joined([Line(person: 1, text: "Hi."), Line(person: 1, text: "It's me."), Line(person: 2, text: ""), Line(person: 0, text: "Hello.")])
        #expect(l.count == 2); #expect(Line.render(l, labels: true) == "Person 1: Hi. It's me.\nSomeone: Hello."); #expect(Line.render(l, labels: false) == "Hi. It's me. Hello.")
    }
}

@Suite struct VoiceGateTests {
    /// Lets the tracker run 0.3 s behind. Returns what the gate said at the end, and whether it took the room for noisy.
    private func run(_ seconds: Double, loud: (Double) -> Bool, talk: [S]) -> (voice: Bool, since: Double?, noisy: Bool) {
        var g = VoiceGate(), last: (voice: Bool, since: Double?) = (false, nil)
        for i in 1...Int(seconds * 50) {
            let t = Double(i) * 0.02, judged = max(1, Int(t * 1000) - 300)
            last = g.judge(loud: loud(t), at: t, who(judged, talk.filter { $0.start < judged }.map { S($0.start, min($0.end, judged), $0.voice) }))
        }
        return (last.voice, last.since, g.noisy)
    }

    @Test func inAQuietRoomEverySoundCountsAtOnce() {
        let r = run(5, loud: { $0 > 4.9 }, talk: [S(1_000, 3_000, 0)])
        #expect(!r.noisy); #expect(r.voice); #expect(r.since == nil)
    }

    @Test func withMusicOnlyPeopleCount() {
        let r = run(8, loud: { _ in true }, talk: [S(3_000, 6_000, 0)])
        #expect(r.noisy); #expect(!r.voice); #expect(r.since == 6)
        #expect(run(8, loud: { _ in true }, talk: [S(3_000, 9_000, 0)]).voice)
    }

    @Test func goesBackWhenTheMusicStops() { #expect(!run(40, loud: { $0 < 5 }, talk: [S(1_000, 3_000, 0)]).noisy) }

    /// A fan or dishes: when neither the tracker nor the ears have found anybody, it counts as noise from then on, and not only after some seconds. A real pause ends that.
    @Test func aSoundWithoutAnybodyInIt() {
        for clatter in [false, true] {
            var g = VoiceGate(), asked: Double?
            func loud(_ t: Double) -> Bool { t < 14.4 ? t > 12 : t < 18 && (!clatter || t.truncatingRemainder(dividingBy: 0.4) < 0.15) }
            for i in 1...1100 {
                let t = Double(i) * 0.02, judged = max(1, Int(t * 1000) - 300), w = who(judged, [S(12_000, 14_400, 0)].filter { $0.start < judged }.map { S($0.start, min($0.end, judged), $0.voice) })
                let r = g.judge(loud: loud(t), at: t, w)
                if t > 12.1, asked == nil, g.isDoubtful(since: 12, w) { asked = t; #expect(!g.noisy); let once = g.isNoise("Look up the ferry times.", at: t, since: 12, w); #expect(!once); let soon = g.isNoise("Look up the ferry times", at: t + 0.1, since: 12, w); #expect(!soon); let twice = g.isNoise("Look up the ferry times", at: t + 0.5, since: 12, w); #expect(twice) }
                if t > 12.5, t < 14.3 { #expect(r.voice); #expect(asked == nil) }                     // while somebody talks there is nothing to look at
                if t > 15.7, t < 18 { #expect(!r.voice); #expect(r.since == 14.4) }                     // and afterwards it doesn't count as talking
                if t > 18.6 { #expect(!g.noisy) }
            }
            #expect(asked.map { $0 < 15.6 } == true)
        }
        // They go on after a pause. The tracker hasn't got there yet, so there is nothing to look at.
        var p = VoiceGate(), last = WhoTalks()
        for i in 1...50 { let t = 20 + Double(i) * 0.02, judged = Int(t * 1000) - 300; last = who(judged, [S(19_000, 20_050, 0)].map { S($0.start, min($0.end, judged), 0) }); _ = p.judge(loud: t < 20.1 || t > 20.8, at: t, last); #expect(!p.isDoubtful(since: 19, last)) }
        // New words since the last look: somebody is speaking, only so softly that the tracker doesn't notice.
        let one = p.isNoise("Look up the", at: 21, since: 19, last), more = p.isNoise("Look up the ferry times", at: 21.5, since: 19, last); #expect(!one && !more && !p.noisy)
        let same = p.isNoise("Look up the ferry times.", at: 22, since: 19, last); #expect(same && p.noisy)
        // Nobody was noticed at all: it waits longer, because it may be a soft voice.
        var g = VoiceGate(), first: Double?, w = WhoTalks()
        for i in 1...1000 { let t = Double(i) * 0.02; w.update(judged: Int(t * 1000) - 300, lastMinute: []); _ = g.judge(loud: t > 16, at: t, w); if first == nil, g.isDoubtful(since: 16, w) { first = t } }
        #expect(first.map { $0 > 17.3 && $0 < 17.7 } == true, "\(first ?? 0)"); let soft = g.isNoise("Look up", at: 17.5, since: 16, w); #expect(!soft)
        // Nor when it is looked at a second time and they are only pausing.
        let still = g.isNoise("Look up", at: 18, since: 16, w); #expect(!still && !g.noisy)
    }

    @Test func withoutATrackerLoudnessDecides() {
        var g = VoiceGate()
        for i in 1...500 { let j = g.judge(loud: true, at: Double(i) * 0.02, WhoTalks()); #expect(j.voice) }
        #expect(!g.noisy)
    }

    @Test func onlyOthersTalkOn() {
        var w = WhoTalks(); w.update(judged: 9_000, lastMinute: [.init(1_000, 3_000, 0), .init(5_000, 5_700, 1)])
        #expect(!w.onlyOthers(than: 0, since: 4_000))          // not for long yet
        w.update(judged: 9_000, lastMinute: [.init(1_000, 3_000, 0), .init(5_000, 5_700, 1), .init(6_000, 6_500, 2)])
        #expect(w.onlyOthers(than: 0, since: 4_000)); #expect(!w.onlyOthers(than: 0, since: 2_000)); #expect(!w.onlyOthers(than: 1, since: 4_000))
        w.update(judged: 9_000, lastMinute: [.init(1_000, 3_000, 0), .init(5_000, 7_700, 1), .init(6_000, 6_500, 0)])
        #expect(!w.onlyOthers(than: 0, since: 4_000))          // whoever gave the task goes on
        // Several people talking with it: another voice (e.g. a video) counts as others, while either partner counts as talking with it.
        var room = WhoTalks(); room.update(judged: 10_000, lastMinute: [.init(1_000, 2_000, 0), .init(3_000, 4_000, 1), .init(5_000, 8_000, 2)])
        #expect(room.onlyOthers(than: [0, 1], since: 4_500))
        #expect(!room.onlyOthers(than: [0, 1], since: 2_500))
        #expect(!room.onlyOthers(than: Set<Int>(), since: 4_500))
    }

    /// A short pause in the middle of an answer, wherever it leaves the first half.
    @Test func anAnswerWithAPause() {
        let a = [Line(person: 1, text: "Hotel Otter")], b = [Line(person: 1, text: "for Friday.")], other = [Line(person: 0, text: "How nice.")]
        #expect(Line.answer([], a, b, several: false) == "Hotel Otter for Friday."); #expect(Line.answer(a, [], b, several: false) == "Hotel Otter for Friday."); #expect(Line.answer(a, a, b, several: false) == "Hotel Otter Hotel Otter for Friday.")
        // Somebody else's words don't go out as a part of it, and nobody knows then whether it is complete.
        #expect(Line.answer([], other, b, several: false) == ""); #expect(Line.answer(a, other, b, several: true) == "Hotel Otter for Friday.")
    }
    /// What goes to a task as an answer is only the words of the one who answers.
    @Test func onlyOnePersonAnswers() {
        #expect(Line.ofOne([Line(person: 1, text: "The second one,"), Line(person: 1, text: "please.")]) == "The second one, please.")
        #expect(Line.ofOne([Line(person: 0, text: "The second one.")]) == "The second one.")
        #expect(Line.ofOne([Line(person: 1, text: "The second one."), Line(person: 2, text: "")]) == "The second one.")
        #expect(Line.ofOne([Line(person: 0, text: "How nice."), Line(person: 1, text: "The second one.")]) == ""); #expect(Line.ofOne([]) == "")
    }
}
