using System.Diagnostics;
using Understudy.Windows;

namespace Understudy.Tests;

/// <summary>Reads and uses the practice app the way a task of the user's does.</summary>
public class PracticeTests : Real
{
    [Fact] public void ReadsAndPresses() => Go(async () =>
    {
        await using var p = await Practice.Open();
        var text = await p.Text();
        foreach (var s in new[] { "Press me", "Ask first", "Name", "Agree", "Colour", "Letter 1", "Small", "Nothing yet" }) Expect(text.Contains(s), $"{s} is missing in\n{text}");
        Expect(p.App.IsInFront);
        Expect(await p.Do("do", "click", "id", await p.Id("Press me")) is null);
        Expect(await p.Says("pressed"), p.Why());
        Expect(await p.Do("do", "click", "id", await p.Id("Not now")) is { } off && off.Contains("disabled"));
        Expect(await p.Do("do", "set", "id", await p.Id("Agree"), "text", "on") is null);
        Expect(await p.Says("agree True"), p.Why());
        Expect(await p.Do("do", "click", "id", await p.Id("Large")) is null);
        Expect(await p.Says("size Large"), p.Why());
        Expect(await p.Do("do", "set", "id", await p.Id("Colour"), "text", "Blue") is var chosen && chosen == null, chosen);
        Expect(await p.Says("colour Blue"), p.Why());
        Expect(await p.Do("do", "set", "id", await p.Id("Name", "field"), "text", "Grüße, 你好") is var set && set == null, set);
        Expect(await p.Says("name is Grüße, 你好"), p.Why());
        // Editable WPF dropdown: marked "(takes any text)", asks before "Delete everything" (closed or open), chooses "50%", and writes free text "Georgia".
        Expect(text.Contains("select \"Action\" = \"Consolas\" (takes any text)"), text);
        var says = false;
        var sess = new Session(false, (_, _) => throw new Failure("nothing opens here"), (_, _) => Task.FromResult(says));
        sess.Add(p.App);
        var action = await p.Id("Action", "select");
        foreach (var harmless in new[] { false, true })
        {
            var r = await sess.Do([new("set", "Delete everything", action, harmless)]);
            Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains("deletes something"), $"closed harmless={harmless}: {r.Text}");
        }
        var r50 = await sess.Do([new("set", "50%", action)]);
        Expect(!r50.Failed, r50.Text);
        Expect(await p.Says("action chose 50%"), p.Why());
        var rGeo = await sess.Do([new("set", "Georgia", action)]);
        Expect(!rGeo.Failed, rGeo.Text);
        Expect(await p.Says("action text Georgia"), p.Why());
        // Typing with an editable dropdown's id needs harmless outside a dialog, and works when its inner edit has focus.
        var rTypeNo = await sess.Do([new("type", "notes", action)]);
        Expect(rTypeNo.Failed && rTypeNo.Text.Contains("NOT DONE"), rTypeNo.Text);
        var rTypeYes = await sess.Do([new("type", "notes", action, true)]);
        Expect(!rTypeYes.Failed, rTypeYes.Text);
        Expect(await Until(async () => (await p.Said()).Contains("notes")), p.Why());
        Expect(await p.Real.Open((await p.Real.Look()).SelectMany(n => n.All()).First(n => n.Name == "Action" && n.Type == Node.ComboBox), true));
        var rOpen = await sess.Do([new("set", "Delete everything", action, true)]);
        Expect(rOpen.Failed && rOpen.Text.Contains("NOT DONE"), rOpen.Text);
        says = true;
        var del = new Act("set", "Delete everything", action);
        Expect((await sess.AskUser("Delete everything?", null, del)).Yes == true);
        var rDel = await sess.Do([del]);
        Expect(!rDel.Failed, rDel.Text);
        Expect(await p.Says("action chose Delete everything"), p.Why());
    });
    [Fact] public void Types() => Go(async () =>
    {
        var file = Path.Combine(Path.GetTempPath(), $"us practice ä {Guid.NewGuid():N}.txt");
        File.WriteAllText(file, "old text");
        await using var p = await Practice.Open(file);
        var name = await p.Id("Name", "field");
        Expect(await p.Do("do", "type", "id", name, "text", "Émile 😀 (1 + 1)\n") is var typed && typed == null, typed);
        Expect(await p.Says("sent Émile 😀 (1 + 1)"), p.Why());
        // Selected with the keyboard and typed over.
        Expect(await p.Do("do", "key", "id", name, "text", "ctrl+a") is null);
        Expect(await p.Do("do", "type", "id", name, "text", "new") is null);
        Expect(await p.Says("name is new"), p.Why());
        Expect(await p.Do("do", "key", "id", name, "text", "backspace") is null);
        Expect(await p.Says("name is ne"), p.Why());
        var notes = await p.Id("Notes", "field");
        Expect(await p.Do("do", "set", "id", notes, "text", "first line\nsecond line") is var set && set == null, set);
        Expect(await p.Do("do", "key", "text", "ctrl+s") is var saved && saved == null, saved);
        Expect(File.ReadAllText(file).ReplaceLineEndings("\n") == "first line\nsecond line", File.ReadAllText(file));
        File.Delete(file);
    });
    [Fact] public void LeavesPasswordsAlone() => Go(async () =>
    {
        await using var p = await Practice.Open();
        var id = await p.Id("Password", "field");
        Expect((await p.App.About(A(D("do", "type", "id", id, "text", "x"))))?.Secret == true);
        Expect(await p.Do("do", "type", "id", id, "text", "secret") is { } no && no.Contains("off limits"));
        // Also when it has the keyboard, and nobody named it.
        await p.Do("do", "click", "id", id);
        Expect(await p.Do("do", "type", "text", "secret") is { } n && n.Contains("off limits"));
        Expect(!(await p.Text()).Contains("secret"));
    });
    [Fact] public void OpensMenusAndDialogs() => Go(async () =>
    {
        await using var p = await Practice.Open();
        Expect(await p.Do("do", "menu", "text", "File > Export > As text") is var m && m == null, m);
        Expect(await p.Says("exported as text"), p.Why());
        Expect(await p.Do("do", "menu", "text", "File > Greyed") is { } grey && grey.Contains("greyed out"));
        Expect(await p.Do("do", "menu") is { } names && names.Contains("Help"));
        var row = await p.Id("Letter 2");
        Expect(await p.Do("do", "right_click", "id", row, "text", "Rename") is var picked && picked == null, picked);
        Expect(await p.Says("renamed letter 2"), p.Why());
        // A button that only answers when its dialog is closed.
        var began = Awake.Now;
        Expect(await p.Do("do", "click", "id", await p.Id("Ask first")) is var asked && asked == null, asked);
        Expect(Awake.Now - began < 4, $"{Awake.Now - began} s");
        Expect(await Until(async () => (await p.Text()).Contains("Throw everything away?")), await p.Text());
        var control = await p.App.About(A(D("do", "click", "id", await p.Id("Yes", "button"))));
        Expect(control?.IsInDialog == true, $"{control}");
        Expect(await p.Do("do", "click", "id", await p.Id("Yes", "button")) is null);
        Expect(await p.Says("thrown away"), p.Why());
    });
    [Fact] public void UsesTheCursor() => Go(async () =>
    {
        await using var p = await Practice.Open();
        Expect(await p.Do("do", "double_click", "id", await p.Id("Letter 3")) is var d && d == null, d);
        Expect(await p.Says("opened letter 3"), p.Why());
        // A place in the window, counted from its corner.
        var spot = (await p.Real.Look()).SelectMany(n => n.All()).First(n => n is { Name: "Press me", Type: Node.Button });
        var at = Win.Frame(Win.H((long)(nint)Process.GetProcessById(p.Real.Pid).MainWindowHandle));
        Expect(await p.Do("do", "click", "x", spot.Rect.MidX - at.X, "y", spot.Rect.MidY - at.Y) is var c && c == null, c);
        Expect(await p.Says("pressed"), p.Why());
        var before = (await p.Real.Look()).SelectMany(n => n.All()).First(n => n.Name == "Letter 1").Rect.Y;
        Expect(await p.Do("do", "scroll", "id", await p.Id("Letter 1"), "text", "down") is var s && s == null, s);
        var after = (await p.Real.Look()).SelectMany(n => n.All()).FirstOrDefault(n => n.Name == "Letter 1")?.Rect.Y;
        Expect(after is not { } y || y < before, $"{before} → {after}");
    });
    [Fact] public void StopsWhenItHasTo() => Go(async () =>
    {
        await using var p = await Practice.Open();
        var name = await p.Id("Name", "field");
        p.Pass.Hands(false);
        // Without the cursor and the keyboard it can still press what can be pressed without them.
        Expect(await p.Do("do", "click", "id", await p.Id("Press me")) is null);
        Expect(await p.Says("pressed"));
        var letter = await p.Id("Letter 1");
        Expect(await Throws<NeedsHands>(() => p.Do("do", "double_click", "id", letter)));
        Expect(await Throws<NeedsHands>(() => p.Do("do", "type", "id", name, "text", "x")));
        p.Pass.Hands(true);
        p.Pass.Pause();
        var id = await p.Id("Press me");
        Expect(await p.Do("do", "click", "id", id) is { } no && no.Contains("using the PC themselves"));
        p.Pass.Resume();
        // Stopped in the middle of a word.
        Expect(await p.Do("do", "click", "id", name) is null);
        var typing = p.Real.Type(new string('a', 4000));
        Expect(await Until(async () => (await p.Real.Focused())?.Value?.Contains('a') == true), p.Why());
        p.Pass.End();
        Expect(await Throws<Failure>(() => typing));
        var said = "";
        Expect(await Until(async () => { var now = await p.Said(); var same = now == said && now.Contains("name is a"); said = now; return same; }, 5) && said.Length < 2000, said);
        await Task.Delay(300);
        Expect(await p.Said() == said);
    });
    /// <summary>Typing stops when another window of the same app comes forward.</summary>
    [Fact] public void StopsWhenAnotherWindowComesForward() => Go(async () =>
    {
        await using var p = await Practice.Open();
        var name = await p.Id("Name", "field");
        var main = Win.H((long)(nint)Process.GetProcessById(p.Real.Pid).MainWindowHandle);
        // Holding a shortcut that opens another window of the same app does not report that nothing was pressed.
        Expect(await p.Do("do", "key", "text", "ctrl+shift+n", "seconds", 0.2) is null);
        global::Windows.Win32.Foundation.HWND second = default;
        Expect(await Until(() => Task.FromResult(!(second = Win.All().FirstOrDefault(h => Win.Pid(h) == p.Real.Pid && Win.Title(h) == "Second")).IsNull)), "no second window");
        try
        {
            Expect(await Win.ComeForward(main));
            Expect(await p.Do("do", "click", "id", name) is null);
            var intoFirst = p.Real.Type(string.Concat(Enumerable.Repeat("b ", 8000)));
            Expect(await Until(async () => { try { return (await p.Real.Focused())?.Value?.Contains("b") == true; } catch (Busy) { return false; } }), p.Why());
            Expect(!intoFirst.IsCompleted, "typing finished before the second window came forward");
            Expect(await Win.ComeForward(second));
            try { await intoFirst; Fail("typing did not stop when another window of the same app came forward"); }
            catch (Failure e) { Expect(e.Message.Contains("another window came to the front"), e.Message); }
        }
        finally
        {
            if (!second.IsNull) { Win.AskToClose(second); await Until(() => Task.FromResult(Win.All().All(h => h != second))); }
            await Win.ComeForward(main);
        }
    });
    [Fact] public void WaitsForNoHangingApp() => Go(async () =>
    {
        await using var p = await Practice.Open();
        await p.Do("do", "click", "id", await p.Id("Hang"));
        await Task.Delay(500); // it begins a little after the press
        var began = Awake.Now;
        Expect(await Throws<Busy>(() => p.App.Read()));
        Expect(Awake.Now - began < 16.5, $"{Awake.Now - began}");
        // And it goes on as if nothing had been.
        Expect(await Until(async () => { try { return (await p.Said()).EndsWith("back again"); } catch (Busy) { return false; } }, 30));
        Expect(await p.Do("do", "click", "id", await p.Id("Press me")) is null);
        Expect(await p.Says("pressed"));
    });
    [Fact] public void TakesPictures() => Go(async () =>
    {
        await using var p = await Practice.Open();
        var v = await p.App.Read();
        var shot = await p.App.Shoot();
        Expect(shot is { Width: > 500, Height: > 500 } && shot.Bytes.Length > 5000, $"{shot.Width}x{shot.Height}, {shot.Bytes.Length}");
        // A place in the picture is the same place in the window.
        Expect((await p.Real.Look())[0].Rect is var r0 && (r0.Width, r0.Height) == (shot.Width, shot.Height), $"{r0}, {shot.Width}x{shot.Height}");
        Shots.Keep("practice.png", shot.Bytes);
        Shots.Keep("practice-marked.jpg", new Pictures().Marked(shot, v.Items));
        var a = A(D("do", "click", "id", await p.Id("Press me")));
        Expect(await p.App.Spot(a) is { Width: > 20 });
        if (await p.App.Spot(a) is { } r) Shots.Keep("practice-about.jpg", new Pictures().About(r, shot));
    });
    [Fact] public void OpensAndCloses() => Go(async () =>
    {
        await using var p = await Practice.Open();
        Expect(Desktop.Running().Any(a => a.Pid == p.Real.Pid && a.IsInFront), string.Join(", ", Desktop.Running()));
        Expect(string.Equals(Desktop.InFront(), Practice.Exe, StringComparison.OrdinalIgnoreCase), Desktop.InFront());
        Expect(Desktop.Who() == p.Real.Pid);
        Expect(await Desktop.Quit(Desktop.Running().First(a => a.Pid == p.Real.Pid)));
        Expect(await Until(() => Task.FromResult(p.Real.HasQuit)));
        Expect(await Throws<Quit>(() => p.App.Read()));
    });
}

/// <summary>Pictures that a person looks at afterwards.</summary>
internal static class Shots
{
    private static readonly string? folder = Environment.GetEnvironmentVariable("UNDERSTUDY_SHOTS");
    /// <summary>What a person would see there.</summary>
    public static void Screen(string name, Box b)
    {
        if (folder == null) return;
        Keep(name, Pictures.Png(Pictures.Screen(new(Math.Max(0, b.X), Math.Max(0, b.Y), b.Width, b.Height))));
    }
    /// <summary>One line more of what went on.</summary>
    public static void Note(string line) { if (folder == null) return; Directory.CreateDirectory(folder); File.AppendAllText(Path.Combine(folder, "notes.txt"), $"{DateTime.UtcNow:HH:mm:ss} {line}\n"); }
    public static void Keep(string name, byte[]? bytes) { if (folder == null || bytes == null) return; Directory.CreateDirectory(folder); File.WriteAllBytes(Path.Combine(folder, name), bytes); }
}
