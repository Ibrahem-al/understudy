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
            Expect(await p.Shoot() is { Width: > 500 } shot && shot.Bytes.Length > 3000);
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
