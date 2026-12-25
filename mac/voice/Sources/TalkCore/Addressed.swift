import Foundation

/// With several people: was that said to the agent, or do they talk with each other? Its name settles it when it's called. Everything else
/// is a question for Apple's model on this Mac, so nobody's private talk goes online for this, or for Haiku, if that is switched on (`Brain.isMeant`).
public enum Addressed {
    /// In the questions to the models. Inside Understudy it goes by that name, and `called` knows both.
    public static let agent = "Talk Back"
    /// One thing said, by `agent` or "Person 2".
    public struct Said: Equatable, Sendable, Codable {
        public var who: String, text: String
        public init(who: String, text: String) { self.who = who; self.text = text }
    }

    /// True: its name is called. False: they talk about it. Nil: its name isn't in there.
    public static func called(_ text: String) -> Bool? {
        // Some call it by what it is: "Hey computer, …", "What's that in euros, assistant?"
        if text.contains(#/(?i)^(hey|hi|hello|okay|ok),?\s+(assistant|computer|speaker)\b|,\s*(assistant|computer)\s*[.?!]*$/#) { return true }
        // Simple word boundaries: otherwise "Back's" is one word and isn't found.
        guard text.contains(#/(?i)\b(talk\s?-?\s?ba(ck|ch|g|ct)|under\s?-?\s?study)\b/#.wordBoundaryKind(.simple)) else { return nil }
        // At the start of a sentence it's called, unless something is told about it: "Talk Back is …", "Talk Back said …".
        if text.contains(#/(?i)(^|[.,!?…]\s*)((hey|hi|hiya|anyway|okay|ok|so|yo|hello|and|now|well|um|uh|oh|alright|please|thanks|thank you|sorry|no|yes|yeah|wait|then|good|morning|afternoon|evening|night|bye|goodbye|cheers),?\s+)*(talk\s?-?\s?ba(ck|ch|g|ct)|under\s?-?\s?study)\b(?!('s|’s|\s+(is|was|isn't|wasn't|has|had|said|says|told|thinks|knows|doesn't|didn't|never|always|just|got|gave|keeps|might|and|or)\b))/#.wordBoundaryKind(.simple)) { return true }
        // Or at the very end, after a pause: "What do you think, Talk Back?"
        return text.contains(#/(?i),\s*(talk\s?-?\s?ba(ck|ch|g|ct)|under\s?-?\s?study)\s*[.?!]*$/#.wordBoundaryKind(.simple))
    }

    /// Nothing but a greeting. Videos begin with one, so it makes nobody one of those who talk with it.
    public static func isGreeting(_ text: String) -> Bool {
        SpokenText.words(text).joined(separator: " ").contains(#/^((oh|and|well|so|you|everyone|everybody|guys|folks|all|there|again|friends) )*(hey|hi|hello|hiya|yo|welcome( back)?|good (morning|afternoon|evening)|what's up)( (hey|hi|hello|welcome|back|what's up|everyone|everybody|guys|folks|all|there|again|friends))*( to (the|my|our|this|another) \w+)?$/#)
    }

    /// Right after the agent spoke: only makes sense as going on with what it said. "What about whales?", "And in Korean?", "Another one, please."
    public static func goesOn(_ text: String) -> Bool {
        let t = SpokenText.words(text).joined(separator: " ")
        if t.contains(#/\b(you|we|us|he|she|they|him|her|them|your|our|his|their|guys)\b/#) { return false }
        return t.contains(#/^(so |but |okay |ok |and )?(what|how) about \w+( \w+){0,3}$/#) || text.hasSuffix("?") && t.contains(#/^and( \w+){1,8}$/#)
            || t.contains(#/^(okay |ok |no |and )?(another( one)?|one more|again|say (that|it) again|shorter|longer|slower|louder|why|why not|why is that|how come|who|when|where)( please| then)?$/#)
    }

    /// What Apple's model is asked, with examples. Small as it is, it judges much better with the two situations kept apart.
    public struct Question: Sendable {
        public let instructions: String, examples: [(talk: String, meant: Bool)], talk: String
        /// It writes "yes" or "no" itself instead of filling in a form.
        public let plain: Bool
    }
    /// About the last thing said in `talk`. It's meant for the agent when the answer to all of them is yes.
    public static func questions(_ talk: [Said]) -> [Question] {
        let recent = talk.dropLast().last?.who == agent, lines = talk.suffix(4).map { $0.who + ": " + ($0.who == agent ? end($0.text) : $0.text) }.joined(separator: "\n")
        func ask(_ text: String, _ examples: [(String, Bool)], plain: Bool) -> Question { Question(instructions: text, examples: examples.map { ($0.0.replacingOccurrences(of: " | ", with: "\n"), $0.1) }, talk: lines, plain: plain) }
        // When it hasn't just spoken, hardly anything is meant for it. Asked in two ways it goes wrong in different places.
        return recent ? [ask(after, afterExamples, plain: true)] : [ask(alone, aloneExamples, plain: false), ask(alone, aloneExamples, plain: true)]
    }

    /// Could the last line be a question or a wish for the agent? Only such lines are shown to the online model; the rest of what people say to each other stays on the Mac.
    public static func mayBe(_ talk: [Said]) -> Bool {
        guard let last = talk.last else { return false }
        return talk.suffix(4).dropLast().contains { $0.who == agent } || called(last.text) != nil || last.text.contains("?") || last.text.contains(#/(?i)\b(assistant|computer|speaker)\b/#) || last.text.contains(#/(?i)(^|[.,!…]\s*)((and|so|now|then|but|well|um|uh|oh|okay|ok|hey|alright|all right|right|please|just|actually|wait|no|yes|yeah),?\s+)*(start|resume|mute|turn|keep|save|send|schedule|calculate|pick|tell|say|play|give|find|look|search|check|order|book|buy|set|remind|add|put|read|show|explain|describe|translate|spell|count|name|make|sing|convert|define|stop|hold|pause|continue|go on|go ahead|change|cancel|repeat|compare|open|write|help|let's|let us|what|who|whose|when|where|which|why|how|is|are|was|were|can|could|do|does|did|will|would|should|i'd like|i want|i need|we want|we need|we'd like|i wonder)\b/#)
    }
    /// What Haiku is asked about such a line, in two ways at once. They make different mistakes, and hardly ever take talk among people for more, so one yes is enough.
    public static let closerLooks = [closerLook + "Reply with only one word: \"yes\" if the last line is said to Talk Back, otherwise \"no\".", closerLook + """
        First say in two to six words what the last line does, then a colon, then "yes" if it is said to Talk Back or "no" if not. \
        For example "doubts Talk Back's answer: yes" or "asks about their dinner: no".
        """]
    private static let closerLook = """
        Talk Back is a voice assistant in a room with several people. It hears everything they say, but answers only what is said to it. Who is the LAST line said to: Talk Back, or the other people?

        """ + rules + "\n\nThe words come from speech recognition, so there can be small mistakes. "
    /// How Haiku can tell who is spoken to.
    public static let rules = """

        When Talk Back spoke right before, people often just go on talking with it, without its name. The last line is said to Talk Back when it
        - asks more about the same thing, or doubts, corrects or questions what Talk Back said,
        - answers a question or a riddle from Talk Back, however briefly, or tells it more after such a question,
        - takes up what it suggested, or says why that doesn't suit,
        - asks it to repeat, explain, shorten, change, wait, pause, stop, be quiet or go on, or tells it that a step is done,
        - thanks, praises or greets it, or introduces somebody to it.
        That also holds when somebody else said something in between, if the line goes on with Talk Back and not with them.
        It is said to the other people when it
        - tells them what to think of the answer ("Told you!", "Did you hear that?"), or talks about Talk Back as "it",
        - asks what only they can know or do: their things, plans, meals, errands, the room,
        - calls one of them by name or a pet name, or answers, thanks or orders one of them,
        - says "you" to somebody who has been somewhere, done something, or lives with them ("you've been there, is it nice?", "how did you do it last time?"): Talk Back has no life of its own,
        - says what "we" will or won't do, now that they know the answer,
        - goes back to what they were talking about before, also in the middle of the line. The end of the line counts.

        When Talk Back did not speak right before, the last line is said to Talk Back when it asks nobody in particular for what an assistant is for: a fact, a sum, a translation, a story, a joke, a game, \
        a timer, a reminder, a list, keeping the score, light, heating or music, something to look up, order or do online, or to hold, change, resume or stop one of those. \
        So does a line that calls it "assistant", "computer" or the like, or says that it is asking "it". A question about the wider world counts, one about the people there doesn't. Everything else they say to each other.
        """
    public static func talk(_ said: [Said]) -> String { said.suffix(8).map { $0.who + ": " + $0.text }.joined(separator: "\n") }

    /// A long answer draws the small model away from the line that matters, so it only gets the end of it.
    static func end(_ text: String) -> String { text.count <= 200 ? text : "… " + text.suffix(200).drop { $0 != " " }.dropFirst() }

    private static let after = """
        You help Talk Back, a voice assistant that several people in a room use together. Talk Back has just said something. Now somebody in the room speaks. \
        Judge whether they go on talking with Talk Back (yes), or turn to the other people (no).
        yes: a follow-up question on the same subject, an answer to what Talk Back asked, a request to change, repeat or go on, a doubt or thanks to Talk Back, or something new that people ask an assistant: a fact about the world, an explanation, a sum, a story.
        no: a remark about Talk Back's answer to the others, a question about something in the room or in their own lives, plans, meals, errands, a line with somebody's name in it.
        Reply with only "yes" or "no".
        """
    private static let afterExamples = [
        ("Talk Back: Paris is the capital of France. | Person 2: And what's the capital of Belgium?", true),
        ("Talk Back: Paris is the capital of France. | Person 2: Ha, I was right, you owe me five dollars.", false), ("Talk Back: Do you like it sweet or salty? | Person 1: Sweet.", true),
        ("Talk Back: You could try a carrot soup. | Person 3: Do we still have carrots in the fridge?", false),
        ("Talk Back: You could try a carrot soup. | Person 1: I don't like carrots, something else.", true),
        ("Talk Back: The film came out in 1994. | Person 2: Anyway, when are you guys leaving?", false), ("Talk Back: The film came out in 1994. | Person 2: Who's in it?", true),
        ("Talk Back: Snails have thousands of teeth. | Person 2: Wow, did you guys hear that?", false),
        ("Talk Back: Turkeys can weigh forty pounds. | Person 2: I meant Turkey, where people live.", true), ("Talk Back: That's 54. | Person 1: Told you, Anna.", false),
        ("Talk Back: The film came out in 1994. | Person 2: Tell us about the pyramids.", true), ("Talk Back: That's 54. | Person 3: Can you help me carry this?", false),
        ("Talk Back: Snails have thousands of teeth. | Person 1: When are we eating?", false), ("Talk Back: You'd probably get lost first. | Person 3: Hey, that's mean! Why me?", true),
        ("Talk Back: That's 54. | Person 1: Really? I thought it was 56.", true), ("Talk Back: It opens at nine. | Person 1: Then we'll go after breakfast.", false),
        ("Talk Back: Add the flour and stir. | Person 1: Okay, done.", true), ("Talk Back: It opens at nine. | Person 2: Did it say nine or ten?", false),
        ("Talk Back: That's a long story. Shall I go on? | Person 1: Sure.", true), ("Talk Back: You could visit the castle. | Person 3: You've been there, was it any good?", false),
        ("Talk Back: You could visit the castle. | Person 1: We did that last year.", true), ("Talk Back: It's raining in Oslo. | Person 2: Close the window, will you?", false),
        ("Talk Back: It's raining in Oslo. | Person 2: And tomorrow?", true),
    ]
    private static let alone = """
        Several people are in a room with Talk Back, a voice assistant that hears everything. Judge the last line: is it something for the assistant (yes), or do the people say it to each other (no)?
        yes: a question about the wider world that a stranger could look up: facts, words, sums, how to cook or fix something, weather, opening times.
        yes: a wish that an assistant can fulfil: tell a story or a joke, quiz us, set a timer, add to a list, look up, order or play something, light or music, stop or go on with one of those.
        no: anything about the people in the room, their family, friends, plans, meals, things and feelings, and questions that only they can answer.
        no: an order to a person, an answer, a remark, a line with somebody's name.
        Reply with only "yes" or "no".
        """
    private static let aloneExamples = [
        ("Person 1: Who invented the bicycle?", true), ("Person 1: Did you lock the door?", false), ("Person 2: I'm bored. | Person 1: Same. Tell us a scary story.", true),
        ("Person 1: How was school? | Person 2: Fine.", false), ("Person 1: I'm hungry. | Person 2: Me too. How do you make carrot soup?", true),
        ("Person 2: When does your bus come?", false), ("Person 1: Look up when the museum opens.", true), ("Person 1: Look at the state of this kitchen.", false),
        ("Person 2: It's fifty-six. | Person 1: No way. What's seven times nine?", true), ("Person 1: What did she say to you?", false), ("Person 1: Set a timer for five minutes.", true),
        ("Person 1: Set the table, please.", false), ("Person 2: How do you spell rhythm?", true), ("Person 1: Why are you looking at me like that?", false),
        ("Person 1: Order some more cat food.", true), ("Person 1: That thing told me a joke earlier.", false), ("Person 1: We're nearly there. | Person 2: How long is the Nile?", true),
        ("Person 1: Where did you put the scissors?", false), ("Person 1: Can you find me a cheap flight to Rome?", true), ("Person 1: Can you get the door?", false),
        ("Person 2: I think he's right.", false), ("Person 1: Turn the lights down a bit.", true),
    ]
}
