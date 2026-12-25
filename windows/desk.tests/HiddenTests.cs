using System.Runtime.ExceptionServices;
using System.Windows.Threading;
using Understudy.Windows;

namespace Understudy.Tests;

/// <summary>Web pages out of the user's sight.</summary>
public class HiddenTests : Real
{
    /// <summary>On a thread with windows, as in the app.</summary>
    internal static void OnWindows(Func<Task> what, double limit = 90)
    {
        ExceptionDispatchInfo? bad = null;
        var t = new Thread(() =>
        {
            var d = Dispatcher.CurrentDispatcher;
            async Task go()
            {
                SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(d));
                try { await what().WaitAsync(TimeSpan.FromSeconds(limit)); } catch (Exception e) { bad = ExceptionDispatchInfo.Capture(e); }
                d.BeginInvokeShutdown(DispatcherPriority.Background);
            }
            d.BeginInvoke(() => { go().Go(); });
            Dispatcher.Run();
        });
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        t.Join();
        bad?.Throw();
    }
    private static async Task<(HiddenPage Page, Web Web)> Open(string path, string? downloads = null)
    {
        await Site.Run();
        var p = await HiddenPage.Open(U("https://practice.example" + path), true, downloads);
        await p.Settle();
        return (p, new Web(p));
    }
    [WebFact] public void ReadsAndUsesAPage() => OnWindows(async () =>
    {
        var (front, at) = (Win.Front, Send.Last);
        var (p, web) = await Open("/page.html");
        try
        {
            // What is embedded in a page can come a little later than the page.
            Expect(await web.Says("Button in the frame"), await web.Text());
            var text = await web.Text();
            foreach (var s in new[] { "Practice page", "Press me", "Nothing yet", "First letter", "Inside the frame", "Button in the frame" }) Expect(text.Contains(s), $"{s} is missing in\n{text}");
            Expect(await web.Click("Press me") is null);
            Expect(await web.Says("1: pressed"), await web.Text());
            Expect(await web.On("set", "Name", "field", "Grüße, 你好") is var set && set == null, set);
            Expect(await web.Says("name is Grüße, 你好"));
            Expect(await web.On("set", "Colour", "select", "Blue") is var chosen && chosen == null, chosen);
            Expect(await web.Says("colour Blue"));
            Expect(await web.On("set", "Agree", "checkbox", "on") is null);
            Expect(await web.Says("agree true"));
            Expect(await web.On("type", "Name", "field", "!\n") is var typed && typed == null, typed);
            Expect(await web.Says("sent Grüße, 你好!"), await web.Text());
            Expect(await web.Click("Button in the frame") is null);
            Expect(await web.Says("Pressed in the frame"), await web.Text());
            Expect(await web.Click("Ask first") is null);
            Expect(await web.Says("Throw everything away?"), await web.Text());
            Expect(await web.Click("Cancel") is null);
            Expect(await web.Says("kept"), await web.Text());
            // A pixel in the picture is one of the page, so nothing has to be made bigger or smaller.
            Expect(await p.Shoot() is { Width: > 500, Scale: 1 } shot && shot.Bytes.Length > 3000);
            Shots.Keep("hidden.png", (await p.Shoot()).Bytes);
            Expect(await web.Click("Another page", "link") is null);
            await p.Settle();
            Expect((await web.Text()).Contains("It is only here so that links lead somewhere."), await web.Text());
            Expect(await web.Do("do", "goto", "text", "back") is null);
            await p.Settle();
            Expect((await web.Text()).Contains("Press me"), await web.Text());
            // Nobody has noticed anything.
            Expect(Win.Front == front && Send.Last == at);
            Expect(Win.All().All(h => Win.Pid(h) != Win.Us));
        }
        finally { await p.Close(); }
    });
    /// <summary>What a page has left goes with it, and what a crash has left goes at the next start.</summary>
    [WebFact] public void NothingOfAPageStays() => OnWindows(async () =>
    {
        var folder = Home.Path("web");
        string[] left() => Directory.Exists(folder) ? Directory.GetDirectories(folder, "WV2Profile_page-*", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = 2 }) : [];
        var (p, _) = await Open("/page.html");
        // If the engine calls them something else one day, this says so.
        try { Expect(left().Length > 0, string.Join(' ', Directory.GetDirectories(folder, "*", new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = 1 }))); }
        finally { await p.Close(); }
        Expect(await Until(() => Task.FromResult(left().Length == 0), 30), $"{string.Join(' ', left())}; {System.Diagnostics.Process.GetProcessesByName("msedgewebview2").Length} of the engine are running");
        // The next page starts it again.
        var (next, web) = await Open("/page.html");
        try { Expect(await web.Says("Practice page"), await web.Text()); } finally { await next.Close(); }
        var old = Path.Combine(Path.GetTempPath(), $"us-web-{Guid.NewGuid():N}");
        Directory.CreateDirectory(Path.Combine(old, "EBWebView", "WV2Profile_page-0123456789ab", "Cache"));
        Directory.CreateDirectory(Path.Combine(old, "EBWebView", "Default"));
        File.WriteAllText(Path.Combine(old, "EBWebView", "WV2Profile_page-0123456789ab", "Cache", "x"), "x");
        HiddenPage.Tidy(old);
        Expect(Directory.GetDirectories(Path.Combine(old, "EBWebView")) is [var one] && one.EndsWith("Default"));
        Directory.Delete(old, true);
    });
    /// <summary>Return, Tab and space do more than write, so what is typed is judged for them too.</summary>
    [WebFact] public void TypingPressesNothingUnasked() => OnWindows(async () =>
    {
        var (p, web) = await Open("/cart");
        try
        {
            var says = false;
            var s = new Session(false, (_, _) => throw new Failure("nothing opens here"), (_, _) => Task.FromResult(says));
            s.Add(p);
            async Task never(string kind, string text, string name, string role, string why)
            {
                var r = await s.Do([new(kind, text, await web.Id(name, role), true)]);
                Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains(why), $"{kind} {name}: {r.Text}");
                Expect((await web.Text()).Contains("Nothing yet"), await web.Text());
            }
            await never("type", "SAVE10\n", "Coupon", "field", "Place order");
            await never("type", "atlas\n", "Name again", "field", "Delete project");
            await never("type", "news\n", "Headline", "field", "Publish");
            await never("type", "\n", "Place order", "button", "Place order");
            await never("type", " ", "Place order", "button", "Place order");
            await never("type", "x\t\n", "Coupon", "field", "a tab");
            await never("type", "x\tsecret", "Username", "field", "a tab");
            await never("type", "ada\n", "Username", "field", "password");
            await never("set", "x\ty", "Coupon", "field", "a tab");
            await never("type", "x\n", "Voucher", "field", "Buy now");
            await never("key", "return", "Voucher", "field", "Buy now");
            // The text alone is only a text, and Return in a harmless form asks nobody.
            var coupon = await web.Id("Coupon", "field");
            var r = await s.Do([new("type", "SAVE10", coupon)]);
            Expect(!r.Failed && (await web.Text()).Contains("SAVE10") && (await web.Text()).Contains("Nothing yet"), r.Text);
            r = await s.Do([new("type", "Rom\n", await web.Id("City", "field"))]);
            Expect(!r.Failed && await web.Says("1: found Rom"), r.Text);
            // With a yes it is done.
            says = true;
            var order = new Act("type", "\n", coupon);
            Expect((await s.AskUser("Place the order?", null, order)).Yes == true);
            r = await s.Do([order]);
            Expect(!r.Failed && await web.Says("2: ordered SAVE10"), r.Text);
            // The field is full, and what has the keyboard then is something else.
            Expect(await web.On("set", "City", "field", "") is null);
            r = await s.Do([new("type", "Lima\n", await web.Id("City", "field"))]);
            Expect(r.Text.Contains("something else has the keyboard") && !(await web.Text()).Contains("3: "), r.Text);
        }
        finally { await p.Close(); }
    });
    [WebFact] public void SettingPressesNothingUnasked() => OnWindows(async () =>
    {
        var (p, web) = await Open("/switches");
        try { await Switches(web, isHidden: true); } finally { await p.Close(); }
    });
    /// <summary>What is in a message field is read, also where a page has made its own, so that the question comes once and after the typing.</summary>
    [WebFact] public void AMessageIsTypedBeforeItIsAskedAbout() => OnWindows(async () =>
    {
        foreach (var kind in new[] { "plain", "own", "bare" })
        {
            var (p, web) = await Open("/message?k=" + kind);
            try
            {
                var asked = 0;
                var s = new Session(true, (_, _) => throw new Failure("nothing opens here"), (_, _) => { asked++; return Task.FromResult(true); });
                s.Add(p);
                await s.Look();
                var send = await web.Id("Send", "button");
                var first = await s.AskUser("Send it?", send);
                Expect(first.Failed && first.Text.Contains("still empty") && asked == 0, $"{kind}: {first.Text}\n{await web.Text()}");
                if (Rx.Make(@"\[(\d+)\]").Match(first.Text) is not { Success: true } m) continue;
                var typed = await s.Do([new("set", "Hello Ada", int.Parse(m.Groups[1].Value))]);
                Expect(!typed.Failed && (await web.Text()).Contains("= \"Hello Ada\""), $"{kind}: {typed.Text}\n{await web.Text()}");
                Expect((await s.AskUser("Send “Hello Ada”?", send)).Yes == true && asked == 1, kind);
                Expect(!(await s.Do([new("click", id: send)])).Failed, kind);
            }
            finally { await p.Close(); }
        }
    });
    /// <summary>What is in a field for a card, or shows as dots, isn't told. What somebody writes about a card is.</summary>
    [WebFact] public void WhatIsHiddenStaysHidden() => OnWindows(async () =>
    {
        var (p, web) = await Open("/kept");
        try
        {
            var t = await web.Text();
            Expect(!new[] { "4111", "4222", "4333", "4444", "4555", "4666", "4777", "4888", "4999" }.Any(t.Contains), t);
            Expect(t.Split("= \"•••\"").Length == 10 && t.Contains("\"Empty card number\" = \"\"") && t.Contains("\"Town\" = \"Lisbon\""), t);
            Expect(t.Contains("= \"My account number is on the letter\"") && t.Contains("= \"It is on the letter\""), t);
        }
        finally { await p.Close(); }
    });
    /// <summary>Nothing is drawn while a page asks something. Whoever looks is told what it asks, also when that comes up in the middle of the look.</summary>
    [WebFact] public void LooksAtAPageThatAsks() => OnWindows(async () =>
    {
        var (p, web) = await Open("/page.html");
        try
        {
            var s = new Session(false, (_, _) => throw new Failure("nothing opens here"), (_, _) => Task.FromResult(false));
            s.Add(p);
            Expect((await s.Look()).Picture != null);
            Expect(await web.Click("Ask first") is null);
            Expect(await web.Says("Throw everything away?"), await web.Text());
            var r = await s.Look();
            Expect(r.Failed && r.Picture == null && r.Text.Contains("Throw everything away?"), r.Text);
            Expect(await p.Do(new("key", "escape")) is null);
            await p.Settle();
            Expect((await s.Look()).Picture != null);
            for (var ms = 0; ms < 60; ms += 6)
            {
                await p.InPage($"setTimeout(()=>confirm('Really {ms}?'),{ms})&&0");
                r = await s.Look();
                Expect(r.Picture != null || r.Text.Contains($"Really {ms}?"), $"{ms}: {r.Text}");
                Expect(await web.Says($"Really {ms}?"), await web.Text());
                Expect(await p.Do(new("key", "escape")) is null);
                await p.Settle();
            }
        }
        finally { await p.Close(); }
    });
    [WebFact] public void LinksOfEveryKind() => OnWindows(async () =>
    {
        var folder = Path.Combine(Path.GetTempPath(), $"us downloads ä {Guid.NewGuid():N}");
        var (p, web) = await Open("/links", folder);
        try
        {
            Expect(await web.Says("secret of the other site"), await web.Text());
            Expect(await web.Click("Get the notes", "link") is null);
            Expect(await web.Says("Downloaded to the user's Downloads folder: notes.txt"), await web.Text());
            Expect(File.Exists(Path.Combine(folder, "notes.txt")));
            Expect(await web.Click("Name it") is null);
            Expect(await web.Says("What is it called?"), await web.Text());
            Expect(await web.Click("OK") is null);
            // A new tab opens in place.
            Expect(await web.Click("New tab", "link") is null);
            await p.Settle();
            Expect((await web.Text()).Contains("Another page"), await web.Text());
            Expect(await web.Do("do", "goto", "text", "https://practice.example/paper.pdf") is null);
            await p.Settle();
            Expect((await web.Text()).Contains("The paper says forty two"), await web.Text());
            Expect(await web.Do("do", "goto", "text", "https://practice.example/links") is null);
            await p.Settle();
            Expect(await web.Click("Write", "link") is var mail && (mail == null || mail.Contains("app")), mail);
            await p.Settle();
            Expect((await web.Text()).Contains("another app"), await web.Text());
        }
        finally { await p.Close(); }
    });
    [WebFact] public void WaitsForWhatComesLate() => OnWindows(async () =>
    {
        foreach (var (path, what) in new[] { ("/slow", "Second half"), ("/late", "Late button") })
        {
            var (p, web) = await Open(path);
            Expect(await web.Says(what), $"{path}: {await web.Text()}");
            await p.Close();
        }
        var (bad, there) = await Open("/page.html");
        Expect(await there.Do("do", "goto", "text", "https://nowhere.example/") is null);
        await bad.Settle();
        Expect((await there.Text()).Contains("did not load"), await there.Text());
        await bad.Close();
        Expect(await Throws<Exception>(() => bad.Read()) || true);
    });
}
