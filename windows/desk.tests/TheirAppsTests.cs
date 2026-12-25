using System.Diagnostics;
using Understudy.Windows;

namespace Understudy.Tests;

/// <summary>Programs that come with Windows. In the Notepad and the File Explorer of Windows 11, empty panes say that they have the keyboard as well, and only one thing does.</summary>
public class TheirAppsTests : Real
{
    private static Session In(AppSurface a) { var s = new Session(false, (_, _) => throw new Failure("nothing opens here"), (_, _) => Task.FromResult(false)); s.Add(a); return s; }
    private static async Task<Node?> Keyboard(RealApp a) => (await a.Look()).SelectMany(n => n.All()).Where(n => n.HasKeyboard).ToList() is [var one] ? one : null;
    private static async Task Keep(AppSurface a, string name) { try { Shots.Keep($"{name}.txt", System.Text.Encoding.UTF8.GetBytes((await a.Read()).Text)); Shots.Keep($"{name}.png", (await a.Shoot()).Bytes); } catch (Exception e) when (e is Failure or Quit) { } }
    private static void End(string program) { foreach (var p in Process.GetProcessesByName(program)) using (p) try { p.Kill(); p.WaitForExit(3000); } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { } }

    [Fact] public void TypesAtTheCursorInNotepad() => Go(async () =>
    {
        End("notepad");
        await Programs.Read();
        Rules.Apps = Programs;
        var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        var existing = Path.Combine(documents, "already-here.txt");
        Directory.CreateDirectory(documents);
        File.WriteAllText(existing, "x");
        string[] files() => Directory.Exists(documents) ? Directory.GetFiles(documents) : [];
        var before = files();
        var pass = Begun();
        var real = (RealApp)await Desktop.Work(Programs.Find("Notepad")!.Path, [], pass, false, default);
        var app = new AppSurface(real, pass);
        var s = In(app);
        try
        {
            Expect(await Until(async () => (await app.Read()).Text.Contains("field \"Text"), 15), (await app.Read()).Text);
            Expect(await Until(async () => await Keyboard(real) is { Name: var name } && name.StartsWith("Text", StringComparison.Ordinal)), $"{(await Keyboard(real))?.Name}");
            Shots.Note($"the cursor in Notepad: {await Eyes.Shared.Do(() => Eyes.Shared.Focused() is { } e ? $"{Eyes.Text(e, global::Windows.Win32.UI.Accessibility.UIA_PROPERTY_ID.UIA_ClassNamePropertyId)} {Send.Cursor(Win.H(Eyes.Number(e, global::Windows.Win32.UI.Accessibility.UIA_PROPERTY_ID.UIA_NativeWindowHandlePropertyId)))}" : "nowhere")}");
            var r = await s.Do([new("type", "hello there\nand on")]);
            Expect(!r.Failed && (await app.Read()).Text is var t && t.Contains("hello there") && t.Contains("and on"), $"{r.Text}\n{(await app.Read()).Text}");
            // Signs that are on no key, and a shortcut right after them.
            r = await s.Do([new("type", " Grüße, 你好 😀 (1 + 1)"), new("key", "return"), new("type", "Zoë"), new("key", "backspace")]);
            Expect(!r.Failed && await Until(async () => (await Keyboard(real))?.Value?.ReplaceLineEndings("\n").Replace('\r', '\n').TrimEnd('\n') == "hello there\nand on Grüße, 你好 😀 (1 + 1)\nZo"), $"{r.Text}\n{(await Keyboard(real))?.Value}");
            // Saving asks where to, and goes no further.
            r = await s.Do([new("key", "ctrl+s")]);
            Expect(!r.Failed && await Until(async () => (await app.Read()).Text.Contains("File name"), 15), $"{r.Text}\n{(await app.Read()).Text}");
            await Keep(app, "notepad-saves");
            var dialogText = (await app.Read()).Text;
            var fileMatch = Rx.Make(@"\[(\d+) select ""File name:"" = ""[^""]*"" \(takes any text\)\]").Match(dialogText);
            Expect(fileMatch.Success && dialogText.Contains("select \"Save as type:\""), dialogText);
            if (fileMatch.Success)
            {
                if (!dialogText.Contains("already-here") && Rx.Make(@"\[(\d+) row ""Documents \(pinned\)""\]").Match(dialogText) is { Success: true } docsRow)
                {
                    var docsId = int.Parse(docsRow.Groups[1].Value);
                    await s.Do([new("click", id: docsId)]);
                    if (!await Until(async () => (await app.Read()).Text.Contains("already-here"), 5)) await s.Do([new("double_click", id: docsId)]);
                    Expect(await Until(async () => (await app.Read()).Text.Contains("already-here"), 10), (await app.Read()).Text);
                    dialogText = (await app.Read()).Text;
                    fileMatch = Rx.Make(@"\[(\d+) select ""File name:"" = ""[^""]*"" \(takes any text\)\]").Match(dialogText);
                }
                var fileId = int.Parse(fileMatch.Groups[1].Value);
                r = await s.Do([new("type", "notes", fileId)]);
                Expect(r.Failed && r.Text.Contains("NOT DONE"), r.Text);
                r = await s.Do([new("type", "notes", fileId, true)]);
                Expect(!r.Failed && await Until(async () => (await app.Read()).Text.Contains("notes")), $"{r.Text}\n{(await app.Read()).Text}");
                var shown = Rx.Make(@"row ""(already-here(?:\.txt)?)").Match(dialogText) is { Success: true } m ? m.Groups[1].Value : "already-here.txt";
                r = await s.Do([new("set", shown, fileId)]);
                Expect(!r.Failed && await Until(async () => (await app.Read()).Text.Contains($"select \"File name:\" = \"{shown}\" (takes any text)")), $"{shown} | {r.Text}\n{(await app.Read()).Text}");
                r = await s.Do([new("set", "draft.txt", fileId)]);
                Expect(!r.Failed && await Until(async () => (await app.Read()).Text.Contains("select \"File name:\" = \"draft.txt\" (takes any text)")), $"{r.Text}\n{(await app.Read()).Text}");
            }
            var save = await app.About(new("key", "return"));
            // None of the buttons in there needs a yes, and those of its scroll bars aren't among them.
            Expect(save is { IsInDialog: true, Name: "File name:", Submits: { } button } && Rules.Press(button, "button") == Verdict.Fine && !button.Contains("Page") && !button.Contains("amount"), $"{save}");
            r = await s.Do([new("key", "escape")]);
            Expect(!r.Failed && await Until(async () => !(await app.Read()).Text.Contains("File name")), $"{r.Text}\n{(await app.Read()).Text}");
            // Pausing while typing stops promptly, also in OneByOne.
            var slow = real.Type(new string('A', 4000));
            Expect(await Until(async () => (await Keyboard(real))?.Value?.Contains("AA") == true), $"{(await Keyboard(real))?.Value}");
            var pausedAt = Awake.Now;
            pass.Pause();
            Expect(await Throws<Failure>(() => slow));
            Expect(Awake.Now - pausedAt < 0.4, $"{Awake.Now - pausedAt:0.00} s");
            pass.Resume();
            // Nothing of it stays, also not for the next start.
            r = await s.Do([new("key", "ctrl+a"), new("key", "backspace")]);
            Expect(!r.Failed && await Until(async () => !(await app.Read()).Text.Contains("hello")), $"{r.Text}\n{(await app.Read()).Text}");
            Expect(files().SequenceEqual(before), string.Join(' ', files().Except(before)));
        }
        finally { await Keep(app, "notepad"); await s.Close(); End("notepad"); if (File.Exists(existing)) File.Delete(existing); }
    });
    [Fact] public void GoesThroughAFolder() => Go(async () =>
    {
        await Programs.Read();
        Rules.Apps = Programs;
        var name = $"us folder {Guid.NewGuid():N}";
        var folder = Path.Combine(Path.GetTempPath(), name);
        Directory.CreateDirectory(folder);
        string[] files = ["first of two.txt", "second of two.txt"];
        foreach (var f in files) File.WriteAllText(Path.Combine(folder, f), "x");
        bool isIt(global::Windows.Win32.Foundation.HWND h) => Win.IsProper(h) && Win.Title(h).Contains(name);
        var explorer = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
        Process.Start(new ProcessStartInfo(explorer, [folder]))?.Dispose();
        var pass = Begun();
        AppSurface? app = null;
        try
        {
            Expect(await Until(() => Task.FromResult(Win.All().Any(isIt)), 20), string.Join(", ", Win.All().Where(Win.IsProper).Select(Win.Title)));
            var real = (RealApp)await Desktop.Work(explorer, [], pass, false, default);
            app = new AppSurface(real, pass);
            var s = In(app);
            Expect(await Until(async () => (await app.Read()).Text is var t && t.Contains("first of two") && t.Contains("second of two"), 15), (await app.Read()).Text);
            var r = await s.Do([new("key", "down")]);
            Expect(!r.Failed, r.Text);
            async Task<Control?> has() => await app.About(new("key", "return"));
            Expect(await Until(async () => await has() is { Role: "row" } c && c.Name.Contains("of two")), $"{await has()}\n{(await app.Read()).Text}");
            Expect(await Keyboard(real) is { Type: Node.ListItem }, $"{(await Keyboard(real))?.Name}");
            // Return would open it and delete would throw it away, so both are about the file that is chosen.
            var chosen = (await has())!.Name;
            r = await s.Do([new("key", "delete", harmless: true)]);
            Expect(r.Failed && r.Text.Contains("NOT DONE") && r.Text.Contains("deletes something"), r.Text);
            r = await s.Do([new("key", "return")]);
            Expect(r.Failed && r.Text.Contains("NOT DONE"), $"{chosen}: {r.Text}");
            Expect(files.All(f => File.Exists(Path.Combine(folder, f))));
            r = await s.Do([new("key", chosen.StartsWith("first", StringComparison.Ordinal) ? "down" : "up")]);
            Expect(!r.Failed && await Until(async () => await has() is { Role: "row" } c && c.Name.Contains("of two") && c.Name != chosen), $"{chosen}, {await has()}: {r.Text}");
            await Keep(app, "folder");
            await s.Close();
        }
        finally
        {
            foreach (var h in Win.All().Where(isIt)) Win.AskToClose(h);
            await Until(() => Task.FromResult(!Win.All().Any(isIt)));
            Directory.Delete(folder, true);
        }
    });
}
