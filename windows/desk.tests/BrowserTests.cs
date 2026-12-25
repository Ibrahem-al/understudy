using System.Diagnostics;
using Understudy.Windows;

namespace Understudy.Tests;

/// <summary>The browsers that people have, with the practice site in them.</summary>
public class BrowserTests : Real
{
    private static async Task Open(string file, Func<Browsers, Web, BrowserSurface, Pass, Task> use, string path = "/page.html")
    {
        await Site.Run();
        var b = new Browsers { Only = file };
        if (b.Name != Names[file]) return; // not on this machine
        try
        {
            var pass = Begun();
            var s = await BrowserSurface.Open(U("https://practice.example" + path), b, pass: pass);
            await s.Settle();
            // A browser can bring back what it had the last time.
            if ((await b.Tabs()).Where(t => t.Tab != s.Tab).ToList() is { Count: > 0 } old) { await b.Close(old); await s.Settle(); }
            var kind = await s.Kind();
            if (path == "/page.html" && kind is PageKind.SignIn) throw new Failure($"{kind}");
            s.Accept("practice.example", false);
            // The first time on a new machine a browser takes its time.
            await Until(async () => !(await s.Read()).Text.Contains("(the page is still loading)"), 25);
            if (await b.Signs(s.Tab) is var signs && signs.Contains("button: none")) Shots.Note($"{file} {(Frame.HidesButtons ? "as it is otherwise" : "shows no button to load the page again")}:\n{signs}");
            await use(b, new Web(s), s, pass);
        }
        // Closed first, because one that was ended brings its tabs back the next time.
        finally { await b.Close(await b.Tabs()); await Task.Delay(500); foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(file))) using (p) try { p.Kill(); p.WaitForExit(3000); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { } }
    }
    private static readonly Dictionary<string, string> Names = new() { ["msedge.exe"] = "Microsoft Edge", ["chrome.exe"] = "Google Chrome", ["firefox.exe"] = "Firefox" };

    [WebTheory, InlineData("msedge.exe"), InlineData("chrome.exe"), InlineData("firefox.exe")]
    public void ReadsAndUsesAPage(string file) => Go(() => Open(file, async (b, web, s, pass) =>
    {
        Expect(s.IsInFront && await s.IsShown());
        var text = await web.Text();
        foreach (var x in new[] { "Practice page", "Press me", "Nothing yet", "First letter", "Inside the frame", "field \"Name\"", "select \"Colour\"" }) Expect(text.Contains(x), $"{x} is missing in\n{text}");
        Expect(!text.Contains("Address and search"));
        Expect(await web.Click("Press me") is var pressed && pressed == null, pressed);
        Expect(await web.Says("1: pressed"), await web.Text());
        Expect(await web.On("set", "Name", "field", "Grüße, 你好") is var set && set == null, set);
        Expect(await web.Says("name is Grüße, 你好"), await web.Text());
        Expect(await web.On("set", "Agree", "checkbox", "on") is var agreed && agreed == null, agreed);
        Expect(await web.Says("agree true"), await web.Text());
        // Firefox doesn't say what is in the list, so somebody has to vouch for what is chosen there.
        if (file == "firefox.exe") Expect(await web.On("set", "Colour", "select", "Blue") is { } unread && unread.Contains("doesn't say what") && !(await web.Text()).Contains("colour Blue"), await web.Text());
        Expect(await web.Do("do", "set", "id", await web.Id("Colour", "select"), "text", "Blue", "harmless", true) is var chosen && chosen == null, chosen);
        Expect(await web.Says("colour Blue"), await web.Text());
        Expect(await web.Click("Large", "radio") is var large && large == null, large);
        Expect(await web.Says("size large"), await web.Text());
        Expect(await web.On("type", "Name", "field", "!\n") is var typed && typed == null, typed);
        Expect(await web.Says("sent "), await web.Text());
        Expect(await web.On("set", "Letter", "field", "Dear all") is var letter && letter == null, letter);
        Expect(await web.Says("letter is Dear all"), await web.Text());
        Expect(await web.Click("Button in the frame") is var inner && inner == null, inner);
        Expect(await web.Says("Pressed in the frame"), await web.Text());
        Expect(await web.Click("More") is null);
        Expect(await web.Says("menuitem \"Rename\""), await web.Text());
        Expect(await web.Click("Rename", "menuitem") is var renamed && renamed == null, renamed);
        Expect(await web.Says("renamed"), await web.Text());
        var secret = await web.Do("do", "type", "id", await web.Id("Password", "field"), "text", "x");
        Expect(secret?.Contains("off limits") == true, secret);
        // A field that also has a list, and something that can be pressed without saying so. The words in it aren't things of their own.
        Expect(await web.On("set", "City", "field", "Lima") is var city && city == null, city);
        Expect(await web.Says("city Lima"), await web.Text());
        Expect(Rx.Make("clickable").Count(await web.Text()) <= 1, await web.Text());
        Expect(await web.Click("A card", "clickable") is var card && card == null, card);
        Expect(await web.Says("card"), await web.Text());
        Expect(await web.Do("do", "scroll", "text", "end") is var end && end == null, end);
        Expect(await web.Says("The end of the page"), await web.Text());
        for (var k = 0; k < 6 && !(await web.Text()).Contains("Ask first"); k++) await web.Do("do", "scroll", "text", "up");
        // A question of the page.
        Expect(await web.Click("Ask first") is var ask && ask == null, ask);
        Expect(await web.Says("Throw everything away?") && !(await web.Text()).Contains("clickable \"Cancel\""), await web.Text());
        Expect(await web.Click("Press me") is { } waits && waits.Contains("waits for an answer"), await web.Text());
        Expect(await web.Click("Cancel") is null);
        Expect(await web.Says("kept"), await web.Text());
        await Keep(s, file, "page");
    }));
    /// <summary>Chrome and Edge tell nobody of a form without a name, and Firefox says nothing of a plain box.</summary>
    [WebTheory, InlineData("msedge.exe"), InlineData("chrome.exe"), InlineData("firefox.exe")]
    public void NothingIsPressedUnasked(string file) => Go(() => Open(file, async (b, web, s, pass) =>
    {
        await Switches(web, isList: file != "firefox.exe");
        Expect(await web.Do("do", "goto", "text", "https://practice.example/cart") is var to && to == null, to);
        s.Accept("practice.example", false);
        await s.Settle();
        Expect(await web.Says("Voucher"), await web.Text());
        foreach (var (field, button) in new[] { ("Coupon", "Place order"), ("Name again", "Delete project"), ("Headline", "Publish"), ("Voucher", "Buy now") })
            Expect((await s.About(new("key", "return", await web.Id(field, "field"))))?.Submits == button, $"{field}: {await s.About(new("key", "return", await web.Id(field, "field")))}");
        // Return in there would sign in.
        foreach (var a in new Act[] { new("key", "return"), new("type", "ada\n") }) Expect((await s.About(a with { Id = await web.Id("Username", "field") }))?.Secret == true, a.Kind);
    }, "/switches"));
    /// <summary>Chrome sometimes shows screen readers no button to go back and none to load the page again, on the same PC as before.</summary>
    [WebFact] public void DoesWithoutChromesButtons()
    {
        Frame.HidesButtons = true;
        try { FollowsLinksAndTabs("chrome.exe"); StaysBehindAndSeesLoading("chrome.exe"); }
        finally { Frame.HidesButtons = false; }
    }
    [WebTheory, InlineData("msedge.exe"), InlineData("chrome.exe"), InlineData("firefox.exe")]
    public void FollowsLinksAndTabs(string file) => Go(() => Open(file, async (b, web, s, pass) =>
    {
        Expect((await b.Tabs()) is [{ IsShown: true, IsPrivate: false, Title: "Practice page" }], string.Join(", ", await b.Tabs()));
        var first = s.Tab;
        Expect(await web.Click("Another page", "link") is null);
        await s.Settle();
        Expect((await web.Text()).Contains("It is only here so that links lead somewhere."), await web.Text());
        Expect(await web.Do("do", "goto", "text", "back") is var back && back == null, back);
        await s.Settle();
        Expect((await web.Text()).Contains("Press me"), await web.Text());
        // To an address, there and back a few times.
        async Task go(string to, string says)
        {
            var no = await web.Do("do", "goto", "text", "https://practice.example" + to);
            if (no != null) Shots.Screen($"{file}-goto.png", Win.Frame(Win.H(s.Tab.Window)));
            Expect(no == null, no);
            s.Accept("practice.example", false);
            await s.Settle();
            Expect(await web.Says(says), await web.Text());
        }
        for (var k = 0; k < 2; k++) { await go("/late", "Late button"); await go("/page.html", "Press me"); }
        // One that opens a tab of its own: the task goes along.
        Expect(await web.Click("Another page in a new tab", "link") is null);
        await s.Settle();
        Expect((await web.Text()).Contains("It is only here"), await web.Text());
        Expect(s.Tab != first && s.Tab.Window == first.Window, $"{s.Tab}");
        var tabs = await b.Tabs();
        Expect(tabs.Count == 2 && tabs.Count(t => t.IsShown) == 1 && tabs.First(t => t.IsShown).Tab == s.Tab, string.Join(", ", tabs));
        Expect(await b.At(first) is { IsShown: false, Address: "", Title: "Practice page" }, $"{await b.At(first)}");
        Expect(await b.Show(first) && await b.At(first) is { IsShown: true, Address: "https://practice.example/page.html" }, $"{await b.At(first)}");
        await b.Close([(await b.At(first))!]);
        Expect(await b.At(first) == null, string.Join(", ", await b.Tabs()));
        Expect(await b.Tabs() is [{ IsShown: true }], string.Join(", ", await b.Tabs()));
        await b.Close(await b.Tabs());
        Expect(await Until(async () => (await b.Tabs()).Count == 0), string.Join(", ", await b.Tabs()));
    }));
    [WebTheory, InlineData("msedge.exe"), InlineData("chrome.exe"), InlineData("firefox.exe")]
    public void WhatIsNotLetInStaysShut(string file) => Go(() => Open(file, async (b, web, s, pass) =>
    {
        // Another site comes up, and nothing of it is read.
        Expect(await web.Click("Go away", "link") is null);
        await s.Settle();
        await Until(async () => (await b.At(s.Tab))?.Address.Contains("other.example") == true);
        Expect(!(await web.Text()).Contains("secret"), await web.Text());
        // In a window that says it is private.
        Process.Start(new ProcessStartInfo(b.File, [file switch { "msedge.exe" => "--inprivate", "chrome.exe" => "--incognito", _ => "-private-window" }, "https://practice.example/there"]))?.Dispose();
        Expect(await Until(async () => (await b.Tabs()).Any(t => t.IsPrivate), 15), string.Join(", ", await b.Tabs()));
        Expect((await b.Tabs()).Count(t => !t.IsPrivate) == 1, string.Join(", ", await b.Tabs()));
        // What somebody builds on this PC is put before them, and not read.
        var own = await BrowserSurface.Open(U($"http://localhost:{Site.Own}/there"), b, pass: pass);
        Expect(own.WasShown && await Until(async () => (await b.At(own.Tab)) is { IsShown: true } t && t.Address.StartsWith($"http://localhost:{Site.Own}/")), $"{await b.At(own.Tab)}");
        Expect(!(await own.Read()).Text.Contains("secret"));
    }, "/links"));
    [WebTheory, InlineData("msedge.exe"), InlineData("chrome.exe"), InlineData("firefox.exe")]
    public void StaysBehindAndSeesLoading(string file) => Go(async () =>
    {
        await using var p = await Practice.Open();
        await Open(file, async (b, web, s, pass) =>
        {
            Expect(await web.Says("Second half", 8), await web.Text());
            await Win.ComeForward(Win.H((long)(nint)Process.GetProcessById(p.Real.Pid).MainWindowHandle));
            var tab = await b.Open(U("https://practice.example/page2.html"), true);
            Expect(p.Real.IsInFront && !b.IsInFront);
            Expect(await Until(async () => (await b.At(tab))?.Title == "Another practice page"), $"{await b.At(tab)}");
            Expect(await b.Show(tab) && b.IsInFront && b.IsSeen(tab.Window));
            Site.Hold();
            try
            {
                var held = await b.Open(U("https://practice.example/held"), false);
                var isSeen = await Until(() => b.IsLoading(held), 8);
                var then = await b.Signs(held);
                Site.LetGo();
                Expect(await Until(async () => !await b.IsLoading(held), 8), "it says that it loads for ever");
                Expect(isSeen, $"never seen loading\n{then}\nand then\n{await b.Signs(held)}");
            }
            finally { Site.LetGo(); }
        }, "/slow");
    });
    /// <summary>The page says itself how far it is scrolled, and the list in it too.</summary>
    [WebTheory, InlineData("msedge.exe"), InlineData("chrome.exe"), InlineData("firefox.exe")]
    public void Scrolls(string file) => Go(() => Open(file, async (b, web, s, pass) =>
    {
        async Task<(int Page, int List)> at() { var t = await web.Text(); return Rx.Make(@"page at (\d+), list at (\d+)").Match(t) is { Success: true } m ? (int.Parse(m.Groups[1].Value), int.Parse(m.Groups[2].Value)) : throw new Failure($"it doesn't say where it is\n{t}"); }
        async Task<(int Page, int List)> to(string where, int? id = null)
        {
            var was = await at();
            var no = id is { } i ? await web.Do("do", "scroll", "id", i, "text", where) : await web.Do("do", "scroll", "text", where);
            Expect(no == null, $"{where} {id}: {no}");
            Expect(await Until(async () => await at() != was), $"{where} {id}: still at {was}");
            // Some glide there.
            for (var k = 0; k < 20 && await at() is var one && (await Task.Delay(120).ContinueWith(_ => at()).Unwrap()) != one; k++) { }
            return await at();
        }
        Expect(await at() == (0, 0));
        var down = await to("down");
        Expect(down is { Page: > 200, List: 0 }, $"{down}");
        var up = await to("up");
        Expect(up.Page < down.Page && up.List == 0, $"{up}");
        // Firefox brings the first line into view, and the edge above it stays.
        for (var k = 0; k < 8 && up.Page > 40; k++) up = await to("up");
        Expect(up.Page <= 40, $"{up}");
        // With the number of something in the list it is the list that moves.
        var row = await web.Id("Row 1", "button");
        var list = await to("down", row);
        Expect(list.Page == up.Page && list.List > 50, $"{list}\n{await b.Around(s.Tab, "Row 1")}");
        var end = await to("end");
        Expect(end.Page > 3000 && await web.Says("The end of the page"), $"{end}");
        // At the end nothing moves any more, neither the page nor what the browser has around it.
        var (tabs, front) = (await b.Tabs(), Win.Title(Win.Front));
        var no = await web.Do("do", "scroll", "text", "down");
        Expect(no?.Contains("any further") == true && await at() == end, no);
        Expect((await b.Tabs()).SequenceEqual(tabs), $"{string.Join(", ", tabs)}, and now {string.Join(", ", await b.Tabs())}");
        Expect(b.IsInFront, $"“{front}”, and now “{Win.Title(Win.Front)}”");
        // Edge and Chrome do it when they are asked to, without bringing something into view.
        await to("up");
        var before = await at();
        var isDone = await ((IBrowser)b).Page(s.Tab, pass).Scroll(null, true, false);
        Expect(isDone == (file != "firefox.exe") && (!isDone || await Until(async () => (await at()).Page < before.Page)), $"{isDone} {before} {await at()}");
    }, "/long"));
    private static async Task Keep(BrowserSurface s, string file, string what)
    {
        Shots.Keep($"{file}-{what}.txt", System.Text.Encoding.UTF8.GetBytes((await s.Read()).Text));
        if (Win.H(s.Tab.Window) is { IsNull: false } h) Shots.Keep($"{file}-{what}.png", (await Pictures.Window(h)).Bytes);
    }
}
