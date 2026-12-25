namespace Understudy.Tests;

/// <summary>What is pressed, typed and opened in an app. The same rules as on the Mac, with the keys, menus and programs of Windows.</summary>
public class AppRuleTests : Checks
{
    [Fact] public void Shortcuts()
    {
        Verdict judge(string k, Control? c) => Rules.Judge(A(D("do", "key", "text", k)), c, app: true);
        Verdict row(string k) => judge(k, C("row", name: "Report"));
        foreach (var k in new[] { "ctrl+c", "Ctrl + S", "control+shift+z", "cmd+c", "ctrl++", "left", "tab", "escape", "a", "f2", "f5" }) Expect(row(k) == Verdict.Fine, k);
        foreach (var k in new[] { "ctrl+delete", "ctrl+backspace", "ctrl+shift+delete", "shift+delete", "cmd+backspace" }) { Expect(row(k) == Verdict.Ask(Kind.Delete), k); Expect(judge(k, null) == Verdict.Ask(Kind.Delete), k); }
        Expect(row("delete") == Verdict.Unsure(Kind.Delete) && row("ctrl+shift+d") == Verdict.Ask(Kind.Send) && row("ctrl+shift+k") == Verdict.Unsure(Kind.Other));
        Expect(row("alt+s") == Verdict.Ask(Kind.Send), "sends in Outlook");
        foreach (var c in new[] { C("field", secret: true), C("field", card: true) })
        {
            foreach (var k in new[] { "p", "4", "alt+p", "ctrl+return", "ctrl+v", "space", "delete", "return", "shift+insert" }) foreach (var place in new[] { "Drawing", "Roblox Studio" }) Expect(Rules.Judge(A(D("do", "key", "text", k)), c, app: true, place: place).Is == Is.Never, $"{k} went into a closed field");
            foreach (var k in new[] { "escape", "tab", "shift+tab" }) Expect(judge(k, c) == Verdict.Fine, k);
        }
        foreach (var k in new[] { "alt++p", "ctrl+shift++o", "+p", "ctrl++s", "ctrl+", "hyper+a" }) Expect(row(k).Is == Is.Never, $"{k} was read as something else");
        var field = C("field", name: "Title"); var chat = C("field", name: "", message: Rules.IsMessage("", "Slack"));
        Expect(judge("delete", field) == Verdict.Fine && judge("ctrl+delete", field) == Verdict.Fine && judge("return", field) == Verdict.Fine);
        Expect(judge("return", chat) == Verdict.Ask(Kind.Send) && judge("ctrl+return", chat) == Verdict.Ask(Kind.Send) && judge("ctrl+return", field) == Verdict.Unsure(Kind.Send));
        Expect(judge("return", C("field", submits: "Delete")) == Verdict.Ask(Kind.Delete) && judge("return", null) == Verdict.Unsure(Kind.Other));
        Expect(judge("return", C("field", secret: true)).Is == Is.Never, "a sign-in was allowed");
        Verdict type(string t, Control? c) => Rules.Judge(A(D("do", "type", "text", t)), c, app: true);
        Expect(type(" ", C("button", name: "Delete")) == Verdict.Ask(Kind.Delete) && type("x", C("button", name: "Delete")) == Verdict.Fine && type("a b", field) == Verdict.Fine, "a space presses a button");
        Expect(type("a b", null) == Verdict.Unsure(Kind.Other));
        Expect(Rules.Judge(A(D("do", "click", "x", 5, "y", 5)), null, app: true) == Verdict.Unsure(Kind.Other) && type("hi\n", null) == Verdict.Unsure(Kind.Send));
        Expect(Rules.Judge(A(D("do", "key", "text", "ctrl+delete")), null) == Verdict.Fine, "pages are judged by their controls");
        Expect(Rules.IsCard("Card number") && !Rules.IsCard("Card title"));
    }
    /// <summary>They would reach the Start menu, other windows or the whole PC, from an app as from a page.</summary>
    [Fact] public void KeysOfWindowsItself()
    {
        foreach (var k in new[] { "win", "win+r", "Windows + X", "super+l", "win+e", "win+shift+s", "win+alt+k", "alt+tab", "Alt + Shift + Tab", "ctrl+alt+tab", "ctrl+escape", "ctrl+shift+esc", "alt+escape", "alt+space", "alt+f4", "fn+alt+f4", "ctrl+q", "cmd+q", "cmd+shift+q", "ctrl+alt+delete", "Control + Alt + Del", "ctrl+alt+x", "cmd+alt+escape", "printscreen" })
        {
            foreach (var place in new[] { "Drawing", "Roblox Studio" }) Expect(Rules.Judge(A(D("do", "key", "text", k)), C("field", name: "Title"), app: true, place: place).Is == Is.Never, $"{k} reached the PC");
            Expect(Rules.Judge(A(D("do", "key", "text", k)), C("link", name: "Next")).Is == Is.Never, $"{k} reached the PC from a page");
        }
    }
    [Fact] public void WhatIsRiskyInTheirApps()
    {
        foreach (var a in new[] { "PayPal", "My Bank", "Robinhood" }) Expect(Rules.TheirApp(a)?.Contains("banking") == true, a);
        foreach (var a in new[] { "Cursor", "Visual Studio Code", "Visual Studio 2026", "IntelliJ IDEA", "PyCharm CE", "Android Studio", "Zed", "T3 Code", "Codex", "1Password 7", "KeePassXC", "TeamViewer", "Ledger Live", "NordPass", "Phone Link", "Remote Desktop Connection", "Hyper-V Manager", "Command Prompt", "Windows PowerShell", "Terminal", "Settings", "Task Manager", "Microsoft Store" }) Expect(Rules.TheirApp(a)?.Contains("off limits") == true, a);
        foreach (var a in new[] { "Notepad", "Banktivity Guide to Burbank", "Discover", "Roblox Studio", "Codecademy", "Numbers", "Cursory Notes", "File Explorer", "Paint" }) Expect(Rules.TheirApp(a) == null, a);
        Verdict judge(object[] d, Control? c = null, string place = "Letters") => Rules.Judge(A(d), c, app: true, theirs: true, place: place);
        foreach (var t in new[] { "File > Move to Trash", "Recycle Bin > Empty Recycle Bin", "File > Delete Permanently…", "Message > Send", "Edit > Delete > All of Them", "File > Move “a.txt” to the Recycle Bin", "File > Revert To > Last Saved", "File > Close Without Saving", "Share > Nearby sharing", "Source Control > Push…", "File > Open With", "Message > Move to > Trash", "Window > Close Anyway", "Run > Macro", "&File > &Delete" }) Expect(judge(D("do", "menu", "text", t)).Is == Is.Ask, $"{t}: {judge(D("do", "menu", "text", t))}");
        foreach (var t in new[] { "File > Save", "File", "", "Edit > Copy", "Window > Minimize", "&File > &Save\tCtrl+S" }) Expect(judge(D("do", "menu", "text", t)).Is is Is.Fine or Is.Unsure, t);
        // Nothing of theirs is lost or thrown away without a question. In a dialog of Windows a letter alone presses a button.
        var inDialog = C("button", name: "Save As") with { IsInDialog = true };
        foreach (var k in new[] { "n", "d", "alt+n" }) Expect(judge(D("do", "key", "text", k), inDialog).Is == Is.Ask, k);
        Expect(judge(D("do", "type", "text", "n"), inDialog).Is == Is.Ask && judge(D("do", "key", "text", "n"), C("field", name: "File name") with { IsInDialog = true }) == Verdict.Fine);
        foreach (var n in new[] { "Don’t Save", "Don't Save", "&Don't save", "Revert Changes", "Force Quit", "End task", "Discard", "Run anyway", "Enable Content", "Enable Macros" }) Expect(judge(D("do", "click", "id", 1), C("button", name: n)).Is == Is.Ask, n);
        Expect(judge(D("do", "key", "text", "delete"), C("row", name: "a")) == Verdict.Ask(Kind.Delete) && judge(D("do", "key", "text", "delete"), C("field", name: "a")) == Verdict.Fine);
        Expect(judge(D("do", "key", "text", "ctrl+d"), C("row", name: "a"), "File Explorer") == Verdict.Ask(Kind.Delete), "deletes there");
        foreach (var c in new[] { null, C("window", name: "Untitled"), C("", name: "") }) Expect(judge(D("do", "click", "x", 1, "y", 1), c) != Verdict.Fine, $"{c}");
        Expect(judge(D("do", "click", "id", 1), C("window", name: "Taxes")) == Verdict.Fine && judge(D("do", "drag", "x", 1, "y", 1, "to_x", 2, "to_y", 2), C("row", name: "a")) != Verdict.Fine);
        // What isn't known as a control can have a name that says it all.
        foreach (var n in new[] { "Send", "Pay now", "Install", "Empty Trash", "Recycle Bin" }) Expect(judge(D("do", "click", "x", 1, "y", 1, "harmless", true), C("", name: n)).Is == Is.Ask, n);
        Expect(judge(D("do", "click", "x", 1, "y", 1), C("", name: "Clouds")) == Verdict.Unsure(Kind.Other));
        Expect(Rules.Drop("Recycle Bin") == Verdict.Ask(Kind.Delete) && Rules.Drop("Trash") == Verdict.Ask(Kind.Delete) && Rules.Drop("Projects") == Verdict.Unsure(Kind.Other));
        // The address bar there starts whatever program is named in it.
        foreach (var d in new[] { D("do", "set", "text", "cmd"), D("do", "type", "text", "cmd\n"), D("do", "key", "text", "return") }) Expect(judge(d, C("field", name: "Address Bar"), "File Explorer").Is == Is.Never, Text(d));
        Expect(judge(D("do", "set", "text", "letter"), C("field", name: "Search Documents"), "File Explorer") == Verdict.Fine);
    }
    [Fact] public void WhatStartsAProgram()
    {
        foreach (var t in new[] { "Setup.exe 12 MB", "run.bat", "Game Application", "a.ps1", "Letter.docm", "invoice.pdf.exe", "invoice.pdf .scr", "a.lnk", "Report - Shortcut", "x.msix", "disk.iso", "a.HTA", "Fix.reg Registration Entries" }) Expect(Rules.Start(t) == Verdict.Ask(Kind.Install), t);
        foreach (var t in new[] { "letter.pdf", "photo.jpg 2 MB", "notes.txt", "Letter.docx" }) Expect(Rules.Start(t) == Verdict.Unsure(Kind.Install), t);
        foreach (var d in new[] { D("do", "double_click", "id", 1), D("do", "key", "text", "ctrl+o"), D("do", "key", "text", "return"), D("do", "menu", "text", "File > Open"), D("do", "right_click", "id", 1, "text", "Open"), D("do", "right_click", "id", 1, "text", "Run as administrator") }) Expect(Rules.Opens(A(d)), Text(d));
        foreach (var d in new[] { D("do", "click", "id", 1), D("do", "key", "text", "down"), D("do", "menu", "text", "File > New Folder") }) Expect(!Rules.Opens(A(d)), Text(d));
    }
    [Fact] public void StudioReachesLiveGamesOnlyAfterAYes()
    {
        Verdict judge(object[] d, Control? c = null, string place = "Roblox Studio") => Rules.Judge(A(d), c, app: true, place: place);
        foreach (var k in new[] { "alt+p", "option+p", "Alt + Shift + P", "alt+shift+p" }) Expect(judge(D("do", "key", "text", k)) == Verdict.Ask(Kind.Release), k);
        foreach (var k in new[] { "ctrl+shift+o", "cmd+shift+o" }) Expect(judge(D("do", "key", "text", k)).Is == Is.Never, "a place in the cloud could be opened");
        foreach (var (n, k) in new[] { ("Publish to Roblox…", Kind.Release), ("Save to Roblox As…", Kind.Release), ("Publish as Package", Kind.Release), ("Collaborate", Kind.Account), ("Log Out", Kind.Account), ("Game Settings", Kind.Account), ("Buy for 100 Robux", Kind.Pay) })
        {
            Expect(judge(D("do", "click"), C("button", name: n)) == Verdict.Ask(k), n);
            Expect(judge(D("do", "right_click", "text", n), C("row", name: "Part")) == Verdict.Ask(k), $"{n} from a menu");
        }
        var sheet = C("button", name: "Save", around: "Publish Game  Name  Description  Creator");
        Expect(judge(D("do", "click"), sheet) == Verdict.Ask(Kind.Release), "a dialog about publishing, whatever its button says");
        Expect(judge(D("do", "click"), sheet with { Name = "Cancel" }) == Verdict.Fine);
        var bar = C("field", name: "Run a command");
        Expect(judge(D("do", "type", "text", "game:GetService('AssetService'):SavePlaceAsync()"), bar) == Verdict.Ask(Kind.Release));
        Expect(judge(D("do", "type", "text", "Instance.new('Part', workspace)"), bar) == Verdict.Fine && judge(D("do", "key", "text", "ctrl+s"), bar) == Verdict.Fine);
        Expect(judge(D("do", "click"), C("button", name: "Play")) == Verdict.Fine);
    }
    [Fact] public void NoOtherNameGetsAroundARule()
    {
        foreach (var n in new[] { "cmd", "CMD.EXE", "command prompt", @"C:\Windows\System32\cmd.exe", "c:/windows/system32/cmd.exe", @"C:\Windows\System32\..\System32\cmd.exe", "Windows Command Processor", "pwsh", "PowerShell 7", "wt", "Terminal", "Windows Terminal", "regedit.exe", "Registry Editor", "Settings", "Task Manager" }) Expect(Rules.App(n, askedByUser: true) != null, n);
        Expect(Rules.App("Notes", askedByUser: true)?.Contains("off limits") == true, "a renamed copy still says what it is");
        foreach (var n in new[] { "Chrome", "Google Chrome", "msedge", "Microsoft Edge", @"C:\Program Files\Mozilla Firefox\firefox.exe" }) Expect(Rules.App(n, askedByUser: true)?.Contains("web browser") == true, n);
        // A file would be opened by whatever program is set for it, and past the rules for that program.
        foreach (var f in new[] { @"C:\Users\Émile\a.bat", @"C:\Users\Émile\Place.rbxlx", @"C:\Users\Émile\page.html", @"C:\Windows\notes.txt" }) Expect(Rules.App(f, askedByUser: true)?.Contains("not an app") == true, f);
        Expect(Rules.App(@"\\server\share\Tool.exe", askedByUser: true) != null && Rules.App(@"C:\nowhere\Tool", askedByUser: true)?.Contains("no app") == true);
        Expect(Rules.Files([@"C:\Users\Émile\Place.rbxlx"], "Roblox Studio") == null && Rules.Files([@"C:\Users\Émile\letter.txt"], "Roblox Studio") != null && Rules.Files([@"C:\Users\Émile\Place.rbxlx", @"C:\Users\Émile\Two.rbxlx"], "Roblox Studio") != null);
        foreach (var f in new[] { @"\\server\share\a.txt", @"//server/share/a.txt", @"\\?\C:\a.txt", "a.txt", @"C:a.txt", @"C:\Users\Émile\a.ps1", @"C:\Users\Émile\a.docm" }) Expect(Rules.Files([f], "Notepad") != null, f);
        Expect(Rules.Files([@"C:\Users\Émile\letter.txt"], "Notepad") == null && Rules.App("Calculator", askedByUser: false) == null);
        Expect(Rules.Account("Slack") == "Slack" && Rules.Account("Roblox Studio") == "Roblox Studio" && Rules.Account("Notepad") == null && Rules.Account("Blender") == null);
    }
    [Fact] public void MenusInAppsHoldCommands()
    {
        Verdict judge(object[] d, Control? c) => Rules.Judge(A(d), c, app: true, place: "Drawing");
        var row = C("row", name: "Layer 1");
        Expect(judge(D("do", "right_click", "text", "Delete"), row) == Verdict.Ask(Kind.Delete) && judge(D("do", "right_click", "text", "Rename"), row) == Verdict.Fine && judge(D("do", "right_click"), row) == Verdict.Fine);
        Expect(judge(D("do", "set", "text", "Delete"), C("menu button", name: "Actions")) == Verdict.Ask(Kind.Delete));
        Expect(judge(D("do", "drag", "x", 1, "y", 1, "to_x", 5, "to_y", 5), null) == Verdict.Unsure(Kind.Other) && judge(D("do", "key", "text", "alt+k"), row) == Verdict.Unsure(Kind.Other) && judge(D("do", "key", "text", "alt+left"), row) == Verdict.Fine);
    }
}
