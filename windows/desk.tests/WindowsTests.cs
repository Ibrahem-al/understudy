using Understudy.Windows;

namespace Understudy.Tests;

/// <summary>What Windows says about programs, the pipe, the key store and the user's hand.</summary>
public class WindowsTests : Real
{
    [Fact] public void KnowsPrograms() => Go(async () =>
    {
        await Programs.Read();
        Rules.Apps = Programs; // an app that a test before this one has started brought its own
        Expect(Programs.All.Any());
        foreach (var n in new[] { "Microsoft Edge", "msedge" }) Expect(Rules.IsBrowser(n), $"{n}: {Programs.Find(n)}");
        foreach (var n in new[] { "cmd", "Command Prompt", "powershell", "regedit", "Registry Editor", "Task Manager", "wscript", "mmc", @"C:\Windows\System32\cmd.exe", @"C:\Windows\System32\..\system32\CMD.EXE", @"C:\PROGRA~1\..\Windows\regedit.exe" }) Expect(Rules.TheirApp(n) != null, n);
        Expect(Rules.TheirApp("File Explorer") == null, Rules.TheirApp("File Explorer"));
        Expect(Programs.Find("Notepad") is { } notepad && Rules.TheirApp(notepad.Path) == null, $"{Programs.Find("Notepad")}");
        // Somebody's copy under another name is still what it is.
        var copy = Path.Combine(Path.GetTempPath(), $"us notes {Guid.NewGuid():N}.exe");
        File.Copy(Path.Combine(Environment.SystemDirectory, "cmd.exe"), copy);
        Expect(Rules.TheirApp(copy) != null, $"{Programs.Find(copy)}");
        Expect(Programs.Find(copy) is { IsInstalled: false });
        // And another file in its place is looked at anew.
        File.Copy(Practice.Exe, copy, true);
        Expect(Rules.TheirApp(copy) == null, Rules.TheirApp(copy));
        File.Delete(copy);
        Expect(Programs.Find(@"\\localhost\c$\Windows\notepad.exe") == null);
        Expect(!Programs.IsFile(@"\\localhost\c$\Windows\win.ini") && Programs.IsFile(@"C:\Windows\win.ini"));
        Expect(Programs.Find("no such program here") == null);
    });
    [Fact] public void KeepsAKey()
    {
        const string name = "Understudy test: a key that is none";
        Expect(Vault.Read(name) == null);
        Expect(Vault.Write("not-a-key-ä", name));
        Expect(Vault.Read(name) == "not-a-key-ä");
        Expect(Vault.Write(null, name));
        Expect(Vault.Read(name) == null);
        // A test copy never gets the real one.
        Expect(Vault.Read() is null or "a-test");
        Expect(!Vault.Write("x"));
    }
    [Fact] public void OnlyLetsUsIn() => Go(async () =>
    {
        Door.Install();
        Expect(Door.IsOneOfUs(Environment.ProcessId));
        // Windows's own services run as somebody else.
        foreach (var p in System.Diagnostics.Process.GetProcessesByName("services")) Expect(!Door.IsOneOfUs(p.Id));
        var isApp = Wire.IsApp;
        Wire.IsApp = _ => true;
        using var stop = new CancellationTokenSource();
        Wire.Serve((command, args, who) => Task.FromResult(O("said", $"{command} {who} {args["a"]}")), stop.Token);
        Expect((await Wire.Call("ping", O("a", 1), "Ä test"))?["said"]?.ToString() == "ping Ä test 1");
        // This is no app, so nothing would be sent to it.
        Wire.IsApp = isApp;
        Expect(await Throws<Failure>(() => Wire.Call("ping", O("a", 1), "x")));
        // Nobody can take the same place a second time.
        Expect(await Throws<Exception>(() => { using var second = Wire.Listen(Wire.Name, true); return Task.CompletedTask; }));
        stop.Cancel();
        Expect(Door.Caller().Id != "");
    });
    [Fact] public void HearsOnlyTheUser() => Go(async () =>
    {
        int touched = 0, pressed = 0;
        using var h = new Hands(SynchronizationContext.Current!) { Touched = () => touched++, Pressed = _ => pressed++ };
        h.Listen(true);
        await Task.Delay(500);
        var away = h.Away;
        for (var i = 0; i < 10; i++) { Send.Go(100 + i * 20, 200); await Task.Delay(10); }
        await Send.Press("shift", 0.03, () => { });
        await Task.Delay(300);
        Expect(touched == 0 && pressed == 0, $"{touched} {pressed}");
        Expect(h.Away >= away, $"{away} → {h.Away}");
        h.Listen(false);
        Expect(!h.IsListening && !h.IsDown);
    });
    /// <summary>What listens to the user's hand and what reads a window has a thread of its own, and none of them stays, however soon it is over.</summary>
    [Fact] public void NoThreadStays() => Go(async () =>
    {
        static int threads() { using var p = System.Diagnostics.Process.GetCurrentProcess(); return p.Threads.Count; }
        using var guard = new Guard(SynchronizationContext.Current!);
        using var hands = new Hands(SynchronizationContext.Current!);
        async Task round(int k)
        {
            guard.Listen(true);
            hands.Listen(true);
            var e = new Eyes("a test");
            if (k % 4 > 0) await Task.Delay(k % 4);
            guard.Listen(false);
            hands.Listen(false);
            e.Close();
        }
        for (var k = 0; k < 4; k++) await round(k);
        await Task.Delay(1000);
        var before = threads();
        for (var k = 0; k < 60; k++) await round(k);
        Expect(await Until(() => Task.FromResult(threads() < before + 20), 10), $"{before} → {threads()}");
    });
    /// <summary>The switch that lets a program's clicks count is for test copies: not where the user's own tasks are, and not in the copy that is installed, whatever way leads there.</summary>
    [Fact] public void OnlyATestCopyHasATestHand()
    {
        var local = Path.Combine(Path.GetTempPath(), $"us-hand-{Guid.NewGuid():N}");
        string own = Path.Combine(local, "Understudy"), app = Path.Combine(local, "Programs", "Understudy", "app"), installed = Path.Combine(app, "UnderstudyApp.exe"), test = Path.Combine(local, "a test"), built = Path.Combine(local, "built", "UnderstudyApp.exe");
        foreach (var f in new[] { Path.Combine(own, "settings.json"), installed, Path.Combine(test, "settings.json"), built }) { Directory.CreateDirectory(Path.GetDirectoryName(f)!); File.WriteAllText(f, "{}"); }
        // Links that lead there under another name.
        string link(string name, string to)
        {
            var from = Path.Combine(local, name);
            using var p = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("cmd.exe", ["/c", "mklink", "/J", from, to]) { CreateNoWindow = true, UseShellExecute = false })!;
            p.WaitForExit();
            Expect(p.ExitCode == 0 && Directory.Exists(from), name);
            return from;
        }
        string toOwn = link("other", own), toApp = link("more", app);
        try
        {
            Expect(Guard.IsTest(test, built, "1", local));
            foreach (var wish in new[] { null, "", "0", "true" }) Expect(!Guard.IsTest(test, built, wish, local), $"{wish}");
            foreach (var data in new[] { null, own, own + "\\", own.ToUpperInvariant(), own.Replace('\\', '/'), Path.Combine(test, "..", "understudy"), toOwn }) Expect(!Guard.IsTest(data, built, "1", local), data);
            foreach (var program in new[] { "", installed, installed.ToUpperInvariant(), Path.Combine(app, "..", "app", "UnderstudyApp.exe"), Path.Combine(toApp, "UnderstudyApp.exe"), Path.Combine(local, "Programs", "Understudy", "another.exe") }) Expect(!Guard.IsTest(test, program, "1", local), program);
        }
        finally { Directory.Delete(toOwn); Directory.Delete(toApp); Directory.Delete(local, true); }
    }
    [Fact] public void TurnsKnobs()
    {
        var k = new RealKnobs();
        var was = k.IsDark;
        Expect(k.SetDark(!was) && k.IsDark == !was);
        Expect(k.SetDark(was) && k.IsDark == was);
        if (k.Volume is { } v)
        {
            Expect(k.SetVolume(0.4, false) && k.Volume is { } now && Math.Abs(now.Level - 0.4) < 0.02, $"{k.Volume}");
            k.SetVolume(v.Level, v.IsMuted);
        }
        else Expect(!k.SetVolume(0.5, null));
        // The screens of these machines have none.
        Expect(k.Brightness is null or (>= 0 and <= 1));
    }
}
