import Foundation

/// What Understudy does at once and without a model: "pause the music", "next tab". Such a sentence goes straight to it, so it works without internet and costs nothing.
/// The patterns are those of `Words.quick` in mac/app/Sources/AgentCore/Words.swift. If the two ever differ, nothing breaks: Understudy then takes the sentence for an ordinary task.
public enum QuickWords {
    public struct Wish: Equatable, Sendable {
        /// What they said, without the name they called it by. `name`: what it is called when talking about it.
        public let goal: String, name: String
        public let needs: Understudy.Can
        /// It doesn't say what: "pause", "next one". That can mean something else, depending on what was talked about. `pauses`: it is about stopping what plays.
        public let bare: Bool, pauses: Bool
        /// It closes something, and that can't be taken back.
        public var closes = false
    }
    private enum Kind { case pause, play, next, previous, allTabs, thisTab, otherTab }

    /// Nil: it isn't one of them, or says more than that.
    public static func wish(_ line: String) -> Wish? {
        guard !line.contains("\n") else { return nil }
        let goal = line.trimmingCharacters(in: .whitespacesAndNewlines).replacing(#/^(((hey|hi|okay|ok),? )?(talk ?back|under ?study)[,.!:]? )/#.ignoresCase(), with: "").replacing(#/,? (talk ?back|under ?study)(?=[.!?]*$)/#.ignoresCase(), with: "").replacing(#/, ?(please|thanks|thank you)(?=[.!?]*$)/#.ignoresCase(), with: "")
        let t = goal.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "’", with: "'")
        guard t.count < 120, let kind = kind(t) else { return nil }
        let thing = t.firstMatch(of: #/\b(videos?|movie|film|show|music|songs?|track|album|playlist|podcast|audio|sound|playback|media|youtube|spotify|clip|stream)\b(?! me\b)/#).map { String($0.output.1) }
        // "Hold it" means "wait" when somebody says it.
        if kind == .pause, thing == nil, t.contains("hold") { return nil }
        // "Play YouTube" can also mean that they want to go there.
        if kind == .play, let thing, ["youtube", "spotify", "movie", "film", "show"].contains(thing) { return nil }
        switch kind {
        case .allTabs: return Wish(goal: goal, name: "the tabs", needs: .tabs, bare: false, pauses: false, closes: true)
        case .thisTab, .otherTab: return Wish(goal: goal, name: "the tab", needs: .tabs, bare: false, pauses: false, closes: kind == .thisTab)
        case .pause, .play, .next, .previous: return Wish(goal: goal, name: "the " + (thing.map { ["youtube", "spotify", "stream"].contains($0) ? "player" : $0 } ?? "music"), needs: .media, bare: thing == nil, pauses: kind == .pause)
        }
    }

    private static let polite = #"(ok(ay)?|hey|please|can you|could you|would you|will you|just|now|and|then|go ahead and|i want you to|i need you to)"#
    private static let thing = #"(videos?|movie|film|show|music|songs?|track|album|playlist|podcast|audio|sound|playback|media|youtube|spotify|clip|stream)"#
    private static let place = #"( (that is|that's|thats|which is|i'm|i am))?( (currently|right now|now))?( (playing|watching|listening to|open))?( (currently|right now|now))?( (in|on) (the|my|this) (web )?(browser|safari|tab|computer|mac|screen|laptop|background))*( in safari)?( on (youtube|spotify))?( right now)?"#
    private static func kind(_ t: String) -> Kind? {
        func says(_ p: String) -> Bool { t.range(of: "^(\(polite),? )*(\(p))( again| for me| please| now| for a (moment|second|minute|sec))*[.!?]*$", options: .regularExpression) != nil }
        let its = "( (it|this|that|the|my|whatever|what|whatever's|what's))?( (is|current))?"
        if says("(pause|hold)\(its)( \(thing))?\(place)|stop (the |my |this |that )?\(thing)\(place)") { return .pause }
        if says("(play|resume|unpause|continue|keep playing|start)( (it|this|that|the|my))?( \(thing))?( (playing|again))?\(place)"), !says("(continue|start|resume)( (it|this|that))?") { return .play }
        if says("skip( (it|this|that|the))?( (song|video|track|one))?|(play |go to |skip to |put on )?(the )?next (song|video|track)|next one") { return .next }
        if says("(play |go (back )?to |skip (back )?to |put on )?(the )?previous (song|video|track)|(play |go back to )the last (song|video|track)|go back (a|one) (song|video|track)") { return .previous }
        if says("close (all|every|each)( of)?( (the|my|single|open))*( (web|browser|safari|open))* tabs?( (that are |that is )?(currently |right now )?open)?( (that )?i have open)?( (in|on) (safari|my browser|the browser|my mac|this mac|the mac|my computer))?") { return .allTabs }
        if says("close (this|the|the current|my current|current|that) (current )?(web |browser |safari )?tab") { return .thisTab }
        if says("(go to |switch to |show( me)? |open )?(the )?next tab") { return .otherTab }
        if says("(go (back )?to |switch (back )?to |show( me)? |open )?(the )?(previous|last) tab") { return .otherTab }
        return nil
    }
}
