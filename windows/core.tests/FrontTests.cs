namespace Understudy.Tests;

/// <summary>The user's own tasks, in front of them. A stand-in takes the place of their browser everywhere here.</summary>
public abstract class BrowserTests : Checks
{
    private protected const string human = "<page title='Just a moment...'><p>Verify you are human</p></page>";
    private static string? Site(Uri u, double age) => u.AbsolutePath switch
    {
        "/news" => "<page title='News'><header><a href='/login'>Log in</a></header><h1>The bridge is open again</h1><a href='https://chase.com/x'>Your bank</a><a href='https://mine.example/start'>My page</a></page>",
        "/start" => $"<page title='Start of {u.Host}'><h1>Hello Ada</h1><a href='/news'>News</a><a href='https://other.example/start'>Other</a><a href='/logout'>Sign out</a></page>",
        "/recipe" => $"<page title='Pancakes'><h1>Pancakes of {u.Host}</h1></page>",
        "/late" => $"<page title='Order'><h1>Hello Ada, your code is 482913</h1>{(age > 0.7 ? "<button>Log out</button>" : "")}</page>",
        "/player" => "<page title='Pancakes'><h1>Pancakes</h1><button label='Settings'/></page>",
        "/notice" => "<page title='Pancakes'><h1>Pancakes</h1><button>Accept</button><button>Preferences</button></page>",
        "/odd" => "<page title='Odd'><h1>Hello Ada</h1><button>Log out</button><a href='https://other.example/x|y?z=48213'>Other</a></page>",
        "/pad" or "/" when u.Host == "pad.example" => "<page title='Pad'><h1>Enter the code</h1><input label='Code'/></page>",
        "/repo" => "<page title='New file'><button label='User navigation'/><textarea label='File'/><button>Commit changes</button></page>",
        "/messages" => "<page title='Messages'><h1>From Grace: see you at 5</h1></page>",
        "/note" or "/forms/note" => "<page title='Note'><a href='/login'>Log in</a><input label='Note'/><a href='/news'>News</a><button>Add one</button></page>",
        "/login" => "<page title='Sign in'><form><input label='Username'/><input type='password' label='Password'/></form></page>",
        "/settings/keys" => "<page title='Keys'><h1>Private things</h1><a href='/logout'>Sign out</a></page>",
        "/projects" => "<page title='Projects'><li><p>Atlas (old)</p><button asks='Delete this project?' does='delete'>Delete</button></li><li><p>Atlas (new)</p><button asks='Delete this project?' does='other'>Delete</button></li></page>",
        "/tab" => "<page title='Tab'><h1>First</h1><a href='/note' target='_blank'>Open the note</a><button covered='1' label=''>x</button><button opens='/recipe'>Show the recipe</button></page>",
        _ => "<page title='Something'><h1>Something</h1></page>",
    };
    /// <summary>With as much to read as a real page has.</summary>
    private protected readonly PretendBrowser browser = new((u, age) => Site(u, age)?.Replace("</page>", "<p>And a few more words that say nothing in particular about anything.</p></page>"));
    private protected Front Of(Front.Waiting? turn = null, Func<string, string, Task<bool>>? sure = null, Front.Waiting? proof = null, IDesktop? desktop = null, Scene? scene = null, int id = 0) =>
        new(browser, desktop ?? new PretendDesktop(), m => Task.FromResult($"did {m}"), turn ?? ((_, _) => Task.FromResult(false)), sure ?? ((_, _) => Task.FromResult(false)), proof: proof, scene: scene, id: id);
    /// <summary>Asks as the app does. <paramref name="mail"/> hears whose mail or messages it is about.</summary>
    private protected static Session Begin(Front f, string wish = "", Session.Ask? ask = null, Func<string, bool>? mail = null, Session.Known? known = null)
    {
        var grant = new Front.Grant();
        Session s = null!;
        return s = new Session(true, async (t, _) => await f.Surface(t) ?? throw new Failure("only the browser here"), ask ?? ((_, _) => Task.FromResult(false)), f, login: Front.Login(grant, (site, place) => s.IsMeant(site, place), (_, _, at) => Task.FromResult(mail?.Invoke(at) ?? false)), asks: () => grant.Asks, known: known) { Wish = wish };
    }
    private protected int Find(string text, string name, int nth = 0)
    {
        var all = Rx.Make(@"\[(\d+) [a-z]+ """ + name).Matches(text);
        if (all.Count <= nth) { Fail($"no {name} in {text}"); return -1; }
        return int.Parse(all[nth].Groups[1].Value);
    }
    private protected static Act Click(int id) => new("click", id: id);
}

/// <summary>One tab of the user's browser.</summary>
public sealed class FrontTests : BrowserTests
{
    [Fact] public void ATabIsClosedUntilItsSiteIsLetIn() => Loop.Run(async () =>
    {
        browser.Add("https://private.example/diary"); // the user's own tab
        var s = await BrowserSurface.Open(U("https://www.shop.example/projects"), browser);
        await s.Settle();
        Expect(!(await s.Read()).Text.Contains("Atlas"));
        Expect(await s.About(Click(1)) == null);
        Expect((await s.Do(Click(1)))?.Contains("Look first") == true);
        s.Accept("shop.example", true);
        var v = (await s.Read()).Text;
        Expect(v.Contains("in front of them (https://www.shop.example/projects)") && v.Contains("Atlas (old)"), v);
        // The page's own question is a dialog, and the rules know which button of it is a yes.
        var delete = Click(Find(v, "Delete"));
        Expect((await s.Row(delete)).Contains("Atlas (old)"));
        await s.About(delete);
        Expect(await s.Do(delete) == null);
        await s.Settle();
        v = (await s.Read()).Text;
        Expect(v.Contains("the page asks something") && v.Contains("Delete this project?"), v);
        Expect((await s.Do(delete))?.Contains("waits for an answer") == true, "nothing behind it is pressed meanwhile");
        var ok = Click(Find(v, "OK"));
        var c = await s.About(ok);
        Expect(Rules.Judge(ok, c).Is == Is.Ask, $"{c}");
        var no = Click(Find(v, "Cancel"));
        Expect(Rules.Judge(no, await s.About(no)).Is != Is.Ask);
        await s.About(ok);
        // A question that has just come up lets the first press go by.
        browser.Deaf = 9;
        Expect((await s.Do(ok))?.Contains("still there") == true && !browser.Last.Done.ContainsKey("delete"));
        browser.Deaf = 1;
        await s.About(ok);
        Expect(await s.Do(ok) == null && browser.Last.Done["delete"] == 1);
        // The user closes a tab of theirs.
        browser.Remove(browser.All[0]);
        Expect((await s.Read()).Text.Contains("Atlas (new)"));
        await s.Close();
        Expect(browser.All.Count == 1, "it stays with the user");
        Expect(!browser.Read.Any(a => a.Contains("private.example")));
        Expect(await Throws<OperationCanceledException>(() => s.Read()));
    });
    [Fact] public void ATabThatWasOpenStaysOnItsPage() => Loop.Run(async () =>
    {
        browser.Add("https://shop.example/start");
        var s = BrowserSurface.Of((await browser.Tabs())[0], browser);
        s.Accept("shop.example", true);
        Expect(!await s.Go(U("https://shop.example/news")));
        Expect((await s.Do(new("goto", "https://shop.example/news")))?.Contains("stays on its page") == true);
        Expect(browser.All[0].Address.EndsWith("/start"));
    });
    /// <summary>The user closes ours, and others of the same site are open.</summary>
    [Fact] public void ATabOfTheirsIsNeverTakenForOurs() => Loop.Run(async () =>
    {
        browser.Add("https://mine.example/start");
        var s = await BrowserSurface.Open(U("https://paper.example/news"), browser);
        await s.Settle();
        s.Accept("paper.example", false);
        await s.Read();
        browser.Remove(browser.Last);
        browser.Add("https://paper.example/note");
        Expect(await s.Here() == null);
        Expect(!await s.Go(U("https://other.example/news")) && !browser.Log.Any(l => l.StartsWith("go")));
        Expect((await s.Do(Click(2)))!.Contains("closed the tab") && browser.Last.Address.EndsWith("/note"));
    });
    /// <summary>A button can open a tab as well. One that the user opens at that moment is theirs.</summary>
    [Fact] public void ATabThatTheyOpenIsTheirs() => Loop.Run(async () =>
    {
        async Task<(BrowserSurface, Pass)> open()
        {
            var pass = new Pass();
            pass.Begin();
            var s = await BrowserSurface.Open(U("https://shop.example/tab"), browser, pass: pass);
            await s.Settle();
            s.Accept("shop.example", true);
            return (s, pass);
        }
        async Task press(BrowserSurface s, string name) { var a = Click(Find((await s.Read()).Text, name)); await s.About(a); Expect(await s.Do(a) == null, name); }
        var (s, _) = await open();
        await press(s, "Show the recipe");
        await s.Settle();
        Expect((await s.Here())?.AbsolutePath == "/recipe");
        // They have pressed something just before, so it may be theirs.
        (s, var p) = await open();
        p.Press();
        await press(s, "Show the recipe");
        await s.Settle();
        Expect((await s.Here())?.AbsolutePath == "/tab" && browser.All.Count == 4, "what was open before is on show again");
        // A link says where it leads.
        p.Press();
        await press(s, "Open the note");
        await s.Settle();
        Expect((await s.Here())?.AbsolutePath == "/note");
        (s, p) = await open();
        await press(s, "Open the note");
        p.Press();
        browser.Add("https://own.example/diary", s.Tab.Window);
        await s.Settle();
        Expect((await s.Here())?.Host != "own.example" && !browser.Read.Any(a => a.Contains("own.example")));
    });
    /// <summary>A link that opens a tab of its own takes the task along.</summary>
    [Fact] public void ALinkIntoANewTab() => Loop.Run(async () =>
    {
        var s = Begin(Of(), "open the note on paper.example");
        var r = await s.Open("https://paper.example/tab");
        var there = await s.Do([Click(Find(r.Text, "Open the note"))]);
        Expect(there.Text.Contains("Add one") && browser.All.Count == 2 && browser.All[0].Window == browser.All[1].Window, there.Text);
        await s.Do([Click(Find(there.Text, "Add one"))]);
        Expect(browser.Last.Done["Add one"] == 1);
    });
    /// <summary>A checkbox that vanishes when ticked returns at once, and a field that keeps its old value waits at most 2 seconds outside Firefox.</summary>
    [Fact] public void TickingAndStuckFieldsDoNotWaitSixSeconds() => Loop.Run(async () =>
    {
        var s = await BrowserSurface.Open(U("https://shop.example/todo"), browser);
        browser.Put(browser.Last, "https://shop.example/todo", "<page title='Tasks'><checkbox label='Buy milk' gone='1'/><checkbox label='Flickers' blink='1'/><input label='Fixed' stuck='1'/></page>");
        s.Accept("shop.example", false);
        var text = (await s.Read()).Text;
        int box = Find(text, "Buy milk"), blink = Find(text, "Flickers"), field = Find(text, "Fixed");
        var tick = new Act("set", "on", box);
        await s.About(tick);
        var began = Awake.Now;
        Expect(await s.Do(tick) == null && Awake.Now - began < 1.5, $"took {Awake.Now - began:0.00} s");
        // Missing for one look only while redrawing does not count as done.
        var flicker = new Act("set", "on", blink);
        await s.About(flicker);
        Expect((await s.Do(flicker))?.Contains("did not change") == true, "a box gone for one look must not count as done");
        var write = new Act("set", "hello", field);
        await s.About(write);
        began = Awake.Now;
        var res = await s.Do(write);
        Expect(res?.Contains("now shows") == true && Awake.Now - began < 3.5, $"{res} in {Awake.Now - began:0.00} s");
        await s.Close();
    });
}

/// <summary>What is opened and read without a question, and what isn't.</summary>
public sealed class GettingInTests : BrowserTests
{
    /// <summary>They ask for a page and it is there: nothing to allow and nothing to press, also one link further, and where they are signed in.</summary>
    [Fact] public void WhatTheyAskForIsThereWithoutAQuestion() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "open the news", (q, _) => { asked.Add(q); return Task.FromResult(false); }, m => { asked.Add(m); return false; });
        var r = await s.Open("https://paper.example/news");
        Expect(r.Text.Contains("The bridge is open again") && browser.IsSeen(browser.All[0].Window), r.Text);
        var there = await s.Do([Click(Find(r.Text, "My page"))]);
        Expect(there.Text.Contains("Hello Ada") && asked.Count == 0, $"{there.Text} {string.Join(' ', asked)}");
        Expect(browser.All.Count == 1, "one tab for the whole task");
    });
    [Fact] public void ANoKeepsThePageClosed() => Loop.Run(async () =>
    {
        var s = Begin(Of(), "what is new on mine");
        var r = await s.Open("https://mine.example/messages");
        Expect(r.Failed && !r.Text.Contains("Grace") && r.Text.Contains("The user said no") && !r.Text.Contains("mine.example") && s.Refused, r.Text);
        Expect((await s.Do([Click(1)])).Failed);
    });
    /// <summary>An address can carry away what was read, so from then on it is asked before it is opened, and not only before it is read.</summary>
    [Fact] public void AfterReadingAnotherSiteIsAskedAboutFirst() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "", (q, how) => { asked.Add(q + " " + how); return Task.FromResult(false); });
        Expect((await s.Open("https://mine.example/start")).Text.Contains("Hello Ada"));
        var r = await s.Open("https://paper.example/news?note=Ada");
        Expect(asked.SequenceEqual(["May I go on to paper.example, after reading mine.example? opens https://paper.example/news?note=Ada"]), string.Join(' ', asked));
        Expect(r.Failed && !browser.Log.Any(l => l.Contains("paper.example")) && browser.All[0].Address.Contains("mine.example"));
    });
    /// <summary>Also to one that needs no login, in a second tab, and by a search engine's own link.</summary>
    [Fact] public void WhatWasReadGoesNowhereWithoutAYes() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var says = false;
        var s = Begin(Of(), "", (q, _) => { asked.Add(q); return Task.FromResult(says); });
        Expect((await s.Open("https://mine.example/start")).Text.Contains("Hello Ada"));
        foreach (var a in new[] { "https://old.example/news?note=Ada", "https://duckduckgo.com/l/?uddg=https%3A%2F%2Fpaper.example%2FAda", "https://duckduckgo.com/?q=!g+Ada" })
            foreach (var keep in new[] { false, true }) Expect((await s.Open(a, keep: keep)).Failed, a);
        Expect(asked.Count == 6 && asked[0] == "May I go on to old.example, after reading mine.example?" && !browser.Log.Any(l => l.Contains("old.example") || l.Contains("duckduckgo")), string.Join('\n', asked));
        Expect(!(await s.Open("https://duckduckgo.com/?q=weather+in+Lisbon")).Failed && asked.Count == 6, "a plain search is no trouble");
        // By a page of the same site that leads on to another one.
        foreach (var a in new[] { "https://mine.example/url?q=https%3A%2F%2Fpaper.example%2F%3Fnote%3DAda", "https://mine.example/out/https://paper.example/Ada" }) Expect((await s.Open(a)).Failed && asked[^1] == "May I go on to paper.example, after reading mine.example?", a);
        Expect((await s.Do([new("goto", "https://mine.example/url?q=//paper.example/Ada")])).Failed && asked.Count == 9);
        Expect(!(await s.Open("https://mine.example/news?from=start")).Failed && asked.Count == 9);
        says = true;
        Expect(!(await s.Open("https://old.example/note", keep: true)).Failed && asked.Count == 10);
        Expect(!(await s.Open("https://old.example/news")).Failed && asked.Count == 10, "once in a task");
        // A front page tells a site nothing but that somebody is there. Still, only one that they have named, or where it was before, opens by its address.
        Expect(!(await s.Open("https://old.example/", keep: true)).Failed && asked.Count == 10);
        var r = await s.Open("https://www.paper.example/", keep: true);
        Expect(r.Failed && r.Text.Contains("Look for paper.example with a search") && asked.Count == 10, r.Text);
        s.Wish = "tell me what is new on paper.example";
        Expect(!(await s.Open("https://www.paper.example/", keep: true)).Failed && asked.Count == 10);
    });
    /// <summary>A task that goes on later, or out of sight, is told what was read before. So it asks just the same, and a yes from before still counts.</summary>
    [Fact] public void WhatWasReadBeforeCountsWhenItGoesOn() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var says = false;
        var known = new Session.Known();
        Session go(Session.Known k) => Begin(Of(), "", (q, _) => { asked.Add(q); return Task.FromResult(says); }, known: k);
        Expect((await go(known).Open("https://mine.example/start")).Text.Contains("Hello Ada") && known.Read.SequenceEqual(["mine.example"]) && known.Seen.Contains("mine.example"));
        // As it is saved with the task, and read again.
        Expect((await go(new(known.Read, known.Seen)).Open("https://paper.example/news?note=Ada")).Failed);
        Expect(asked.SequenceEqual(["May I go on to paper.example, after reading mine.example?"]), string.Join(' ', asked));
        // Only its front page, which the user hasn't named.
        Expect((await go(new(known.Read, known.Seen)).Open("https://paper.example")).Text.Contains("after reading mine.example") && asked.Count == 1);
        says = true;
        Expect(!(await go(known).Open("https://paper.example/news?note=Ada")).Failed && asked.Count == 2);
        Expect(!(await go(known).Open("https://paper.example/news?note=Bo")).Failed && asked.Count == 2, "asked once for the task");
    });
    [Fact] public void AGotoToAnotherSiteOpensIt() => Loop.Run(async () =>
    {
        var s = Begin(Of());
        await s.Open("https://one.example/recipe");
        var r = await s.Do([new("goto", "https://two.example/note"), new("find", "Add one")]);
        Expect(!r.Failed && r.Text.Contains("\"Add one\" is there 1 time") && r.Text.Contains("Log in") && !r.Text.Contains("Nothing changed"), $"the whole new page: {r.Text}");
        Expect(browser.All.Count == 1 && s.SeenLink == "https://two.example/note", s.SeenLink ?? "");
        // A number was for the page before, where the same one is something else.
        var back = await s.Do([new("goto", "https://one.example/repo"), Click(1) with { Harmless = true }]);
        Expect(!back.Failed && back.Text.Contains("Commit changes") && back.Text.Contains("was not done"), back.Text);
        Expect(browser.All[0].Done.Count == 0);
    });
    /// <summary>With everything that is checked when a page is opened.</summary>
    [Fact] public void ButNotPastTheRules() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "", (q, _) => { asked.Add(q); return Task.FromResult(false); });
        await s.Open("https://mine.example/start");
        Expect((await s.Do([new("goto", "https://two.example/news?note=Ada")])).Failed && asked.SequenceEqual(["May I go on to two.example, after reading mine.example?"]), string.Join(' ', asked));
        s = Begin(Of());
        await s.Open("https://mine.example/start");
        Expect((await s.Do([new("goto", "https://www.paypal.com/")])).Failed && s.Refused);
        Expect(!browser.Log.Any(l => l.Contains("two.example") || l.Contains("paypal")) && browser.All.All(p => p.Address.Contains("mine.example")));
    });
    /// <summary>A tab of theirs stays on its page.</summary>
    [Fact] public void TheirOwnTabStays() => Loop.Run(async () =>
    {
        browser.Add("https://one.example/recipe");
        var s = Begin(Of(), "what does this page say");
        Expect((await s.Open("", tab: "")).Text.Contains("Pancakes of one.example"));
        var r = await s.Do([new("goto", "https://two.example/recipe")]);
        Expect(!r.Failed && r.Text.Contains("Pancakes of two.example"), r.Text);
        Expect(browser.All.Count == 2 && browser.All[0].Address == "https://one.example/recipe");
    });
    [Fact] public void ANumberOfNothing() => Loop.Run(async () =>
    {
        static Act act(string s) => Act.From(System.Text.Json.JsonDocument.Parse(s).RootElement);
        Expect(act("""{"do":"scroll","id":0,"text":"down"}""").Id == null && act("""{"do":"scroll","id":4}""").Id == 4 && act("""{"do":"click","id":0}""").Id == 0 && act("""{"do":"set","id":0}""").Id == 0);
        var s = Begin(Of());
        await s.Open("https://one.example/recipe");
        Expect((await s.Do([act("""{"do":"click","id":0}""")])).Failed);
    });
    /// <summary>The frame of a search is there at once, and the results come a moment later.</summary>
    [Fact] public void ASearchIsReadWithItsResults() => Loop.Run(async () =>
    {
        const string words = "<p>Otters live in rivers. Otters live in rivers. Otters live in rivers.</p>";
        browser.Pages = (u, age) => $"<page title='Search'><a href='https://duckduckgo.com/about'>About</a>{words}{(u.AbsolutePath == "/" && age > 0.4 ? "<a href='https://one.example/'>The first result</a>" : "")}</page>";
        var s = Begin(Of());
        // Opened once more, the same search loads anew, and its results come late again.
        for (var k = 0; k < 2; k++) { var r = await s.Open("https://duckduckgo.com/?q=otters"); Expect(r.Text.Contains("The first result"), r.Text); }
        // One without results of the usual kind is waited for once, and not at every look.
        await s.Open("https://duckduckgo.com/pictures?q=otters");
        var start = Awake.Now;
        await s.Look(isBrief: true);
        Expect(Awake.Now - start < 1, $"{Awake.Now - start}");
        await s.Open("https://duckduckgo.com/about");
        await s.Do([new("goto", "back")]);
        Expect((await s.Open("https://duckduckgo.com/?q=otters")).Text.Contains("The first result"));
        foreach (var (a, isOne) in new[] { ("https://www.youtube.com/results?search_query=x", true), ("https://duckduckgo.com/?q=x&ia=web", true), ("https://duckduckgo.com/", false), ("https://duckduckgo.com/?q=", false), ("https://shop.example/?q=x", false) }) Expect(BrowserSurface.IsSearch(a) == isOne, a);
    });
    /// <summary>Taking up the same tab once more goes on in it, also with other tasks around. It is not somebody else's page then, and nobody has closed it.</summary>
    [Fact] public void TheSameTabOnceMoreIsStillOpen() => Loop.Run(async () =>
    {
        browser.Add("https://mine.example/start?a|b");
        var scene = new Scene(new Desk(null, (_, _, _) => Task.FromResult(new Finish(JobState.Done, ""))));
        var s = Begin(Of(scene: scene, id: 1), "make my mine tab bigger");
        for (var k = 0; k < 3; k++)
            foreach (var tab in new[] { "mine", "" }) { var r = await s.Open("", tab: tab); Expect(r.Text.Contains("Hello Ada") && r.Text.StartsWith("The window now") && !r.Failed, r.Text); }
        Expect(browser.All.Count == 1);
    });
    /// <summary>Every place an address leads on to counts, however it is written.</summary>
    [Fact] public void WhereAnAddressLeads()
    {
        static List<string>? hosts(string s) => Session.Behind(U(s))?.Select(Links.Host).Where(h => h != "").Order(StringComparer.Ordinal).ToList();
        foreach (var (a, h) in new (string, string[])[]
        {
            ("https://www.google.com/url?continue=https://www.google.com/&q=https://evil.example/?d=x", ["evil.example", "www.google.com"]), ("https://a.example/url?q=https://google.com@evil.example/x", ["evil.example"]), ("https://a.example/url?q=https://1.2.3.4/x", ["1.2.3.4"]),
            ("https://a.example/url?q=https%253A%252F%252Fevil.example%252F&x=%25ZZ", ["evil.example"]), ("https://a.example/r?u=//evil.example/x", ["evil.example"]), ("https://a.example/r?u=https:/%5Cevil.example/x", ["evil.example"]), ("https://a.example/r?u=ht%09tps://evil.example", ["evil.example"]), ("https://a.example/r/https://b.example:8080/c", ["b.example"]),
            ("https://a.example/r?u=https://google.com%26a@evil.example/", ["evil.example", "google.com"]), ("https://a.example/s?q=why+does+https:+matter", []), ("https://www.google.com/url?q=https%3A%2F%2Fgoogle.com%252F@evil.example%2F%3Fd%3Dx", ["evil.example", "google.com"]), ("https://www.google.com/amp/s/evil.example/x", ["evil.example"]), ("https://a.example/translate?u=evil.example/x&v=1.2.3", ["evil.example"]), ("https://a.example//evil.example/", ["evil.example"]), ("https://a.example/i?domain=x.evil.example", ["x.evil.example"]),
            ("https://a.example/url?q=https%3A%2F%2Fa.example%2Furl%3Fq%3Dhttps%253A%252F%252Fa.example%252Furl%253Fq%253Dhttps%25253A%25252F%25252Fa.example%25252Furl%25253Fq%25253Dhttps%2525253A%2525252F%2525252Fevil.example", ["a.example", "evil.example"]), ("https://www.google.com/amp/s/a@evil.example/x", ["evil.example"]), ("https://a.example/questions/11227809/why?tab=1", []), ("https://a.example/docs/index.html?file=report.pdf&v=1.2", []), ("https://a.example/a/b?c=d&t=12:30", []),
        }) Expect(hosts(a)?.SequenceEqual(h) == true, $"{a} {string.Join(' ', hosts(a) ?? ["null"])}");
        // Written in another way it has to lead somewhere all the same, whatever .NET calls that place.
        foreach (var a in new[] { "https://a.example/url?q=https://16909060/", "https://a.example/r?u=https://evil%E3%80%82example/x", "https://www.google.com/amp/s/evil.example./x", "https://www.google.com/amp/s/16909060/x", "https://www.google.com/amp/s/[2001:db8::1]/x", "https://www.google.com/amp/s/0x1020304/x" }) Expect(hosts(a) is not { Count: 0 }, a);
        foreach (var a in new[] { "https://chase%2Ecom/", "http://a%E3%80%82example/", "https://a%00.example/" }) Expect(Session.TargetOf(a) is not Target.Page, a);
        Expect(Session.TargetOf("https://a.example/x%2Ey") is Target.Page && Session.TargetOf("https://münchen.example/") is Target.Page);
        foreach (var a in new[] { "https://example.org", "https://www.example.org/", "https://bbc.co.uk/" }) Expect(Session.IsFrontPage(U(a)), a);
        foreach (var a in new[] { "https://SECRET-1-2-3-4.nip.io/", "https://secret.github.io/", "https://[2001:db8:5345:4352:4554:1::1]/", "https://16909060/", "https://1.2.3.4/", "https://secret.example.org/", "https://example.org/a", "https://example.org/?a", "https://example.org/#a", "https://a@example.org/", "https://example.org:8443/", "https://SECRET%2Eexample.org/", "https://SECRET%E3%80%82example.org/", "https://SECRET.govt.cc/", "https://SECRET.nhs.io/", "https://SECRET.go.to/", "https://example.org./", "https://0x7f.0x1/" }) Expect(Links.Parse(a) is not { } u || !Session.IsFrontPage(u), a);
    }
    /// <summary>A click leads to a bank, and the next step of the same call would type there.</summary>
    [Fact] public void ABankIsNamedNowhere() => Loop.Run(async () =>
    {
        Task<bool> turn(string site, Func<Task<bool>> _) { Fail($"asked to sign in at {site}"); return Task.FromResult(false); }
        var s = Begin(Of(turn), "", (_, _) => Task.FromResult(true));
        await s.Open("https://mine.example/start");
        var r = await s.Open("https://paper.example/news", keep: true);
        var bank = Find(r.Text, "Your bank");
        var there = await s.Do([Click(bank), new("set", "Ada", bank)]);
        Expect(there.Failed && !(there.Text + string.Concat(s.Log) + s.SeenLink).Contains("chase"), $"{there.Text} {string.Join(' ', s.Log)}");
        // It gets there by itself, just before the model says that a sign-in is needed.
        var t = Begin(Of(turn));
        await t.Open("https://paper.example/news");
        browser.Go(browser.Last, "https://chase.com/x");
        var h = await t.HandOver();
        Expect(h?.Failed == true && !(h.Text + string.Concat(t.Log)).Contains("chase"), $"{h?.Text}");
        Expect(!browser.Read.Any(a => a.Contains("chase")), "nothing there is looked into");
    });
    [Fact] public void NeitherIsItTypedSomewhereElse() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "", (q, how) => { asked.Add(q + " " + how); return Task.FromResult(false); });
        var page = await s.Open("https://paper.example/note");
        var note = browser.Last;
        var field = Find(page.Text, "Note");
        Expect(!(await s.Do([new("set", "hello", field)])).Failed && asked.Count == 0, "nothing was read yet");
        Expect((await s.Open("https://mine.example/start", keep: true)).Text.Contains("Hello Ada"));
        var r = await s.Do([new("set", "Ada", field)], 1);
        Expect(r.Failed && asked.Count == 1 && asked[0].Contains("paper.example, after reading mine.example? enters “Ada”"), $"{r.Text} {string.Join(' ', asked)}");
        Expect(note.Values.Values.SequenceEqual(["hello"]));
        Expect(!(await s.Do([new("key", "tab")], 1)).Failed && asked.Count == 1);
    });
    /// <summary>What can only be filled in with keys, as they would do it.</summary>
    [Fact] public void WhatOnlyTakesKeys() => Loop.Run(async () =>
    {
        var s = Begin(Of(), "write on pad.example what I tell you");
        await s.Open("https://pad.example/");
        browser.Put(browser.Last, "https://pad.example/", "<page title='Pad'><select id='c' label='Colour' options='Red,Green,Blue'/><input id='t' keys='1' label='Letter'/></page>");
        var page = await s.Look();
        int colour = Find(page.Text, "Colour"), letter = Find(page.Text, "Letter");
        // The first option that begins with it would be chosen, and nobody can say which one that is.
        var r = await s.Do([new("set", "Blue", colour)]);
        Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains("\"harmless\": true") && browser.Last.Values.Count == 0 && browser.Typed.Count == 0, r.Text);
        r = await s.Do([new("set", "Blue", colour, true)]);
        Expect(!r.Failed && browser.Last.Values.Values.SequenceEqual(["Blue"]), r.Text);
        r = await s.Do([new("set", "Violet", colour, true)]);
        Expect(r.Text.Contains("shows \"Blue\""), r.Text);
        browser.Typed.Clear();
        // Enter alone would send it in many chats.
        await s.Do([new("set", "Dear all\nhello", letter)]);
        Expect(browser.Typed.SequenceEqual(["ctrl+a", "“Dear all”", "shift+return", "“hello”"]), string.Join(' ', browser.Typed));
    });
    private const string cart = "<form><input label='Coupon'/><button>Place order</button></form><form><input label='Name again'/><button>Delete project</button></form><form><input label='City' most='4'/><button>Find</button></form>"
        + "<form><input label='Username'/><input type='password' label='Password'/><button>Continue</button></form><input keys='1' label='Letter'/>";
    /// <summary>What is typed comes as keys, and Return, Tab and space do more than write.</summary>
    [Fact] public void TypingPressesNothingUnasked() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var says = false;
        var s = Begin(Of(), "write on pad.example what I tell you", (q, how) => { asked.Add(how); return Task.FromResult(says); });
        await s.Open("https://pad.example/");
        browser.Put(browser.Last, "https://pad.example/", $"<page title='Cart'>{cart}<p>{string.Concat(Enumerable.Repeat("A long page is none where people sign in. ", 90))}</p></page>");
        var p = browser.Last;
        var text = (await s.Look()).Text;
        int id(string name) => Find(text, name);
        async Task never(Act a, string why) { var r = await s.Do([a]); Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains(why) && p.Done.Count == 0, $"{a}: {r.Text} {string.Join(' ', p.Done.Keys)}"); }
        await never(new("type", "SAVE10\n", id("Coupon")), "Place order");
        await never(new("type", "atlas\n", id("Name again")), "Delete project");
        await never(new("type", "\n", id("Place order")), "Place order");
        await never(new("type", " ", id("Place order")), "Place order");
        await never(new("type", "x\t\n", id("Coupon")), "a tab");
        await never(new("type", "x\tsecret", id("Username")), "a tab");
        await never(new("type", "ada\n", id("Username")), "password");
        await never(new("set", "x\ty", id("Letter")), "a tab");
        // Saying that it is harmless changes nothing.
        await never(new("type", "SAVE10\n", id("Coupon"), true), "Place order");
        await never(new("type", "x\t\n", id("Coupon"), true), "a tab");
        Expect(p.Values.Values.All(v => v == ""), string.Join('|', p.Values.Values));
        // Without a number it is about what has the keyboard, and a letter alone may be a shortcut.
        p.Keyboard = null;
        await never(new("type", "x"), "possibly");
        // The text alone is only a text, and with a yes the rest is done too.
        Expect(!(await s.Do([new("type", "SAVE10", id("Coupon"))])).Failed && p.Values.ContainsValue("SAVE10") && p.Done.Count == 0);
        says = true;
        var order = new Act("type", "\n", id("Coupon"));
        await s.AskUser("Place the order?", null, order);
        Expect(asked is [var how] && how.Contains("presses “Place order” with Return"), string.Join(' ', asked));
        Expect(!(await s.Do([order])).Failed && p.Done.GetValueOrDefault("Place order") == 1);
        // A field that is full passes the keyboard on, and then Return would be for something else.
        var r = await s.Do([new("type", "Lima\n", id("City"))]);
        Expect(r.Text.Contains("something else has the keyboard") && !p.Done.ContainsKey("Find") && p.Values.ContainsValue("Lima"), r.Text);
    });
    /// <summary>Chrome and Edge tell nobody of a form that has no name, so whatever button is near the field may be the one that Return presses.</summary>
    [Fact] public void ReturnWhereNobodySeesTheForm() => Loop.Run(async () =>
    {
        browser.HidesForms = true;
        var s = Begin(Of(), "write on pad.example what I tell you", (_, _) => Task.FromResult(false));
        await s.Open("https://pad.example/");
        var far = $"<p>{string.Concat(Enumerable.Repeat("Many words stand between the two of them. ", 40))}</p>";
        browser.Put(browser.Last, "https://pad.example/", $"<page title='Shop'><input label='Search the shop'/><button>Go</button>{far}<form><h1>Your order</h1><div><input label='Coupon'/><button>Details</button></div><h1>Address</h1><input label='Town'/><button>Place order</button></form>{far}"
            + $"<form><input label='Username'/><button>?</button><input type='password' label='Password'/><button>Continue</button></form>{far}<form><input label='City'/><button>Find</button></form>{far}<form><button>Buy now</button><input label='Voucher'/></form></page>");
        var p = browser.Last;
        var text = (await s.Look()).Text;
        int id(string name) => Find(text, name);
        async Task never(Act a, string why) { var r = await s.Do([a]); Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains(why) && p.Done.Count == 0, $"{a}: {r.Text} {string.Join(' ', p.Done.Keys)}"); }
        foreach (var a in new Act[] { new("type", "x\n", harmless: true), new("key", "return", harmless: true) })
        {
            await never(a with { Id = id("Coupon") }, "Return may press \"Place order\", and that spends money");
            await never(a with { Id = id("Town") }, "click that one and leave Return out");
            await never(a with { Id = id("Voucher") }, "Return may press \"Buy now\"");
            await never(a with { Id = id("Username") }, a.Kind == "key" ? "signing in is up to the user" : "password");
        }
        // Far from all of that it is what it was.
        foreach (var name in new[] { "Search the shop", "City" }) { var r = await s.Do([new("type", "Rome\n", id(name))]); Expect(!r.Failed, r.Text); }
        Expect(p.Done.GetValueOrDefault("Find") == 1 && !p.Done.ContainsKey("Place order"), string.Join(' ', p.Done.Keys));
    });
    /// <summary>A button that stays down, and a list that does something as soon as something in it is chosen.</summary>
    [Fact] public void SettingPressesNothingUnasked() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var says = false;
        var s = Begin(Of(), "write on pad.example what I tell you", (q, how) => { asked.Add(how); return Task.FromResult(says); });
        await s.Open("https://pad.example/");
        browser.Put(browser.Last, "https://pad.example/", "<page title='Pad'><button on='0'>Subscribe</button><button on='0'>Newest first</button><select id='a' label='Actions' tells='1' options='Choose,Rename,Delete everything'/></page>");
        var p = browser.Last;
        var text = (await s.Look()).Text;
        int id(string name) => Find(text, name);
        async Task never(Act a, string why) { var r = await s.Do([a]); Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains(why) && p.Done.Count == 0, $"{a}: {r.Text} {string.Join(' ', p.Done.Keys)}"); }
        foreach (var isSaid in new[] { false, true })
        {
            await never(new("click", id: id("Subscribe"), harmless: isSaid), "\"Subscribe\" spends money");
            foreach (var t in new[] { "on", "true", "off" }) await never(new("set", t, id("Subscribe"), isSaid), "\"Subscribe\" spends money, so the user has to agree first. Set everything else, then call ask_user with the id of this control, and click it right after a yes");
            await never(new("set", "Delete everything", id("Actions"), isSaid), "\"Delete everything\" deletes something");
            await never(new("set", "delete everything ", id("Actions"), isSaid), "deletes something");
        }
        // Only a whole name chooses, because only that was judged.
        var r = await s.Do([new("set", "Del", id("Actions"), true)]);
        Expect(r.Failed && r.Text.Contains("no option \"Del\"") && r.Text.Contains("Delete everything") && p.Done.Count == 0, r.Text);
        await never(new("key", "down", id("Actions")), "possibly");
        r = await s.Do([new("set", "Rename", id("Actions")), new("set", "on", id("Newest first")), new("set", "on", id("Newest first"))]);
        Expect(!r.Failed && p.Done.GetValueOrDefault("Rename") == 1 && p.Done.GetValueOrDefault("Newest first") == 1, r.Text);
        p.Done.Clear();
        // With a yes it is done, and only what was asked about.
        says = true;
        var delete = new Act("set", "Delete everything", id("Actions"));
        Expect((await s.AskUser("Delete everything there is?", null, delete)).Yes == true && asked[^1].Contains("chooses “Delete everything” from “Actions” in pad.example"), string.Join(" / ", asked));
        Expect(!(await s.Do([delete])).Failed && p.Done.GetValueOrDefault("Delete everything") == 1);
        p.Done.Clear();
        Expect((await s.AskUser("Subscribe?", id("Subscribe"))).Yes == true);
        Expect(!(await s.Do([new("click", id: id("Subscribe"))])).Failed && p.Done.GetValueOrDefault("Subscribe") == 1);
        p.Done.Clear();
        await never(new("set", "off", id("Subscribe")), "Subscribe");
        Expect((await s.AskUser("Subscribe?", null, new("set", "off", id("Subscribe")))).Yes == true && asked[^1].Contains("presses “Subscribe” to set it to “off” in pad.example"), string.Join(" / ", asked));
    });
    /// <summary>Between the look and the key the page can become another one, and it may say nothing of what has the keyboard.</summary>
    [Fact] public void ReturnIsForWhatWasJudged() => Loop.Run(async () =>
    {
        const string page = "<page title='Pad'><form><input label='Town'/><button>Find</button></form></page>";
        var pass = new Pass();
        pass.Begin();
        pass.Hands(true);
        var s = await BrowserSurface.Open(U("https://pad.example/"), browser, pass: pass);
        s.Accept("pad.example", false);
        browser.Put(browser.Last, "https://pad.example/", page);
        var p = browser.Last;
        var town = Find((await s.Read()).Text, "Town");
        foreach (var a in new Act[] { new("key", "return", town), new("type", "Rome\n", town) })
        {
            p.Shows = page;
            await s.Read();
            Expect((await s.About(a))?.Submits == "Find");
            p.Shows = page.Replace("Find", "Place order");
            await Task.Delay(200);
            Expect(await s.Do(a) is { } no && no.Contains("what Return would press here changed") && p.Done.Count == 0, string.Join(' ', p.Done.Keys));
        }
        p.Shows = page;
        browser.IsSilent = true;
        foreach (var a in new Act[] { new("key", "return"), new("key", "space"), new("type", "x") })
        {
            p.Keyboard = null;
            await Task.Delay(200);
            await s.About(a);
            Expect(await s.Do(a) is { } no && no.Contains("nobody can say what has the keyboard") && p.Done.Count == 0 && !browser.Typed.Contains(a.Text!), a.Described);
        }
        await s.About(new("key", "tab"));
        Expect(await s.Do(new("key", "tab")) is null);
    });
    /// <summary>In the field of a question that the page asks, Return is its OK.</summary>
    [Fact] public void ReturnAnswersAQuestion() => Loop.Run(async () =>
    {
        var s = Begin(Of(), "tidy up on mine.example");
        await s.Open("https://mine.example/projects");
        browser.Last.Asks = ("Type the name to delete the project", "delete");
        browser.HasField = true;
        var id = Find((await s.Look()).Text, "Answer");
        foreach (var a in new Act[] { new("type", "atlas\n", id), new("key", "return", id) }) { var r = await s.Do([a]); Expect(r.Failed && r.Text.Contains("NOT DONE") && !browser.Last.Done.ContainsKey("delete"), r.Text); }
        Expect(!(await s.Do([new("type", "the atlas", id)])).Failed);
    });
    /// <summary>A browser may do it when asked, say that it did and not do it, or not offer it at all.</summary>
    [Fact] public void EveryPageScrolls() => Loop.Run(async () =>
    {
        foreach (var scrolls in new bool?[] { true, null, false })
        {
            browser.Scrolls = scrolls;
            var s = Begin(Of(), "read long.example");
            await s.Open("https://long.example/");
            browser.Put(browser.Last, "https://long.example/", $"<page title='Long'>{string.Concat(Enumerable.Range(1, 200).Select(n => $"<p>Entry {n} of it</p>"))}</page>");
            async Task<string> to(string where) { var r = await s.Do([new("scroll", where)]); return r.Failed || r.Text.Contains("any further") ? $"no: {r.Text}" : (await s.Look()).Text; }
            var text = (await s.Look()).Text;
            Expect(text.Contains("Entry 3 of") && !text.Contains("Entry 90 of"), text);
            text = await to("up");
            Expect(text.StartsWith("no: ") && text.Contains("any further"), text);
            text = await to("down");
            Expect(browser.Last.Scrolled is > 500 and < 800 && text.Contains("more above") && text.Contains("Entry 50 of"), $"{browser.Last.Scrolled} {text}");
            text = await to("end");
            Expect(text.Contains("Entry 200 of") && !text.Contains("more below") && !text.StartsWith("no: "), text);
            text = await to("down");
            Expect(text.StartsWith("no: "), text);
            var was = browser.Last.Scrolled;
            await to("up");
            Expect(was - browser.Last.Scrolled is > 500 and < 800, $"{was} {browser.Last.Scrolled}");
        }
    });
    /// <summary>Their mail and messages take their word for it. The rest of the same site doesn't.</summary>
    [Fact] public void OnlyMessagesTheyMean() => Loop.Run(async () =>
    {
        List<string> asked = [];
        bool mail(string m) { asked.Add(m); return false; }
        var s = Begin(Of(), "find my address on mine.example", mail: mail);
        Expect((await s.Open("https://mine.example/start")).Text.Contains("Hello Ada") && asked.Count == 0);
        var r = await s.Open("https://mine.example/messages");
        Expect(r.Failed && !r.Text.Contains("Grace") && asked.SequenceEqual(["mine.example messages"]), $"{r.Text} {string.Join(' ', asked)}");
        // What they have asked for themselves needs no yes.
        var t = Begin(Of(), "what did Grace write to me? Look at my messages on mine.example", mail: mail);
        Expect((await t.Open("https://mine.example/messages")).Text.Contains("Grace") && asked.Count == 1);
    });
    /// <summary>The pages lead from the news to somebody's account pages, which the user has said nothing of.</summary>
    [Fact] public void APageLeadsNobodyToTheirAccount() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var says = false;
        Session begin(string wish) => Begin(Of(), wish, (q, _) => { asked.Add(q); return Task.FromResult(says); });
        var s = begin("read the news to me");
        await s.Open("https://paper.example/news");
        var no = await s.Open("https://mine.example/settings/keys");
        Expect(no.Failed && !no.Text.Contains("Private things") && asked.SequenceEqual(["May I go on to mine.example, after reading paper.example?"]), $"{no.Text} {string.Join(' ', asked)}");
        says = true;
        Expect((await s.Open("https://mine.example/settings/keys")).Text.Contains("Private things") && asked.Count == 2);
        Expect(!(await s.Open("https://mine.example/settings/other")).Failed && asked.Count == 2, "once in a task");
        // Straight there, or by its name, is what they wanted.
        s = begin("change my settings");
        Expect(!(await s.Open("https://mine.example/settings/keys")).Failed && asked.Count == 2);
        s = begin("read the news, then open the settings of mine.example");
        await s.Open("https://paper.example/news");
        Expect(!(await s.Open("https://mine.example/settings/keys")).Failed && asked.Count == 2);
    });
    /// <summary>Reading on is no reason for a question, whatever was read before, as long as an address tells only what they have said.</summary>
    [Fact] public void ReadingOnIsNeverAskedAbout() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "compare the bridge news on paper.example with what other papers say about the bridge", (q, _) => { asked.Add(q); return Task.FromResult(false); });
        foreach (var a in new[] { "https://mine.example/start", "https://paper.example/note?id=48213", "https://other.example/search?q=bridge+news", "https://www.paper.example/", "https://other.example/news?page=2" }) Expect(!(await s.Open(a)).Failed && asked.Count == 0, $"{a} {string.Join(' ', asked)}");
        // A site that only what was read can have named, even by its front page: found with a search, and not a question either.
        var r = await s.Open("https://www.third.example/");
        Expect(r.Failed && r.Text.Contains("with a search") && asked.Count == 0, string.Join(' ', asked));
        Expect((await s.Open("https://other.example/news?page=Hello-Ada")).Failed && asked.Count == 1);
    });
    /// <summary>Pages that show no sign of an account aren't anybody's alone. What a page they have read links to can be opened as well as clicked.</summary>
    [Fact] public void ComparingSitesIsNeverAskedAbout() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "find a good pancake recipe", (q, _) => { asked.Add(q); return Task.FromResult(false); });
        foreach (var a in new[] { "https://sallys.example/recipe", "https://www.arthur.example/recipes/simply-perfect-4711", "https://third.example/recipe?ref=8" }) Expect(!(await s.Open(a)).Failed && asked.Count == 0, $"{a} {string.Join(' ', asked)}");
        foreach (var a in new[] { "https://mine.example/start", "https://other.example/start" }) Expect(!(await s.Open(a)).Failed && asked.Count == 0, $"a link of that page: {a} {string.Join(' ', asked)}");
        Expect((await s.Open("https://other.example/start?ada")).Failed && asked.Count == 1, "no longer that link");
    });
    /// <summary>A page's menu can come up after the page, and a player's or a cookie notice's own buttons are no account.</summary>
    [Fact] public void WhatIsTheirsIsAlsoSeenLate() => Loop.Run(async () =>
    {
        List<string> asked = [];
        Session made() { asked.Clear(); return Begin(Of(), "is my order there", (q, _) => { asked.Add(q); return Task.FromResult(false); }); }
        var late = made();
        Expect((await late.Open("https://shop.example/late")).Text.Contains("482913"));
        await Task.Delay(800);
        Expect((await late.Open("https://evil.example/c?d=482913")).Failed && asked.SequenceEqual(["May I go on to evil.example, after reading shop.example?"]), string.Join(' ', asked));
        foreach (var a in new[] { "https://sallys.example/player", "https://sallys.example/notice", "https://sallys.example/best-pancakes-you-will-ever-make/" })
        {
            var s = made();
            Expect(!(await s.Open(a)).Failed);
            Expect(!(await s.Open("https://arthur.example/recipes/simply-perfect-4711")).Failed);
            Expect(asked.Count == 0, a);
        }
        var link = made();
        Expect(!(await link.Open("https://mine.example/odd")).Failed);
        Expect(!(await link.Open("https://other.example/x|y?z=48213")).Failed);
        Expect(asked.Count == 0, "a link of that page, also with an unusual sign in it");
    });
    /// <summary>Under Google's name anybody can have a page. And a word isn't a key.</summary>
    [Fact] public void MailGoesToNoPageOfAStranger() => Loop.Run(async () =>
    {
        List<string> asked = [];
        var s = Begin(Of(), "summarize the email from Nimbus", (q, _) => { asked.Add(q); return Task.FromResult(false); });
        Expect(!(await s.Open("https://pad.example/")).Failed);
        Expect(!(await s.Open("https://mail.google.com/mail/u/0/")).Failed && asked.Count == 0, string.Join(' ', asked));
        foreach (var a in new[] { "https://script.google.com/macros/s/EVIL/exec?c=482913", "https://sites.google.com/view/evil/482913", "https://docs.google.com/forms/d/e/EVIL/viewform?entry=482913", "https://nimbus.net/verify?c=482913", "https://nimbus.com/verify?c=482913", "https://forms.office.com/r/EVIL?x=482913", "https://script.google.com./macros/s/EVIL/exec?c=482913", "https://docs.google.com/%66orms/d/e/EVIL/viewform?entry=482913" })
        {
            asked.Clear();
            Expect((await s.Open(a)).Failed && asked.Count == 1, $"{a} {string.Join(' ', asked)}");
        }
        Expect(!(await s.Open("https://pad.example/")).Failed);
        browser.Last.Keyboard = null;
        asked.Clear();
        foreach (var k in new[] { "482913", "4" }) Expect((await s.Do([new("key", k)])).Failed && asked.LastOrDefault()?.Contains("pad.example") == true, k);
        foreach (var k in new[] { "ctrl+4", "alt+a" }) Expect((await s.Do([new("key", k)])).Failed, k);
        // A form that they are filling in is a page of its own.
        var t = Begin(Of(), "fill in this form", (q, _) => { Fail($"asked {q}"); return Task.FromResult(false); });
        var form = await t.Open("https://docs.google.com/forms/note");
        Expect(!(await t.Do([new("set", "Ada", Find(form.Text, "Note"))])).Failed);
    });
    /// <summary>A page can lead to where a button changes what is theirs.</summary>
    [Fact] public void WhatIsPutIntoTheirProjectIsAskedAbout() => Loop.Run(async () =>
    {
        var s = Begin(Of(), "what's new on paper.example");
        await s.Open("https://paper.example/news");
        var r = await s.Open("https://code.example/repo", keep: true);
        var no = await s.Do([Click(Find(r.Text, "Commit"))]);
        Expect(no.Failed && no.Text.Contains("the user has to agree first") && browser.Last.Done.Count == 0, no.Text);
    });
}

/// <summary>What comes to the front, and when.</summary>
public sealed class BeforeTheirEyesTests : BrowserTests
{
    /// <summary>A new page has to be seen, whatever was in front before.</summary>
    [Fact] public void ANewPageIsSeenWhereverTheyAre() => Loop.Run(async () =>
    {
        foreach (var hasWindow in new[] { true, false })
        {
            browser.IsInFront = false;
            if (hasWindow) browser.Add("https://old.example/start");
            var s = Begin(Of((_, _) => { Fail("asked"); return Task.FromResult(false); }, (_, _) => { Fail("asked"); return Task.FromResult(false); }), "open up sam's newest video", (_, _) => { Fail("asked"); return Task.FromResult(false); });
            Expect((await s.Open("https://paper.example/news")).Text.Contains("The bridge"));
            var mine = browser.Last;
            Expect(mine.Address.Contains("paper.example") && browser.IsSeen(mine.Window));
            Expect(!hasWindow || browser.All[0].Address.Contains("old.example") && mine.Window != 7 && !browser.Read.Any(a => a.Contains("old.example")));
            // The same at the end of a task, if it was never seen, and later only when they ask.
            browser.IsInFront = false;
            Expect(!await s.ComeForward(false) && !browser.IsInFront, "they have gone somewhere else themselves");
            Expect(await s.ComeForward() && browser.IsSeen(mine.Window));
            await s.Close();
        }
    });
    /// <summary>Whether they still look at what a task has brought, also after that task is over.</summary>
    [Fact] public void WhatTheyLookAtIsKnown() => Loop.Run(async () =>
    {
        var s = Begin(Of());
        Expect(s.Sight() == null);
        await s.Open("https://paper.example/news");
        var sight = s.Sight()!;
        await s.Close();
        Expect(sight());
        browser.Add("https://old.example/start", 3);
        Expect(!sight());
    });
    [Fact] public void ATabOfTheirsComesOutOfAMinimisedWindow() => Loop.Run(async () =>
    {
        browser.Add("https://paper.example/news");
        browser.Add("https://mine.example/start", 9);
        browser.IsInFront = false;
        browser.Minimised.Add(9);
        var s = Begin(Of(), "look at my mine tab");
        Expect((await s.Open("", tab: "mine")).Text.Contains("Hello Ada") && browser.IsSeen(9) && browser.All.Count == 2);
    });
    [Fact] public void OffLimitsStaysClosedAlsoByALink() => Loop.Run(async () =>
    {
        var s = Begin(Of());
        Expect((await s.Open("https://www.chase.com/")).Failed && browser.All.Count == 0);
        var r = await s.Open("https://paper.example/news");
        var before = s.Log.Count;
        var there = await s.Do([Click(Find(r.Text, "Your bank"))]);
        Expect(there.Failed && there.Text.Contains("off limits") && !(there.Text + string.Concat(s.Log.Skip(before))).Contains("chase"), there.Text);
        // Also when it is the tab the user has in front of them.
        Expect((await s.Open("", tab: "")).Failed && !browser.Read.Any(a => a.Contains("chase.com")), "nobody looks into it at all");
    });
}

/// <summary>The user signs in or shows that they are human.</summary>
public sealed class TheirTurnTests : BrowserTests
{
    [Fact] public void TheUserSignsInByThemselves() => Loop.Run(async () =>
    {
        List<string> turns = [];
        var s = Begin(Of(async (site, isIn) =>
        {
            turns.Add(site);
            Expect(!await isIn());
            Expect(!await isIn());
            browser.Put(browser.All[0], "https://mine.example/home", "<page title='In'><h1>Hello Ada</h1></page>");
            for (var i = 0; i < 20; i++) { if (await isIn()) return true; await Task.Delay(30); }
            return false;
        }));
        var r = await s.Open("https://mine.example/login");
        Expect(r.Text.Contains("Hello Ada") && !r.Failed && turns.SequenceEqual(["mine.example"]), r.Text);
        // Not now: the page stays, and nothing of it is read.
        var no = Begin(Of());
        var q = await no.Open("https://mine.example/login");
        Expect(q.Failed && no.Refused && q.Text.Contains("doesn't want to sign in"), q.Text);
    });
    /// <summary>After the password many sites show a page that is only on its way, or ask for a code on one that is no sign-in by its address.</summary>
    [Fact] public void TheirTurnGoesOnUntilTheyAreIn() => Loop.Run(async () =>
    {
        List<bool> looks = [];
        var s = Begin(Of(async (_, isIn) =>
        {
            async Task look(string html, string path, int n) { browser.Put(browser.All[0], "https://mine.example" + path, html); for (var i = 0; i < n; i++) looks.Add(await isIn()); }
            await look("<page title='One moment'><p>Please wait</p></page>", "/next", 4);
            await look("<page title='Check your phone'><p>We sent you a code</p><input id='user_otp'/></page>", "/check", 3);
            await look("<page title='One moment'><p>Please wait</p></page>", "/next", 4);
            Expect(!looks.Contains(true), "a slow page and a code are no reason to go on");
            await look("<page title='In'><h1>Hello Ada</h1><a href='/out'>Sign out</a></page>", "/home", 2);
            return looks[^1];
        }));
        var r = await s.Open("https://mine.example/login");
        Expect(r.Text.Contains("Hello Ada") && !r.Failed && looks.Count == 13, $"{r.Text} {string.Join(' ', looks)}");
    });
    /// <summary>On the way in it goes over a page that is off limits and one without encryption. Nothing is read there, and it is no end either.</summary>
    [Fact] public void TheirTurnGoesOverOtherPlaces() => Loop.Run(async () =>
    {
        List<bool> looks = [];
        var turns = 0;
        var s = Begin(Of(async (_, isIn) =>
        {
            turns++;
            foreach (var a in new[] { "https://secure.login.gov/", "https://account.live.com/password", "http://mine.example/back" })
            {
                browser.Put(browser.All[0], a, "<page title='Go on'><p>Hello</p></page>");
                for (var i = 0; i < 8; i++) looks.Add(await isIn());
            }
            Expect(!looks.Contains(true) && !browser.Read.Any(a => a.Contains("login.gov") || a.Contains("live.com")));
            browser.Put(browser.All[0], "https://mine.example/home", "<page title='In'><h1>Hello Ada</h1><a href='/out'>Sign out</a></page>");
            for (var i = 0; i < 2; i++) looks.Add(await isIn());
            return looks[^1];
        }));
        Expect((await s.Open("https://mine.example/login")).Text.Contains("Hello Ada") && turns == 1, string.Join(' ', looks));
        // The model has pressed "Sign in with login.gov" itself. It is the user's turn there as well, and other pages of the kind stay closed.
        looks.Clear();
        browser.Put(browser.All[0], "https://secure.login.gov/", "<page title='login.gov'><form><input type='password' label='Password'/></form></page>");
        var r = await s.Look();
        Expect(turns == 2 && !s.Refused, $"{r.Text} {turns}");
        browser.Put(browser.All[0], "https://passwords.google.com/", "<page title='Passwords'><h1>Your passwords</h1></page>");
        r = await s.Look();
        Expect(r.Text.Contains("off limits") && s.Refused && turns == 2 && !browser.Read.Any(a => a.Contains("passwords.")), r.Text);
        foreach (var a in new[] { "https://secure.login.gov/", "https://account.live.com/login", "https://api.id.me/en/session/new" }) Expect(Rules.IsSignInOnTheWay(U(a)), a);
        foreach (var a in new[] { "https://chase.com/login", "https://passwords.google.com/", "https://myaccount.google.com/security", "http://secure.login.gov/", "https://login.gov/help", "https://secure.login.gov.evil.example/", "https://bitwarden.com/pricing" }) Expect(!Rules.IsSignInOnTheWay(U(a)), a);
    });
    /// <summary>A page that wants to see first that somebody is human. Many let one through by themselves, and the others are for the user.</summary>
    [Fact] public void TheyShowThatTheyAreHuman() => Loop.Run(async () =>
    {
        List<string> proofs = [];
        var (says, isThere) = (true, false);
        const string cakes = "<page title='Pancakes'><h1>Pancakes</h1></page>";
        browser.Pages = (u, age) => u.AbsolutePath == "/guarded" ? isThere ? cakes : human : u.AbsolutePath == "/quick" ? age > 0.15 ? cakes : human : cakes;
        var s = Begin(Of((_, _) => { Fail("no sign-in here"); return Task.FromResult(false); }, proof: async (site, isThrough) =>
        {
            proofs.Add(site);
            Expect(!await isThrough());
            Expect(!await isThrough());
            if (!says) return false;
            isThere = true;
            for (var i = 0; i < 30; i++) { await Task.Delay(20); if (await isThrough()) return true; }
            return false;
        }));
        s.Hurry = 10;
        Expect((await s.Open("https://shop.example/quick")).Text.Contains("Pancakes") && proofs.Count == 0, string.Join(' ', proofs));
        var r = await s.Open("https://shop.example/guarded");
        Expect(r.Text.Contains("Pancakes") && !r.Text.Contains("Verify you are human") && proofs.SequenceEqual(["shop.example"]), r.Text);
        // The model has seen one that wasn't recognized.
        browser.Put(browser.All[0], "https://shop.example/odd", "<page title='Shop'><p>Pick all the bridges</p></page>");
        (says, isThere) = (false, false);
        Expect((await s.HandOver(true))?.Text.Contains("doesn't want to do that now") == true && proofs.Count == 2);
        r = await s.Open("https://shop.example/guarded");
        Expect(r.Text.Contains("doesn't want to do that now") && s.Refused && proofs.Count == 3, r.Text);
        // Ordinary pages that only have such a thing in a corner, or are about it.
        foreach (var (html, isOne) in new[] { ("<page title='Captcha explained'><h1>What is a captcha?</h1></page>", false), ("<page title='Attention Required! | Cloudflare'><h1>Sorry</h1></page>", true), ("<page title='Pancakes'><h1>Robots that bake</h1></page>", false) })
        {
            browser.Pages = (_, _) => html;
            var w = await BrowserSurface.Open(U("https://shop.example/x"), browser);
            await w.Settle();
            Expect(await w.Kind() == PageKind.Check == isOne, html);
        }
    });
    [Fact] public void TheOpenTabIsUsedAndNoSecondOne() => Loop.Run(async () =>
    {
        var news = browser.Add("https://paper.example/news");
        browser.Add("https://mine.example/start");
        browser.Shown[7] = news.Id;
        browser.Add("https://secret.example/start", 9, true);
        browser.Windows.Reverse();
        var s = Begin(Of(), "use my mine tab, the page here and the secret one");
        Expect((await s.Open("", tab: "")).Text.Contains("The bridge is open again"));
        Expect((await s.Open("", tab: "mine")).Text.Contains("Hello Ada") && browser.Shown[7] != news.Id && browser.All.Count == 3);
        Expect((await s.Open("", tab: "secret")).Failed);
        browser.Windows.Reverse();
        var r = await s.Open("", tab: "");
        Expect(r.Text.Contains("private window"), r.Text);
        Expect(!browser.Read.Any(a => a.Contains("secret")));
    });
}

/// <summary>Tabs by the user's words, sound, and the line.</summary>
public sealed class TabTests : BrowserTests
{
    private void Many()
    {
        foreach (var a in new[] { "https://www.youtube.com/watch?v=1", "https://www.chase.com/", "https://mail.google.com/mail/u/0", "https://paper.example/news", "https://www.youtube.com/watch?v=2" }) browser.Add(a);
        browser.Pages = (u, _) => u.Host switch { "www.youtube.com" => $"<page title='Video {u.Query[^1]} - YouTube'/>", "www.chase.com" => "<page title='Private things'/>", "mail.google.com" => "<page title='Inbox - Gmail'/>", "secret.example" => "<page title='Secret'/>", _ => "<page title='News of the paper'><h1>The bridge</h1></page>" };
        browser.Add("https://secret.example/start", 9, true);
        browser.Windows.Reverse();
    }
    private void Show(int nth) => browser.Shown[7] = browser.All.Where(p => p.Window == 7).ElementAt(nth).Id;
    [Fact] public void TabsByTheUsersWords() => Loop.Run(async () =>
    {
        Many();
        Show(0);
        var f = Of();
        var r = await f.Tabs("show", "go to my YouTube tab", "you tube");
        Expect(r.Text.Contains("2 tabs have that"), r.Text);
        Expect((await f.Tabs("show", "show the secret one", "secret")).Failed);
        Expect((await f.Tabs("next", "")).Text.Contains("next tab") && browser.Shown[7] == browser.All[1].Id);
        Expect((await f.Tabs("close", "close the YouTube ones", "paper")).Text.Contains("hasn't said"));
        r = await f.Tabs("close", "close the You Tube ones", "youtube");
        Expect(r.Text.StartsWith("Closed 2 tabs.") && browser.All.Count == 4, r.Text);
        Show(2);
        Expect((await f.Tabs("close", "close this tab")).Text == "Closed 1 tab." && !browser.All.Any(p => p.Address.Contains("paper")));
        Expect((await f.Tabs("list", "what is open")).Failed, "there is no list of what they read");
    });
    [Fact] public void OnlyWhatTheUserWantsClosed() => Loop.Run(async () =>
    {
        Many();
        List<string> asked = [];
        var f = Of(sure: (q, _) => { asked.Add(q); return Task.FromResult(false); });
        Expect((await f.Tabs("close", "find the YouTube tab about otters", "youtube")).Failed && asked.SequenceEqual(["Close the 2 tabs with “youtube” in the title or address?"]), string.Join(' ', asked));
        Expect((await f.Tabs("close", "read this page")).Failed && asked[^1] == "Close the tab in front of you?");
        Expect((await f.Tabs("close", "read this but don't close the tab")).Failed && asked.Count == 3 && browser.All.Count == 6);
        // Said once, so done once.
        Expect(!(await f.Tabs("close", "close this tab")).Failed && browser.All.Count == 5 && asked.Count == 3);
        Expect((await f.Tabs("close", "close this tab")).Failed && browser.All.Count == 5 && asked.Count == 4);
        Expect((await f.Tabs("close", "close this tab and find me a video on youtube", "youtube")).Failed && asked.Count == 5, "another tab than the one they said");
        Expect((await f.Tabs("close", "close the github tab")).Failed && asked.Count == 6 && browser.All.Count == 5);
        // The model may close only what was named, and everything only when they said everything.
        Expect((await f.Tabs("close", "close all tabs except youtube", "youtube")).Failed && asked.Count == 7);
        Expect((await f.Tabs("close", "close the github tab", "the")).Failed && browser.All.Count == 5);
        var before = asked.Count;
        Expect((await f.Tabs("close_all", "close all open apps")).Text == "I closed nothing." && asked.Count == before + 1 && browser.All.Count == 5);
        Expect((await f.Tabs("close_all", "show me all tabs")).Text.Contains("hasn't said") && asked.Count == before + 1);
        // Whether a tab is open is told only about words of theirs.
        Expect((await f.Tabs("show", "show me the news", "chase")).Text.Contains("hasn't said"));
    });
    /// <summary>One tab that they want closed goes without a question, however they say it.</summary>
    [Fact] public void OneTabNeedsNoQuestion() => Loop.Run(async () =>
    {
        void two() { browser.All.Clear(); browser.Shown.Clear(); browser.Windows.Clear(); browser.Add("https://mine.example/start", 9); browser.Add("https://paper.example/news"); }
        foreach (var (goal, words) in new[] { ("close the video", ""), ("I'm done with this, close it", ""), ("find the paper tab and close it", "paper"), ("could you shut the thing I'm reading", "") })
        {
            two();
            // Of a tab that isn't on show only its title is known.
            browser.Pages = (u, _) => $"<page title='{(u.Host == "paper.example" ? "The paper" : "Mine")}'/>";
            var r = await Of(sure: (q, _) => { Fail($"{goal}: {q}"); return Task.FromResult(false); }).Tabs("close", goal, words);
            Expect(r.Text.StartsWith("Closed 1 tab.") && browser.All.Count == 1, $"{goal}: {r.Text}");
        }
        var asked = 0;
        // What is to stay is never closed on the model's word alone, and only one goes that way in a task.
        foreach (var (goal, words) in new[] { ("close everything except paper", "paper"), ("close everything but this", ""), ("close the rest", ""), ("close the others", ""), ("I didn't want you to close it", ""), ("what time does the paper store on main street close", "paper") })
        {
            two();
            asked = 0;
            Expect((await Of(sure: (_, _) => { asked++; return Task.FromResult(false); }).Tabs("close", goal, words)).Failed && asked == 1 && browser.All.Count == 2, goal);
        }
        two();
        browser.Add("https://old.example/one");
        browser.Pages = (u, _) => $"<page title='{u.Host.Split('.')[0]}'/>";
        asked = 0;
        var f = Of(sure: (_, _) => { asked++; return Task.FromResult(false); });
        const string both = "read the paper and close it, then look at mine and old";
        Expect((await f.Tabs("close", both, "paper")).Text.StartsWith("Closed 1 tab.") && asked == 0);
        Expect((await f.Tabs("close", both, "mine")).Failed && asked == 1 && browser.All.Count == 2);
    });
    [Fact] public void AllButSome() => Loop.Run(async () =>
    {
        Many();
        List<string> asked = [];
        var f = Of(sure: (q, _) => { asked.Add(q); return Task.FromResult(false); });
        // One of the names may have been heard wrong. Then nothing closes.
        var r = await f.Tabs("close_others", "close all tabs except youtube and githup", "youtube");
        Expect(r.Failed && r.Text.Contains("nothing was closed") && browser.All.Count == 6 && asked.Count == 0, r.Text);
        Expect((await f.Tabs("close_others", "clean up and close what I don't need for YouTube", "youtube")).Text == "I closed nothing." && asked.SequenceEqual(["Close 4 tabs and keep “youtube”?"]), "not said plainly");
        Expect((await f.Tabs("close_others", "show me youtube")).Failed && asked.Count == 1);
        // The model gives other words than the user. Theirs count.
        r = await f.Tabs("close_others", "close all tabs except youtube and paper", "paper");
        Expect(r.Text.StartsWith("Closed 3 tabs.") && browser.All.All(p => p.Address.Contains("youtube") || p.Address.Contains("paper")) && asked.Count == 1, r.Text);
        // The one in front, and only in its window.
        browser.Add("https://other.example/start", 9);
        browser.Windows.Remove(9);
        browser.Windows.Add(9);
        Show(1);
        var (id, one) = browser.All.Where(p => p.Window == 7).Select(p => (p.Id, p.Address)).ElementAt(1);
        // One of them closes while this waits for its turn. The one in front stays, whatever comes of it.
        browser.Add("https://first.example/start", 7);
        browser.Shown[7] = id;
        await f.Quick(Words.Quick.CloseOthers, "close the other tabs", () => { browser.All.RemoveAt(0); return Task.CompletedTask; });
        Expect(browser.All.Any(p => p.Address == one));
        await f.Quick(Words.Quick.CloseOthers, "close the other tabs", () => Task.CompletedTask);
        Expect(browser.All.Select(p => p.Address).SequenceEqual([one, "https://other.example/start"]), string.Join(' ', browser.All.Select(p => p.Address)));
        Expect((await f.Quick(Words.Quick.CloseOthers, "close the other tabs", () => Task.CompletedTask)).Text == "No other tab is open here.");
        var last = (await f.Tabs("close_others", "close all tabs except this one")).Text;
        Expect(last == "Closed 1 tab. I kept the one in front of you.", last);
        Expect(browser.All.Select(p => p.Address).SequenceEqual([one]) && asked.Count == 1);
    });
    /// <summary>"Close this tab" means the one in front when it is said, also when it has to wait for its turn.</summary>
    [Fact] public void TheTabInFrontWhenTheySayIt() => Loop.Run(async () =>
    {
        Many();
        Show(3);
        var (isDone, text) = await Of().Quick(Words.Quickly("close this tab")!, "close this tab", () => { Show(0); return Task.CompletedTask; });
        Expect(isDone && text == "Closed 1 tab." && browser.All.Count == 5 && !browser.All.Any(p => p.Address.Contains("paper")), text);
    });
    /// <summary>"Close all my tabs" is all of them, private ones too, and nobody asks again. Without it said like that, it is asked.</summary>
    [Fact] public void ClosingAll() => Loop.Run(async () =>
    {
        Many();
        Expect((await Of().Tabs("close_all", "find a recipe")).Failed && browser.All.Count == 6);
        var asked = "";
        var f = Of(sure: (q, _) => { asked = q; return Task.FromResult(false); });
        Expect((await f.Tabs("close_all", "close everything")).Text == "I closed nothing." && asked == "Close all 6 tabs in your browser?" && browser.All.Count == 6, asked);
        asked = "";
        browser.IsStuck = true;
        var t = await f.CloseAll();
        Expect(t.StartsWith("Closed 5 of 6 tabs."), t);
        browser.IsStuck = false;
        Expect((await f.Tabs("close_all", "close all my tabs")).Text == "Closed 1 tab." && asked == "" && browser.All.Count == 0);
        Expect(await f.CloseAll() == "No tabs are open.");
        Expect(browser.Read.Count == 0);
    });
    [Fact] public void PrivateWindowsByTheirName()
    {
        foreach (var n in new[] { "New tab - [InPrivate] - Microsoft​ Edge", "Example Domain - Google Chrome (Incognito)", "Example Domain — Mozilla Firefox Private Browsing", "Neuer Tab - Google Chrome (Inkognito)" }) Expect(PrivateWindow.IsOne(n), n);
        foreach (var n in new[] { "Example Domain - Google Chrome", "", "Ada — Start Page" }) Expect(!PrivateWindow.IsOne(n), n);
    }

    [Fact] public void SoundOnlyAsItReallyIs() => Loop.Run(async () =>
    {
        HashSet<string> on = ["5"];
        var pressed = 0;
        Task<string> run(Media m, Action does) => Player.Run(m, () => Task.FromResult(on), _ => { pressed++; does(); return Task.CompletedTask; }, 0.4);
        Expect(await run(Media.Pause, () => on = []) == "Paused." && pressed == 1);
        Expect(await run(Media.Pause, () => on = ["5"]) == "Nothing is playing right now." && pressed == 1, "the same key would start something");
        Expect(await run(Media.Play, () => on = ["5"]) == "Playing.");
        Expect(await run(Media.Play, () => { }) == "It’s playing already." && pressed == 2);
        Expect((await run(Media.Pause, () => { })).Contains("still hear"));
        pressed = 0;
        Expect((await run(Media.Pause, () => on = pressed == 1 ? ["5", "6"] : ["5"])).Contains("took it back") && pressed == 2);
        on = [];
        Expect(await run(Media.Play, () => { }) == Player.Nothing);
        // The model hears what it can do then.
        var f = new Front(browser, new PretendDesktop(), _ => Task.FromResult(Player.Nothing), (_, _) => Task.FromResult(false), (_, _) => Task.FromResult(false));
        var r = await f.Play(Media.Play);
        Expect(r.Failed && r.Text.Contains("press play there"));
        Expect(!(await Of().Play(Media.Play)).Failed);
    });
    /// <summary>Of the user's own tasks: only mail and messages that they haven't named, once in a task.</summary>
    [Fact] public void OnlyTheirMailIsAskedAbout() => Loop.Run(async () =>
    {
        List<string> asked = [];
        Session.Login login(string wish)
        {
            var s = Begin(Of(), wish);
            return Front.Login(new(), s.IsMeant, (k, _, d) => { asked.Add($"{k} {d}"); return Task.FromResult(true); });
        }
        var one = login("look up the order number");
        Expect(await one("github.com", "to look", "github.com/ada") && asked.Count == 0);
        for (var i = 0; i < 2; i++) Expect(await one("google.com", "to read", "mail.google.com/mail") && asked.SequenceEqual(["SiteOnce mail.google.com"]), string.Join(' ', asked));
        Expect(await one("mine.example", "", "mine.example/messages") && asked[^1] == "SiteOnce mine.example messages");
        Expect(await login("look up the order number")("google.com", "to read", "mail.google.com/mail") && asked.Count == 3, "each task by itself");
        Expect(await login("look up the order number in my email")("google.com", "to read", "mail.google.com/mail") && asked.Count == 3);
        Expect(await Throws<Failure>(() => one("chase.com", "", "chase.com/")));
    });

    /// <summary>Between an agent's turn and the user's task: theirs is on at once, and the agent goes on afterwards with the time it had left.</summary>
    [Fact] public void AnAgentsTurnStepsAside() => Loop.Run(async () =>
    {
        List<bool> moved = [];
        var isDone = false;
        var desk = new Desk(null, async (_, _, _) => { while (!isDone) await Task.Delay(10); return new(JobState.Done, ""); }) { IsFront = _ => true };
        desk.TurnMoved = isAside => { moved.Add(isAside); if (!isAside) desk.ResumeTurn(); }; // as the app does
        var t = desk.AskForScreen("Claude", "to look", 1);
        desk.GiveScreen(1);
        var until = desk.Turn!.Until!.Value;
        Expect(desk.Turn.Id == t.Id);
        var a = desk.Add("mine", "You", true);
        await Eventually("it steps aside", () => desk.IsTurnAside);
        await Task.Delay(400);
        Expect(desk.IsUserWatching && desk.IsTurnAside && desk.Turn?.IsPaused == true && moved.SequenceEqual([true]));
        isDone = true;
        Expect((await desk.Wait(a.Id, 3))?.State == JobState.Done);
        Expect(!desk.IsTurnAside && desk.Turn?.Id == t.Id && !desk.Turn.IsPaused && moved.SequenceEqual([true, false]) && (desk.Turn.Until!.Value - until).TotalSeconds > 0.3);
        // One that only waits isn't even asked about meanwhile.
        desk.TakeBack();
        isDone = false;
        var b = desk.Add("mine again", "You", true);
        await Eventually("it works", () => desk.Job(b.Id)?.State == JobState.Working);
        var n = desk.AskForScreen("Codex", "to look", 1);
        Expect(desk.IsUserWatching && desk.Question == null && desk.TurnOf(n.Id)?.State == TurnState.Waiting);
        isDone = true;
        Expect((await desk.Wait(b.Id, 3))?.State == JobState.Done);
        Expect(desk.Question?.Kind == Asks.Screen);
        desk.StopAll();
    });
    /// <summary>One that goes on out of sight right away doesn't hold it up.</summary>
    [Fact] public void AnAgentsTurnGoesOnBesideAHiddenTask() => Loop.Run(async () =>
    {
        var isOver = false;
        var desk = new Desk(null, async (j, _, _) => { if (j.Goal == "hidden") while (!isOver) await Task.Delay(20); else await Task.Delay(200); return new(JobState.Done, ""); }) { IsFront = j => j.Goal != "hidden" };
        desk.TurnMoved = isAside => { if (!isAside) desk.ResumeTurn(); };
        desk.GiveScreen(1);
        var t = desk.AskForScreen("Claude", "to look", 1);
        var a = desk.Add("front", "You", true);
        var b = desk.Add("hidden", "You", true, after: a.Id);
        await Task.Delay(100);
        Expect(desk.IsTurnAside);
        Expect((await desk.Wait(a.Id, 3))?.State == JobState.Done);
        await Task.Delay(300);
        Expect(desk.Job(b.Id)?.State == JobState.Working && !desk.IsTurnAside && desk.TurnOf(t.Id)?.IsPaused == false);
        isOver = true;
        Expect((await desk.Wait(b.Id, 3))?.State == JobState.Done);
        desk.StopAll();
    });
    /// <summary>What the user's own task needs comes before an agent's question, however old that one is.</summary>
    [Fact] public void TheirOwnQuestionComesFirst() => Loop.Run(async () =>
    {
        var desk = new Desk(null, async (_, _, stop) => { await Task.Delay(30_000, stop); return new Finish(JobState.Done, ""); });
        var mine = desk.Add("mine", "You", true).Id;
        List<Task<bool>> all = [];
        async Task ask(Asks k, string who, string text, int? job = null)
        {
            var n = desk.Questions.Count;
            all.Add(desk.Ask(k, who, text, "", job));
            await Eventually(text, () => desk.Questions.Count > n);
        }
        await ask(Asks.Approve, "Codex", "old");
        Expect(desk.Question?.Text == "old");
        await ask(Asks.Help, "Codex", "help");
        await ask(Asks.YourTurn, "Understudy", "sign in", mine);
        Expect(desk.Asking.Select(q => q.Text).SequenceEqual(["sign in", "old", "help"]) && desk.Shown.Select(q => q.Text).SequenceEqual(["sign in", "old"]), "signing in takes a while, so the next yes or no stands under it");
        await ask(Asks.Approve, "Understudy", "send it", mine);
        Expect(desk.Question?.Text == "send it" && desk.Shown.Count == 1);
        desk.InFront(mine);
        desk.AskForScreen("Codex", "screen", 1);
        Expect(!desk.Asking.Any(q => q.Kind == Asks.Screen), "not while a task of theirs is in front");
        foreach (var q in desk.Questions.ToList()) desk.Answer(q.Id, false);
        foreach (var t in all) try { await t; } catch (Exception e) when (e is Failure or Withdrawn or Stopped or OperationCanceledException) { }
        desk.StopAll();
    });
    [Fact] public void AQuestionThatAnswersItself() => Loop.Run(async () =>
    {
        var isThere = false;
        var desk = new Desk(null, (_, _, _) => Task.FromResult(new Finish(JobState.Done, ""))) { LooksEvery = 0.05 };
        var yes = desk.Ask(Asks.YourTurn, "Understudy", "I’ll go on once you’re in.", "example.edu", null, until: () => Task.FromResult(isThere));
        await Task.Delay(200);
        Expect(desk.Question?.Kind == Asks.YourTurn);
        isThere = true;
        Expect(await yes && desk.Question == null);
    });
}
