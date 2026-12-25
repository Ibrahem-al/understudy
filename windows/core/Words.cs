using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Understudy;

/// <summary>Text from agents, pages and models, made safe to show in a question. What is shown there must be all there is, on one line, and not pretend to
/// be anything else. And what the user's own words say without a model.</summary>
public static partial class Words
{
    /// <summary>What people call their browser.</summary>
    internal const string Browser = "(?:(?:microsoft )?edge|(?:google )?chrome|(?:mozilla )?firefox|brave|opera|vivaldi|arc|zen|safari)";
    private const string Pc = "(?:pc|computer|laptop|windows|mac)";
    internal static bool IsBrowser(string s) => Rx.Is(s, "^" + Browser + "$");

    /// <summary>The same text a little later: "5 seconds ago" says nothing about what it belongs to.</summary>
    public static string Timeless(string s) => Rx.Replace(s, @"\b(\d+|a few|an?|one) ?(s|secs?|seconds?|m|mins?|minutes?|moment) ago\b|\bjust now\b", "now");

    /// <summary>What went wrong, as the user reads it.</summary>
    public static string WhyNot(string problem) => problem == BrowserSurface.Gone ? "You closed the tab." : $"It didn't work: {ToThem(problem)}.";
    /// <summary>What the models are told about "the user", said to them.</summary>
    private static string ToThem(string s) => new[] { ("the user has ", "you have "), ("the user hasn't ", "you haven't "), ("the user hasn’t ", "you haven’t "), ("the user doesn't ", "you don't "), ("the user's ", "your "), ("the user’s ", "your "), ("the user ", "you ") }
        .Aggregate(s, (t, w) => t.Replace(w.Item1, w.Item2, StringComparison.OrdinalIgnoreCase));
    /// <summary>Without characters that can't be seen or that turn the text around, and with single spaces.</summary>
    public static string Clean(string s)
    {
        var b = new StringBuilder(s.Length);
        foreach (var r in s.EnumerateRunes())
            switch (Rune.GetUnicodeCategory(r))
            {
                case UnicodeCategory.Control or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator or UnicodeCategory.SpaceSeparator: b.Append(' '); break;
                case UnicodeCategory.Format or UnicodeCategory.PrivateUse or UnicodeCategory.Surrogate or UnicodeCategory.OtherNotAssigned: if (r.Value == 0x200D) b.Append('\u200D'); break; // this one joins emoji
                default: if (r.Value != 0xFFFD) b.Append(r.ToString()); break;
            }
        return string.Join(' ', b.ToString().Split(' ', StringSplitOptions.RemoveEmptyEntries));
    }
    /// <summary>The letters a rule should judge: what looks like a letter is one, and what can't be seen isn't there.</summary>
    public static string Plain(string s)
    {
        var b = new StringBuilder(s.Length);
        foreach (var r in s.EnumerateRunes())
        {
            if (Letters.IsIgnorable(r.Value)) continue;
            // The long s and joined letters are only another way to write ordinary ones. .NET's patterns don't take them for the same, as the Mac's do.
            if (r.Value is 0x17F or (>= 0x2100 and <= 0x214F) or (>= 0x2460 and <= 0x24FF) or (>= 0xFB00 and <= 0xFB06) or (>= 0xFF00 and <= 0xFFEF) or (>= 0x1D400 and <= 0x1D7FF) or (>= 0x1F130 and <= 0x1F189)) b.Append(r.ToString().Normalize(NormalizationForm.FormKC));
            else b.Append(r.ToString());
        }
        return Clean(b.ToString());
    }
    /// <summary>A name in quotes. Quotes in the name can't end them, and a cut can be seen.</summary>
    public static string Quote(string s, int most = 60)
    {
        var c = Rx.Replace(Clean(s), "[“”„«»\"]", "'");
        return "“" + (c.Signs() > most ? c.Cut(most).Trim(' ') + "…" : c) + "”";
    }
    private const string openIt = @"^((ok(ay)?|no|yes|now|please|actually|wait|and|then|just|can you|could you|would you|you can),? )*((open|show me|show|pull up|bring up) (it|that|this|the page|that page|the video)|(pull|bring) (it|that|the page) up|take me there|go there)( up| now| please| for me| after all)*[.!?]*$";

    /// <summary>What is done at once, without a model: a sentence that is nothing but one of these.</summary>
    public enum Quick { Media, Knob, Settings, CloseAll, CloseOthers, CloseTab, NextTab, PreviousTab }
    public sealed record Order(Quick What, Media Media = default, Knob? Knob = null, SettingsPage? Page = null)
    {
        public static implicit operator Order(Media m) => new(Quick.Media, m);
        public static implicit operator Order(Knob k) => new(Quick.Knob, Knob: k);
        public static implicit operator Order(SettingsPage p) => new(Quick.Settings, Page: p);
        public static implicit operator Order(Quick q) => new(q);
    }

    public static Order? Quickly(string s)
    {
        const string polite = "(ok(ay)?|hey|please|can you|could you|would you|will you|just|now|and|then|go ahead and|i want you to|i need you to)", after = "(,?( again| for me| please| now| thanks| thank you| for a (moment|second|minute|sec)))*[.!?]*$";
        const string thing = "((youtube|spotify) )?(videos?|movie|film|show|music|songs?|track|album|playlist|podcast|audio|sound|playback|media|youtube|spotify|clip|stream)";
        const string place = "( (that is|that's|thats|which is|i'm|i am))?( (currently|right now|now))?( (playing|watching|listening to|open))?( (currently|right now|now))?( (in|on) (the|my|this) (web )?(browser|" + Browser + "|tab|" + Pc + "|screen|background))*( in " + Browser + ")?( on (youtube|spotify))?( right now)?";
        var t = Clean(s).ToLowerInvariant().Replace('’', '\'');
        bool says(string p) => Rx.Is(t, $"^({polite},? )*({p}){after}");
        var bare = Rx.Replace(Rx.Replace(t, $"^({polite},? )*", "", false), after, "", false);
        if (KnobIn(bare) is { } k) return k;
        if (SettingsIn(bare) is { } page) return page;
        const string its = "( (it|this|that|the|my|whatever|what|whatever's|what's))?( (is|current))?";
        if (says($"(pause|hold){its}( {thing})?{place}|stop (the |my |this |that )?{thing}{place}")) return Media.Pause;
        if (says($"(play|resume|unpause|continue|keep playing|start)( (it|this|that|the|my))?( {thing})?( (playing|again))?{place}") && !says(@"(continue|start|resume)( (it|this|that))?|(play|start)( (the|my))? (youtube|spotify)|(play|start) (.*\b)?(on (youtube|spotify)|spotify (music|songs?|tracks?|playlists?|albums?|podcasts?)|youtube (music|videos|playlists?|songs?|clips?))( .*)?")) return Media.Play;
        if (says("skip( (it|this|that|the))?( (song|video|track|one))?|(play |go to |skip to |put on )?(the )?next (song|video|track)|next one")) return Media.Next;
        if (says("(play |go (back )?to |skip (back )?to |put on )?(the )?previous (song|video|track)|(play |go back to )the last (song|video|track)|go back (a|one) (song|video|track)")) return Media.Previous;
        if (says($"close (all|every|each)( of)?( (the|my|single|open))*( (web|browser|{Browser}|open))* tabs?( (that are |that is )?(currently |right now )?open)?( (that )?i have open)?( (in|on) ({Browser}|my browser|the browser|(my|this|the) {Pc}))?")) return Quick.CloseAll;
        if (says($"close ((all( of)? )?((the|my) )?other (open |browser |{Browser} )?tabs|every other (open |browser |{Browser} )?tab)( (in|on) ({Browser}|my browser|the browser))?")) return Quick.CloseOthers;
        if (says($"close (this|the|the current|my current|current|that) (current )?(web |browser |{Browser} )?tab")) return Quick.CloseTab;
        if (says("(go to |switch to |show( me)? |open )?(the )?next tab")) return Quick.NextTab;
        if (says("(go (back )?to |switch (back )?to |show( me)? |open )?(the )?(previous|last) tab")) return Quick.PreviousTab;
        return null;
    }
    /// <summary>"Skip it", "next one", "hold it": nothing in it says that this is about what is playing.</summary>
    public static bool SaysNoPlayer(string s) => Quickly(s) is { What: Quick.Media } && !Rx.Has(s, @"\b(videos?|movie|film|show|music|songs?|track|album|playlist|podcast|audio|sound|playback|playing|media|youtube|spotify|clip|stream|pause|play|resume|unpause|watching|listening)\b");
    /// <summary>Only "stop": everything that works for the user ends.</summary>
    public static bool IsStop(string s) => Rx.Has(Clean(s).Replace('’', '\''), @"^((ok(ay)?|hey|please|no|wait|now|just),? )*(stop|cancel|abort|halt)( (it|that|this|everything|all( of (it|that|them))?|all tasks|the tasks?|what you('re| are) doing|working))?( now| please| right now)*[.!]*$");

    /// <summary>Each place where a pattern fits, with its groups.</summary>
    internal static List<string[]> Matches(string p, string s) => [.. Rx.Make(p).Matches(s).Select(m => m.Groups.Cast<Group>().Select(g => g.Value).ToArray())];

    // Something the user has plainly asked to close. Only whole sentences of the plainest kind count, because whatever they leave open is simply asked about.

    /// <summary>All but the tabs with these names, as they were said, or but the one in front when there are none. <c>Everywhere</c>: in all windows, and otherwise only in the one in front.</summary>
    public sealed record AllBut(string[] Keep, bool Everywhere)
    {
        public bool Equals(AllBut? o) => o != null && Everywhere == o.Everywhere && Keep.SequenceEqual(o.Keep);
        public override int GetHashCode() => Keep.Length;
    }
    /// <summary><c>Name</c>: in small letters and without spaces; empty for the tab in front (<c>IsAll</c> false) or all tabs (true). <c>IsTab</c>: it was called a tab or page, and so is no app. <c>IsMany</c>: more than one may go.</summary>
    public sealed record Closing(string Name, bool IsTab, bool IsMany, bool IsAll = false, AllBut? But = null)
    {
        public static readonly Closing ThisTab = new("", true, false), AllTabs = new("", true, true, true);
        public static Closing Named(string n, bool isTab, bool isMany) => new(n, isTab, isMany);
        public static Closing Others(bool everywhere, params string[] keep) => new("", true, true, But: new(keep, everywhere));
    }
    public static List<string> Parts(string s) => Letters.Runs(Letters.WithoutAccents(s.ToLowerInvariant()).Replace('’', '\''), "'");
    private static string Name(string s) => string.Concat(Parts(s).Select(p => p.Replace("'", "")));

    /// <summary>What the user wants closed, by the last thing they have said. <paramref name="s"/> has a line for each time they spoke.</summary>
    public static List<Closing> Closings(string s)
    {
        List<Closing> all = [];
        var i = 0;
        foreach (var l in s.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            var t = Rx.Replace(Clean(l).ToLowerInvariant().Replace('’', '\''), "^later the user added: *", "", false);
            var here = OneClosing(t, i++ == 0);
            all = here.Count > 0 && Rx.Is(t, @"\b(also|too|as well)\b") ? [.. all, .. here] : here;
        }
        return all;
    }
    /// <summary>None of these is ever a name, and with one of them in it a sentence isn't plain.</summary>
    private static readonly HashSet<string> noNames = Set("""
        a an the my our your his her their its this that these those it them all both every each any some one ones other others another else rest on in at to from with for about by of off as is are was were be been am i i'm i've i'd i'll we he she they me us
        and or not no nope but if unless until when while where which who what how why whether before after once then than except besides apart instead rather without never don't dont keep leave let stay still only just wait hold stop cancel actually sorry mean meant need
        maybe later tomorrow tonight today soon afterwards monday tuesday wednesday thursday friday saturday sunday morning evening night noon hour hours minute minutes undo reopen nevermind
        unlike excluded spare skip nah leaving keeping excluding sparing minus stays remain remains remaining should finishes finished done old older oldest new newer newest last first second third next previous left right same extra few most many recent whole entire everything anything nothing duplicate duplicates unused open opened current active front
        tab tabs page pages window windows app apps application applications program programs site sites website websites browser browsers web mac pc laptop computer screen
        """);
    internal static HashSet<string> Set(string s) => [.. s.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)];

    internal static bool IsNoName(string s) => Parts(s).Any(noNames.Contains);
    /// <summary><paramref name="isAlone"/>: nothing was said before that "it" could mean.</summary>
    private static List<Closing> OneClosing(string s, bool isAlone)
    {
        static string[]? group(string p, string s) => Matches("^(?:" + p + ")$", s).FirstOrDefault();
        // Up to four words that can be nothing else than a name.
        static bool isName(string s)
        {
            var w = s.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            return w.Length is >= 1 and <= 4 && w.All(x => Rx.Is(x, @"^[\p{L}\p{N}]([\p{L}\p{N}.'+-]*[\p{L}\p{N}'+-])?$")) && !Parts(s).Any(noNames.Contains) && !noNames.Contains(s);
        }
        // One short wish may follow, and nothing that could be about what is to be closed.
        var t = s;
        if (group(@"(.*?)(?:[.;!,] (?:and then |and |then )?| (?:and then|and|then) )(?:(?:also|please|just|now) )*(?:(open|go to|go back to) (.+?)|(?:search|search for|look up|find|play) (.+?))[ .!?]*", s) is { } f)
        {
            HashSet<string> small = ["for", "to", "the", "a", "of", "about", "me", "some", "on"];
            if (!(f[2] == "" ? Rx.Is(f[4], @"^[\p{L}\p{N}.' -]+$") && !f[4].Contains(". ") && !f[4].Contains(" - ") && Parts(f[4]).Count <= 8 && !Parts(f[4]).Any(x => noNames.Contains(x) && !small.Contains(x)) : isName(f[3]))) return [];
            t = f[1];
        }
        const string before = "(?:(?:ok|okay|hey|so|and|then|now|also|please|just|alright|all right|yes|yeah|go ahead and|can you|could you|would you|will you|i want you to|i need you to|i'd like you to),? )*";
        const string after = "(?:,? (?:please|now|right now|right away|immediately|at once|for me|too|as well|thanks|thank you))*[ .!?]*";
        if (group(before + "(close|shut|quit|exit|kill|get rid of|clear|(?:would|do) you mind closing)(?: (?:out|down))?(?: of)? (.+?)" + after, t) is not { } all) return [];
        string verb = all[1], what = all[2];
        if (isAlone && verb is not ("clear" or "quit" or "exit" or "kill") && what is "it" or "this" or "that" or "this one" or "that one") return [Closing.ThisTab];
        const string place = "(?: (?:in|on|from) (?:" + Browser + "|my browser|the browser|this browser|(?:my|this|the) " + Pc + "|my screen))?";
        if (verb != "clear" && group("(?:this|that|the|my)(?: (?:current|open|active|front))?(?: (?:web|browser|" + Browser + "))? (?:tab|page|webpage)(?: (?:here|in front|in front of me|i'm on|i am on|i'm looking at|i am looking at|that is open|that's open))?" + place, what) != null) return [Closing.ThisTab];
        // What they call the page by what is on it.
        if (verb != "clear" && group("(?:this|that|the)(?: (?:current|open))?(?: you ?tube)? (?:video|clip|article|web ?site|site)" + place, what) != null) return [Closing.ThisTab];
        const string every = "(?:all|every|each)(?: single)?(?: of)?(?: (?:the|my))?(?: (?:single|open|current|web|browser|" + Browser + "))* tabs?(?: (?:open|i have|i have open|that i have open|that are open|that are currently open|i've got open))?" + place;
        if (group(every, what) != null) return [Closing.AllTabs];
        if (verb == "clear") return [];
        // "Close the other tab" is about one of them, and nobody knows which.
        if (group("(?:(?:all(?: of)? )?(?:(?:the|my) )?(?:other|rest of (?:the|my))(?: (?:open|web|browser|" + Browser + "))* tabs|every other(?: (?:open|web|browser|" + Browser + "))* tab)" + place, what) != null) return [Closing.Others(false)];
        // "All tabs except this one", "all my tabs but github and gmail".
        if (group(every + ",? (?:except(?: for)?|but(?: not)?|besides|apart from|aside from|other than) (.+?)" + place, what) is { } x)
        {
            if (group("this|(?:this|the|my)(?: (?:current|open|active|front))?(?: (?:one|tab|page))(?: (?:in front|in front of me|i'm on|i am on|i'm looking at|i am looking at))?", x[1]) != null) return [Closing.Others(true)];
            List<string> keep = [];
            foreach (var p in x[1].Replace(", and ", " and ").Replace(", ", " and ").Split(" and "))
            {
                if (group("(?:(?:the|my) )?(.+?)(?: (?:tabs?|pages?|ones?))?", p) is not { } n || !isName(n[1])) return [];
                keep.Add(n[1]);
            }
            return [Closing.Others(true, [.. keep])];
        }
        if (group("(all(?: of)? |both(?: of)? )?(?:the |my )?(tabs?|pages?) (?:about|on|with|for|called|named|from) (?:the )?(.+?)" + place, what) is { } m)
            return isName(m[3]) && !IsBrowser(m[3]) ? [Closing.Named(Name(m[3]), true, m[2].EndsWith('s'))] : [];
        // "The github and the youtube tab", "Spotify and Discord".
        var isTabs = group(".* (?:tabs?|pages?|ones?)" + place, what) != null;
        List<Closing> named = [];
        foreach (var p in (isTabs ? Rx.Replace(what, place + "$", "", false) : what).Split(" and "))
            if (isTabs)
            {
                if (group("(all(?: of)? |both(?: of)? |every )?(?:(?:the|my) )?(.+?)(?: (tabs?|pages?|ones?))?", p) is not { } g || !isName(g[2]) || IsBrowser(g[2])) return [];
                named.Add(Closing.Named(Name(g[2]), true, g[1] != "" || g[3].EndsWith('s')));
            }
            else
            {
                if (group("(?:(?:the|my) )?(.+?) (?:app|application|program)|(.+)", p) is not { } g || !isName(g[1] + g[2])) return [];
                named.Add(Closing.Named(Name(g[1] + g[2]), false, false));
            }
        return named;
    }
    /// <summary>Whether they have named this tab, app or site with exactly these words. <paramref name="count"/>: how many would go.</summary>
    public static bool IsNamed(string words, List<Closing> all, bool tab, int count = 1)
    {
        var w = Name(words);
        return w != "" && all.Any(c => c.Name != "" && c.Name == w && (tab || !c.IsTab) && (c.IsMany || count == 1));
    }
    public static bool MentionsClosing(string s) => Rx.Has(s, @"\b(clos(e|ing)|shut|quit|exit|kill|clear|get(ting)? rid)\b");

    /// <summary>Whether they plainly say "close it" about one thing, as a sentence or a part of one: "find the paper tab and close it", "I'm done here, close this one please".
    /// Enough for a single tab, which can be opened again. With anything in it that could mean the opposite or something else, they are asked.</summary>
    public static bool WantsClosed(string s)
    {
        var last = s.Split("\nLater the user added:")[^1];
        if (Instead(last) != null) return false;
        var t = Clean(last).ToLowerInvariant().Replace('’', '\'');
        if (Rx.Is(t, @"\b(?:don't|dont|do not|never|not|no|stop|without|keep|leave|how|why|when|if|until|unless|after|before|later|remind|did|find out|look up|nevermind|never mind|nvm|wait|apps?|windows?|accounts?|files?|documents?|issues?|\w+n't|but|except|besides|apart|others?|rest|ones|everything|all|every|each|what|which|who|where|does|should|(?:can|may|shall) (?:i|we))\b")) return false;
        // Taken back after it, put off, or words for somebody else: "close it, hold on", "close it, read it to me first", "text Sam: close it".
        if (Rx.Is(t, @"(?s)\b(?:close|shut|get rid of)\b.*\b(?:actually|hold on|hang on|cancel(?= (?:that|it|this)\b| *(?:[.,;:!?\n]|$))|(?<!\bi'm )(?<!\bi am )sorry|mean|meant|kidding|joking|first(?= *(?:[.,;:!?\n]|$))|scratch|forget|changed|second thought|nope|nah|oops|in (?:\w+ )?\w+ (?:hours?|minutes?|mins?|seconds?|while|bit|moment))\b|\b(?:text|tell|message|translate|say|write|reply|answer|type)\b[^.;\n]*[:""“]")) return false;
        const string thing = "(?:it|this|that|(?:this|that|the) (?:one|thing|tab|page|video|article)(?: (?:that )?(?:i'm|i am|i was) (?:on|in|reading|watching|looking at))?)";
        const string plain = "^(?:(?:ok|okay|so|now|also|please|just|then|you can|can you|could you|would you|will you),? )*(?:close|shut|get rid of) " + thing + "(?: (?:please|now|again|too|for me|thanks|thank you))*$";
        return Rx.Replace(t, @"\s*(?:[.,;:!?]+|\b(?:and|then)\b)\s*", "\n", false).Split('\n').Any(p => Rx.Is(p, plain));
    }

    /// <summary>What a task begins with. "Add milk to the list" is no task for later, and a song goes to a music player's queue.</summary>
    private const string verb = @"(?:open|go|find|search|look|check|write|make|create|book|order|send|reply|answer|close|summari[sz]e|read|tell|get|download|compare|show|pull|bring|turn|set|change|fix|clean|update|draft|email|message|figure|research|quit|start|run|play|watch|rename|move|copy|fill|sign|log|print|translate|count|list|buy|see|do)\b";

    /// <summary>When they take back in the same breath what they began with, the wish that they put in its place: "find a flight, actually nvm just open my mail". What is said
    /// last wins. Null when they haven't, or only change a part of it.</summary>
    public static (string Before, string Now)? Instead(string s)
    {
        var t = Clean(s);
        // "Don't actually open it" takes nothing back.
        const string word = @"\bnvm+\b|\bnever ?mind\b|\bscratch that\b|\bforget (?:about )?(?:it|that)\b|\bon second thoughts?\b|\b(?:i )?changed my mind\b|\bno,? wait\b|\bwait,? no\b";
        const string actually = @"(?<!n't )(?<!n’t )(?<!\b(?:not|dont|never|to|you|i|we|they|he|she|it|that|this|is|are|was|were|can|could|would|should|will|did|does|do|have|has|had|what|who|how) )\bactual?l?y\b";
        var m = Rx.Make($@"(?:{word}|{actually})[^\p{{L}}\p{{N}}]*").Matches(t).LastOrDefault();
        if (m == null) return null;
        var now = Rx.Replace(t[(m.Index + m.Length)..], "^(?:(?:just|please|instead|then|and|but|so|no|ok|okay|can you|could you|you can|i want you to|let's|lets),? )+", "");
        // "Actually" alone is said about small things too.
        var wish = m.Value.ToLowerInvariant().StartsWith("actua") ? @"(?:open|show|go to|pull up|bring up|take me|play|watch)\b" : verb;
        if (!Rx.Has(now, "^(?!(?:make|change|set|do) (?:it|that|them) (?!later|now|in|on))" + wish)) return null;
        return (t[..m.Index].Trim(' ', ',', '.', ';', ':', '-', '–', '—'), now);
    }
    /// <summary>Whether they only don't want to see it for the moment: "find me two hotels, don't open anything yet".</summary>
    public static bool IsOnlyYet(string s)
    {
        var clean = Clean(s);
        var rest = Rx.Replace(clean, @"(?:n['’]t|\b(?:dont|not|never|without|no need))\b[^.,;:!?]*\byet\b", "");
        return Background(s) == true && rest != clean && Background(rest) != true;
    }
    /// <summary>Whether the user wants a task's page left behind the button on the pill ("in the background", "don't open it"), or opened (false). Null when they
    /// said neither. By a fixed rule, so that a page never opens against their word: any "not" before "open" counts, and "open it" only as a whole sentence.</summary>
    public static bool? Background(string s)
    {
        if (Instead(s)?.Now is { } now && now != Clean(s)) return Background(now) ?? (Rx.Has(now, @"^(open|show|go to|pull up|bring up|take me)\b") ? false : null);
        // What is running there already is no wish to work there ("what is it doing in the background"), unless it is to stay there.
        const string about = @"(?<!\b(keep|leave|have|want|need|get) (it|that|this|them) )(?<!\b(want|need) you )(?<!\b(this|it|that|should|can|to|must) be )(?<!\b(do|run|start|finish) (all|all the|these|those|the|my|both) )(?<!\b(keep|leave|let|have|continue|go on) )\b(running|playing|going( on)?|happening|working|doing|done|that's|thats|that is|which is|is|are|was|were|tasks?|apps?|agents?)( (right now|now|currently|already|still|there))? (in|on) (the )?back ?ground\b";
        // "Turn down the music in the background", "blur the person in the background", "who is the man in the background": that says what they mean, and not where to work.
        const string the = @"\b(?:the|this|that|these|those|my|his|her|their) (?:(?!newest|latest|best|first|last|top|new|cheapest)[\w-]+ )?", sound = "music|songs?|audio|sound|volume|noise|videos?|tabs?|tv", seen = "person|people|man|woman|guy|objects?|cars?|wall|trees?|sky|buildings?|colou?rs?";
        const string what = @"^(?![^.,;:!?]*\b(?:and|then|while) (?:(?:then|also|please|can you|could you|would you|will you|you) )*" + @"(?:add\b|" + verb + ")" + @"[^.,;:!?]*\bback ?ground\b)((?:(?:ok|okay|hey|um+|uh+|so|please|can you|could you|would you|will you|just|and|then|now),? )*(?:(?:play|put on)\b(?![^.,;:!?]*\b(?:it|(?:that|this)(?= (?:in|on|for|please|now|one|again|video|clip|movie|episode)\b)|videos?|clips?|movies?|episodes?)\b)[^.,;:!?]*|(?:turn|mute|unmute|pause|stop|lower|raise|skip|close)\b[^.,;:!?]*" + the + "(?:" + sound + @")|(?:blur|remove|erase|crop|cut|delete|change|replace)\b[^.,;:!?]*" + the + "(?:" + seen + @")|(?:what|what's|who|who's|whose|which|where|is|are|does|why|how)\b[^.,;:!?]*(?:\bthere (?:an?|any|some) |" + the + ")" + "(?:" + sound + "|" + seen + @"|images?|photos?|pictures?|text|things?))) (?:in|on) (?:the )?back ?ground\b";
        var all = Rx.Replace(Rx.Make(what, false).Replace(Clean(s).ToLowerInvariant().Replace('’', '\''), "$1 going on there"), about, "going on there", false);
        // "Don't open a new tab, use this one" says where, and not that they don't want to see it.
        const string another = @"(n't|\b(dont|do not|not|never|without|no need to|stop|instead of)) open(ing)? (up )?(another|((a|an|any) )?(new|more|other|extra|second|separate|different)) (browser )?(tabs?|windows?|pages?|one)\b";
        var isHere = Rx.Is(all, another) && Rx.Is(all, @"\b(use (this|that|the same|the current|my current|the existing|the open) (one|tab|page|window)|(in|on) (this|that|the same|the current|my current|the existing|the open) (one|tab))\b|\b(right|just|stay|do it|find it|open it) here\b");
        // A no to the background means in front, and so does a rule with an exception.
        var t = Rx.Replace(isHere ? Rx.Replace(all, another, ",", false) : all, @"\bnot in (the )?back ?ground\b|((?<!ca)n't|\b(dont|do not|never|not|no more|stop|instead of|rather than)) ([^\s.,;:!?]+ ){0,5}(in|on) (the )?back ?ground\b|\b(unless|except( when| if)?|only (when|if)) [^.;:!?]*\bback ?ground\b", ",", false);
        if (Rx.Is(t, @"\b(in|on|to) (the )?back ?ground\b")) return true;
        // "Why doesn't this page open" and "is the library not open today" ask something. Only that part of it, because "don't open the page" may follow.
        // A "not" after an "and" goes on with a question for a reason: "why does the page load but not show the pictures". After any other it is a wish: "what does it cost but not open it". "And if not open Gmail" wants it open.
        static string question(string start, string still) => @"(?:^|[.,;:!?] *|\b(?:but|and|so|just|me|out|know|see|check) )(?:(?:ok|okay|hey|um|uh),? )*" + start + @"\b(?:(?!\b(?:without|(?:i|you) (?:do|did)(?:n't|nt| not)|i'll|i will|i'd (?:rather|prefer)|i would (?:rather|prefer)|make sure|(?:and|but|so|then|please|just) (?:please )?never|let'?s not|(?:and|but|then|so(?= (?:that|please|just|i|you|we|it|let|make|keep|no|not|never)\b)) (?!(?:why|how(?! about)|what(?! about)|which|who|whether|if not|is(?! it (?:ok|okay|fine|alright|possible)\b)|are|was|were|does|did|"
            + still + @")\b)|(?:can|could|would|will) you (?:please )?not|don't|dont|do not|no need|avoid)\b)[^.,;:!?])*";
        const string going = @"not (?!bring\b)\w+ing";
        var why = question(@"(?:why|how come)(?: (?:do|did|does|is|are|was|were|wo|ca|have|has)n't| dont)?", @"(?:still |then |also )?not(?! (?:to )?(?:take me\b|(?:open|launch|bring|pull|pop)(?: (?:up|it up))? (?!(?:up|at|on|in|by|for|to|when|if|after|before|until|right|yet|again|now|properly|correctly|fully|quickly|automatically|any ?more|here|there|either|sometimes|today|with|from|as|because)\b)\w|go there\b|show (?:me|us|it|this|that|them|(?:the|any) (?:web ?)?(?:pages?|sites?|websites?|articles?|tabs?))\b))|" + going);
        var other = question(@"(?:(?:what|which|who|when|where|how) )?(?:is|are|was|were|does|did)\b(?! it (?:ok|okay|fine|alright|possible)\b)", going);
        var wish = Rx.Replace(Rx.Replace(t, why, " , ", false), other, " , ", false);
        // "It does not show the price" says what is wrong, and not what they don't want.
        const string no = @"((?<!\b(ca|wo|have|has|had|is|was|are|were|does|did))n't|\b(dont|shouldnt|neednt|never|without|no need|avoid)|\b((rather|prefer)( it)?( if)? (that )?(you|it) )(didn't|didnt|did not|doesn't)|\blet'?s not|(?<!\b(does|did|is|are|was|were|will|would|has|have|had|could) )(?<!'s )\bnot)\b[^.,;:!?]{0,30}\b(open(ing)?(?! (on (mon|tue|wed|thu|fri|sat|sun|week|holi|christ)|until|till|before|after|today|tonight|(right )?now|yet|late|early|24))|show(ing)?|pull(ing)?|bring(ing)?|pop(ping)?|take me|go there|launch(ing)?)\b";
        const string more = @"|((?<!\b(ca|wo|have|has|had|is|was|are|were|does|did))n't|\b(dont|do not|without|no need))\b[^.,;:!?]{0,30}\b(opened|shown)\b|(^|[.,;:!?] *|\b(but|and|please) )(just )?(don't|dont|do not) open\b"
            + @"|\b(make sure|so that|as long as) [^.,;:!?]{0,20}\b(doesn't|does not|don't|do not) (open|show|pop)(?! ([a-z]+ )?(at|on|during|when|after|every time) (?:(?:i|it|(?:my |the )?(?:pc|windows|mac|macbook|laptop|computer|machine)) )?(start(s|ing)?( ?up)?|log(s|ging)? ?(in|on)|login|boot(s|ing)?( up)?|launch|turn(s|ing)? on|restart(s|ing)?|wake(s|ing)?( up)?)\b)|\b(don't|dont|do not|without|no need|let'?s not)\b(?:(?!\b(?:if|whether|know|think|is|it's|are|was|were|see|remember|sure|why|when|what)\b)[^.,;:!?]){0,30}\bopen(ing)?( it| that| this| the page)?( up)? (yet|(right )?now)\b|\bif you (didn't|did not|don't|do not) (open|show|pull|bring)(?![^.;:!?]*\b(yet|already)\b)|\b(it|page) (doesn't|does not) (need|have) to (be )?(open|show)|\bnot (necessary|needed|required) (for you )?to (open|show)"
            + @"|\b(i|you) (didn't|didnt|did not) (really )?(want|ask|tell|say|need|have|mean for)( for)?( you| it| this| that| the page)?( to)? (to )?(open|show|pop|pull|bring)|\bi (don't|dont|do not|didn't) (really )?(need|want|have) to (see|watch|look at)\b|\bopen(ing)? [^.,;:!?]{0,20}\bmyself\b|\bi('ll| will) open\b";
        if (Rx.Is(wish, no + more)) return true;
        return t != all || IsOpenIt(t) ? false : null;
    }
    private const string sounding = @"(?:video|song|music|playlist|album|podcast|episode|movie|film|trailer|clip|stream|track|radio|mix)s?\b(?! games?\b)";
    /// <summary>Whether it names something that is heard.</summary>
    public static bool NamesSound(string s) => Rx.Has(s, @"\b" + sounding);
    /// <summary>Whether it names a game rather than audio or video.</summary>
    public static bool NamesGame(string s) => Rx.Has(s, @"\b(?:games?|wordle|chess|sudoku|solitaire|minesweeper|tetris|checkers|poker|blackjack|mahjong|crossword|puzzles?|hangman|scrabble|pac-?man|pong|snake|2048|tic[- ]?tac[- ]?toe|connect four|battleship|backgammon|monopoly|trivia|quiz)\b");
    /// <summary>Whether something should be playing at the end, and not only be open. What they said last about it counts.</summary>
    public static bool WantsItToPlay(string s) => s.Split(Agent.Added).Reverse().Select(Plays).FirstOrDefault(p => p != null) ?? false;
    /// <summary>Null when it says nothing about it.</summary>
    private static bool? Plays(string s)
    {
        if (Instead(s)?.Now is { } now && now != Clean(s)) return Plays(now) ?? false;
        // Quoted titles are never commands or "no"s.
        var all = Rx.Replace(Clean(s).ToLowerInvariant().Replace('’', '\''), @"[""“][^""”]{1,120}[""”]", " title ", false);
        const string neg = @"(?<!why )\b(?:don't|dont|do not|didn't|did not|never(?! ?mind)|without|no need to|not to|rather not|needn't|shouldn't|should not|instead of|rather than)\b", gap = @"(?:(?!\b(?:just|only|but|and|then|forget|hesitate|stop|until|unless)\b)[^.,;:!?]){0,40}?";
        const string playVerb = @"(?:play(?:ing)?|watch(?:ing)?(?! (?:out|for|over|how|whether|if)\b)|listen(?:ing)? to|hear(?:ing)?(?! (?:about|from|back)\b)|put(?:ting)? (?:on\b|[^.,;:!?]{1,40}\bon\b)|(?:resum(?:e|ing)|continu(?:e|ing))\s+(?:it\b|that\b|this\b|playing\b|(?:[\w'-]+ ){0,5}" + sounding + @")|start(?:ing)?\s+(?:it\b|that\b|this\b|playing\b|(?:[\w'-]+ ){0,5}" + sounding + "))";
        const string noPlay = neg + gap + @"\b" + playVerb, pause = @"\b(?:pause|stop|mute) (?:it|that|this|the (?:video|song|music|audio|track|podcast|movie|film|clip|stream|sound))\b", noPause = @"\b(?:don't|dont|do not|didn't|did not|not|never|without)\b[^.,;:!?]{0,20}\b(?:pause|stop|mute)\b";
        const string silent = @"\b(?:paused|muted|on mute|without (?:the |any )?sound)\b", justOpen = @"\b(?:just|only) (?:want (?:you )?to )?(?:open|show|pull up|bring up)\b|\b(?:open|show)\b[^.,;:!?]{0,20}\binstead\b";
        // "I want to watch the game, what channel is it on?" asks for an answer. Then only `play` and the like are a wish to have it going.
        var asks = Rx.Is(all, @"\b(?:what|which|when|where|who|how|check|tell me|see if)\b|\b(?:find|recommend|suggest)\b(?!.*\b(?:and|then) (?:watch|hear|listen)\b)");
        var seeing = asks ? "" : @"listen to\b|hear\b(?! (?:about|from|back)\b)|watch\b(?! (?:out|for|over|how|whether|if|your|my|his|her|their|our|later|list|history|time|prices?|tower|dog|maker|band|strap|face|store|shop)\b)|";
        var yes = @"(?:^|[,;.:!?]\s*|\b(?:and|then|but|please|now|just|(?:can|could|would|will) (?:you|we)|why (?:don't|not) (?:you |we )?|want to|wanna|(?:i'd|i would) (?:like|love) to|want you to|let me|let's)\s*\b)(?:play\b|unpause\b|put on\b|" + seeing + @"(?:resume|continue)\s+(?:it\b|playing\b|(?:[\w'-]+ ){0,5}" + sounding + @")|start\s+(?:playing\b|(?:[\w'-]+ ){0,6}" + sounding + "))";
        const string yesMore = @"\b(?:get|have|start)\b[^.,;:!?]{1,80}\bplaying\b|\bput\b[^.,;:!?]{1,60}\bon(?=\s*(?:$|[.,;:!?]|please\b|for me\b|and\b|then\b))";
        const string begins = @"^(?:(?:but|and then|and|then|ok|okay|hey|please|now|just|(?:can|could|would|will) (?:you|we)|why (?:don't|not) (?:you |we )?|i (?:want to|wanna|'d like to|'d love to|would like to|would love to|want you to)|want to|wanna|let me|let's)[, ]+)*(?:play|unpause|put on|listen to|hear|watch|resume|start)\b";
        // At the ends of its parts. "And", "but" and "then" are one only when another command or a "no" follows, so that a title like "Simon and Garfunkel" stays whole.
        const string split = @"\s*([.,;:!?]+|\b(?:but|and then|and|then)\b(?=\s+(?:don't|dont|do|not|never|just|only|please|now|then|also|play|watch|listen|hear|put|pause|stop|mute|resume|continue|start|open|show|pull|bring|tell|check|find|let|i|you|we|it|that|this|skip|turn|unpause)\b))\s*";
        bool? verdict = null;
        foreach (var c in Rx.Make(split, false).Replace(all, "\n$1 ").Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            if (Rx.Is(c, silent)) { verdict = false; continue; }
            // What stands right after `play` in the same part is its title ("play Don't Stop the Music"), and no "no".
            var isPlay = Rx.Is(c, begins);
            if (!isPlay && Rx.Make(noPlay, false).Match(c) is { Success: true } m)
            {
                var rest = c[(m.Index + m.Length)..];
                verdict = Rx.Is(rest, yes) || Rx.Is(rest, yesMore);
                continue;
            }
            if (!isPlay && Rx.Is(c, pause) && !Rx.Is(c, noPause)) { verdict = false; continue; }
            if (Rx.Is(c, yes) || Rx.Is(c, yesMore)) { verdict = true; continue; }
            if (Rx.Is(c, justOpen)) verdict = false;
        }
        return verdict;
    }
    /// <summary>Whether a task plainly asks to see a page ("go to", "show me", "find me a video") and asks nothing besides. The model decides the rest.</summary>
    public static bool WantsToSee(string s)
    {
        var t = Clean(s).ToLowerInvariant().Replace('’', '\'');
        if (Background(t) == true || Rx.Is(t, @"\?|\b(tell me|how (many|much|long|old|far|do|does|to)|what|which|when|who|whose|why|whether|summari[sz]e|compare|list|count|check|just|only)\b|\band (?!(then )?(open|play|show|watch|go to|pull up|bring up)\b)")) return false;
        return Rx.Is(t, @"(^|[,.;:] |\b(and|then|please|can you) )(go to|open( up)?(?! an? (issue|ticket|account|case|claim|pr|pull request)\b)|show me|play|watch|pull up|bring up|take me to|find( me)? (an? |the |some |[\w.'-]+ (the )?)?([\w.'-]+ ){0,4}(video|clip|song|trailer|article|recipe|map|picture|photo)s?)\b");
    }
    /// <summary>Whether a wish is nothing more than to have one page opened, so that no model has to look at it: "go to youtube", "search youtube for cats". Everything else, such as
    /// logging in there or finding something, begins with opening the page. When in doubt it is more, because that only takes a moment longer.</summary>
    public static bool IsOnlyOpening(string s)
    {
        var t = (Instead(s)?.Now ?? Clean(s)).ToLowerInvariant().Replace('’', '\'');
        const string polite = "^(?:(?:ok|okay|hey|so|and|then|now|also|please|just|can you|could you|would you|will you|i want you to|i need you to|i want to|go ahead and),? )*";
        if (Rx.Is(t, polite + @"(?:search (?:on |in )?[\w.'-]+(?: [\w.'-]+)? for|search for .+ on|look up .+ on) ")) return !Rx.Is(t, @"(?:\b(?:and|then|to)|,) (?:then )?" + verb);
        return Rx.Is(t, polite + @"(?:go (?:back )?to|open(?: up)?|show me|take me to|bring me to|get me to|pull up|bring up|visit|navigate to|head (?:over )?to|load)\b")
            && !Rx.Is(t, @"\b(?:and|then|after|so|where|while|until|if|how|what|when|why|who|which|log|logged|login|signed|sign|sign-?in|connect|connected|chat|support|agents?|representatives?|reps?|contact|someone|somebody|talk|speak|reach|newest|latest|last|first|recent|cheapest|best|most|my (?:order|bill|account|balance)s?)\b|[,;.] (?:then )?" + verb);
    }
    /// <summary>Whether they want one video and this is only a place where videos are listed.</summary>
    public static bool IsOnlyAList(Uri u, string wish)
    {
        var h = Links.Host(u);
        if (h != "youtube.com" && !h.EndsWith(".youtube.com") || new[] { "/watch", "/shorts/", "/live/", "/playlist" }.Any(Links.PlainPath(u).StartsWith)) return false;
        return Rx.Is(Clean(wish).ToLowerInvariant(), @"\b(video|clip|song|trailer|episode|play|watch)\b");
    }
    /// <summary>Whether the user has put this off themselves: "find me a flight later", "add … to the queue". Then what is left without those words, otherwise null. Everything else is
    /// for now, also what only sounds like it, such as a video for "watch later", a reminder or the queue of a music player.</summary>
    public static string? Later(string s)
    {
        static string big(string s) => s[..1].ToUpperInvariant() + s[1..];
        // "Find a flight later, nvm open it now" is for now, and "open it, no wait, do it later" isn't.
        if (Instead(s) is { Before: not "" } i) return Later(i.Now) is { } l ? l.ToLowerInvariant() is "do it" or "do that" ? big(i.Before) : l : null;
        var t = Clean(s);
        const string done = "(?:when|once|after) (?:you(?:'re| are|’re)|(?:that|this|it)(?:'s|’s| is)|you(?:'ve| have|’ve)) (?:done|finished|through|ready)(?: with (?:that|this|it|everything|the (?:other|rest)[^,.]*))?", put = "(?:add|put|queue|line)(?: up)?";
        // The list of this app, and not one of theirs, such as what they have to do or buy: "the list" alone is theirs.
        const string place = "(?:to|on|in|at) (?:(?:the |my |your )?(?:very )?(?:(?:end|back|bottom) of (?:the |my |your )?)?(?:queue|line|waiting list)|(?:the (?:end|back|bottom) of )?(?:your (?:task )?list|the task list)|(?:the (?:end|back|bottom) of )?your tasks)", polite = "(?:(?:ok|okay|hey|please|and|then|also|can you|could you|just),? )*", end = "(?:,? (?:please|for me|thanks|thank you))*[.!?]*$";
        // "Tell Grace I'll call her later": that is part of what they want said.
        const string isSaid = @"\b(i|we|you|he|she|it|they)( |['’])(ll|d|m|re|s|am|are|is|can|can['’]t|could|would|should|may|might|have|has|want|need)\b|\b(tell|say|reply|answer|write|send|message|email)\b.*\b(i|we|he|she|they)\b|\btell .*\bto \w|\b(until|till|not)$";
        string? rest(string p, int n = 1)
        {
            if (Matches("^" + polite + p, t).FirstOrDefault() is not { } m || m.Length <= n) return null;
            var g = m[n].Trim(' ', ',', '.', ';', ':', '-', '–', '—');
            return Rx.Has(g, "^" + polite + verb) ? big(g) : null;
        }
        if (Rx.Has(t, @"\b(remind|reminder|alarm|timer|snooze|sooner or later|watch later|read later|buy later|for later|later (today|tonight|this|that|in|on|at|than|version|episode|one|date|train|flight)|(see|talk to|call|text) you later|(talk|speak|chat|catch up|ttyl) later|(message|text|dm|tell|e-?mail|send|reply to|answer|write|write to) (my )?(?!(?:the|a|an|it|this|that|them|down|up|my|me)\b)[\w'’]+(,? | (?!(?:the|an?|my|his|her|their|our|your|that|this|it|some)\b)[\w'’]+, )(let['’]?s|maybe|probably|ok|okay|sure|yes|no|not|sorry|thanks|call|meet|come|hey|hi)\b[^.;!?]* later|\w+ (minutes?|hours?|days?|weeks?|months?|years?) later)\b")) return null;
        if ((rest("(?:later(?: on)?|after that|afterwards|" + done + "),? (.+?)" + end) ?? rest("(.+?),? (?:do (?:it|that) )?" + done + end)) is { } a && (!Rx.Has(a, isSaid) || Rx.Has(t, "^" + polite + "(?:later|after|when|once)"))) return a;
        // "Check if it's going to rain later" and "find a place that's open later" are about later, and for now.
        if (rest("(.+?),? (?:later(?: on)?|after that|afterwards)" + end) is { } b && !Rx.Has(b, @"\b(if|whether|what|when|who|whose|whom|which|where|why|how|that's|going to|gonna|will|was|were|happen(s|ed|ing)?|leaving|starting|playing|showing|airing|arriving|coming|opening|closing|streaming)\b|\w \w*\bopen$|(is|are|'s|’s|be|stays?|still) open\b|" + isSaid)) return b;
        if (Rx.Has(t, @"\b(songs?|music|tracks?|albums?|playlists?|spotify|podcasts?|episodes?|cart|wish ?list|shopping|grocer(y|ies))\b")) return null;
        // "The end" alone is more often that of what they are writing than that of our list.
        return rest("(.+?)[,.;:]? (?:and |but |then )*" + put + " (?:it|this|that) " + place + end) ?? rest(put + " (?:(?:this|it|that) )?" + place + "[:,.]? (?:to )?(.+?)" + end) ?? rest(put + " (?:a task )?(?:to )?(.+?) " + place + end);
    }
    /// <summary>Only "go on", said about what isn't finished.</summary>
    public static bool IsGoOn(string s) => Rx.Is(Clean(s).ToLowerInvariant(), @"^(ok(ay)?,? |yes,? |please )*(go on|continue|keep (going|working)|carry on|go ahead|finish|do the rest|resume)( (it|that|this|please|with (it|that|this)|from (there|here)|(from )?where you (left off|stopped)))*[.!]*$");
    /// <summary>Only "open it", said about what is there already.</summary>
    public static bool IsOpenIt(string s) => Rx.Is(Clean(s).ToLowerInvariant(), openIt);
    /// <summary>What will be typed, whole. Null when it is too long to be shown.</summary>
    public static string? Typed(string s)
    {
        var c = Clean(s.Replace("\r\n", "\n").Replace("\n", " ⏎ "));
        return c.Signs() > 400 ? null : Quote(c, 400);
    }
    /// <summary>Marks that only we may set, taken out of what a window shows, so nothing in it can pass for the user's words.</summary>
    public static string Unmarked(string s) => Rx.Replace(s, @"<(?=\s*/?\s*(user_says|window_now|done_before|asked_before))", "‹");
}
