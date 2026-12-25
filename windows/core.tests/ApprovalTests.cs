namespace Understudy.Tests;

/// <summary>What needs the user's yes, and how far a yes goes.</summary>
public sealed class ApprovalTests : Checks
{
    private readonly Fake shop = new(new Dictionary<int, Control>
    {
        [1] = C("button", "Send"), [2] = C("button", "Pay"), [3] = C("button", "Remove"), [4] = C("button", "Next"), [5] = C("field", "Password", secret: true), [6] = C("button", "Send copy"), [7] = C("button", "Reply"), [8] = C("field", "Comment"), [9] = C("field", "Search messages"),
    });
    private static Act[] Click(int i, bool harmless = false) => [new("click", id: i, harmless: harmless)];
    private Session Of(bool yes, Action<string, string>? heard = null)
    {
        var s = new Session(false, (_, _) => throw new Failure("no"), (q, d) => { heard?.Invoke(q, d); return Task.FromResult(yes); });
        s.Add(shop);
        return s;
    }
    private static Session With(Fake page) { var s = new Session(false, (_, _) => throw new Failure("no"), (_, _) => Task.FromResult(true)); s.Add(page); return s; }

    [Fact] public void NothingRiskyWithoutAYes() => Loop.Run(async () =>
    {
        var s = Of(true);
        foreach (var i in new[] { 1, 2, 3, 5 }) { var r = await s.Do(i == 5 ? [new("set", "x", 5)] : Click(i)); Expect(r.Failed && r.Text.Contains("NOT DONE"), $"{i}"); }
        Expect((await s.Do(Click(1, true))).Failed, "calling it harmless is not enough to send");
        Expect(shop.Pressed.Count == 0);
        Expect(!(await s.Do(Click(4))).Failed);
        Expect(!(await s.Do(Click(3, true))).Failed);
        Expect(shop.Pressed.SequenceEqual([4, 3]));
    });
    /// <summary>"Reply" opens a form first and sends it later, under the same name.</summary>
    [Fact] public void AfterSomethingWasEnteredTheModelCantWaveASendThrough() => Loop.Run(async () =>
    {
        var s = Of(true);
        static Act[] set(int i) => [new("set", "Hello", i)];
        Expect(!(await s.Do(Click(7, true))).Failed, "opens the form");
        Expect(!(await s.Do(set(9))).Failed);
        Expect(!(await s.Do(Click(7, true))).Failed, "a search is nothing to send");
        Expect(!(await s.Do(set(8))).Failed);
        var r = await s.Do(Click(7, true));
        Expect(r.Failed && r.Text.Contains("NOT DONE") && shop.Pressed.SequenceEqual([7, 9, 7, 8]));
        Expect(!(await s.Do(Click(3, true))).Failed, "the others as before");
        await s.AskUser("Send the reply?", 7);
        Expect(!(await s.Do(Click(7))).Failed);
        Expect(!(await s.Do(Click(7, true))).Failed, "it is sent, and a new form can open");
        // Typing with a new line in one step enters text and submits in the same step.
        var form = new Fake(new Dictionary<int, Control> { [1] = C("field", "Comment", submits: "Submit"), [2] = C("field", "Search", submits: "Submit") });
        var first = With(form);
        var typed = await first.Do([new("type", "hello\n", 1, harmless: true)]);
        Expect(typed.Failed && typed.Text.Contains("NOT DONE") && typed.Text.Contains("the user has to agree first") && form.Pressed.Count == 0, typed.Text);
        Expect(!(await first.Do([new("type", "otters\n", 2, harmless: true)])).Failed, "a search enters nothing to send");
        // "Comment" and its four add/close phrases open the box with harmless and ask after text was entered; clicking field "Comment" and button "Comments" stay quiet.
        foreach (var label in new[] { "Comment", "Add comment", "Add a comment", "Add your comment", "Close with comment" })
        {
            var post = new Fake(new Dictionary<int, Control> { [1] = C("button", label), [2] = C("button", "Comments"), [3] = C("field", "Comment") });
            var commenting = With(post);
            Expect(!(await commenting.Do(Click(3))).Failed, $"{label}: clicking field Comment stays quiet");
            Expect((await commenting.Do(Click(1))).Failed, $"{label} needs harmless before anything is typed");
            Expect(!(await commenting.Do(Click(1, true))).Failed, $"{label}: opening the box works with harmless");
            Expect(!(await commenting.Do(Click(2))).Failed, "Comments stays quiet");
            Expect(!(await commenting.Do([new("set", "Nice work", 3)])).Failed);
            var sendComment = await commenting.Do(Click(1, true));
            Expect(sendComment.Failed && sendComment.Text.Contains("NOT DONE") && sendComment.Text.Contains("the user has to agree first"), $"{label}: {sendComment.Text}");
            Expect(!(await commenting.Do(Click(2))).Failed, "Comments still stays quiet after typing");
        }
    });
    [Fact] public void AYesCoversOnlyWhatWasAsked() => Loop.Run(async () =>
    {
        var heard = "";
        var s = Of(true, (_, d) => heard = d);
        Expect((await s.AskUser("Send it?", null)).Failed);
        await s.AskUser("Send it to Ada?", 1);
        Expect(heard == "presses “Send” on shop.example", heard);
        Expect((await s.Do(Click(2))).Failed, "a yes to sending is not a yes to paying");
        Expect(!(await s.Do(Click(1))).Failed);
        Expect((await s.Do(Click(1))).Failed && shop.Pressed.SequenceEqual([1]), "once");
        await s.AskUser("Send it to Ada?", 1);
        shop.At = "other.example";
        Expect((await s.Do(Click(1))).Failed, "not on another site");
        shop.At = "shop.example";
        await s.AskUser("Send it to Ada?", 1);
        Expect(!(await s.Do(Click(4))).Failed);
        Expect((await s.Do(Click(1))).Failed, "and not after something else was done first");
        var two = new Fake((1, "Send"));
        await s.AskUser("Send it to Ada?", 1);
        s.Add(two);
        Expect((await s.Do(Click(1))).Failed, "not in another window");
        Expect(shop.Pressed.SequenceEqual([1, 4]) && two.Pressed.Count == 0);
        var page = Of(true);
        await page.AskUser("Send it to Ada?", 1);
        shop.Count++;
        Expect((await page.Do(Click(1))).Failed, "a page that was loaded anew gives the same number to something else");
        var spot = new Act("click") { X = 5, Y = 5 };
        var there = new Fake() { Anywhere = C("button", "Delete") };
        var s2 = With(there);
        await s2.AskUser("Delete it?", null, spot);
        Expect((await s2.Do([new("scroll", "down"), spot])).Failed && there.Pressed.SequenceEqual([0]), "after scrolling, something else is there");
        await s2.AskUser("Delete it?", null, spot);
        Expect(!(await s2.Do([spot])).Failed);
    });
    /// <summary>The step may bring up its own "Really?", and only that belongs to it.</summary>
    [Fact] public void AYesReachesTheConfirmationOfItsStep() => Loop.Run(async () =>
    {
        var page = new Fake((1, "Delete"), (2, "Pay"));
        var s = With(page);
        foreach (var (id, c) in new[] { (7, C("button", "Delete", around: "Delete the report? This can't be undone.")), (8, C("button", "Delete", around: "All reports")) })
        {
            page.Controls = page.Controls.Where(x => x.Key < 7).ToDictionary();
            await s.Look();
            await s.AskUser("Delete the report?", 1);
            Expect(!(await s.Do(Click(1))).Failed);
            page.Controls[id] = c;
            Expect((await s.Do(Click(id))).Failed == (id == 8), $"{id}");
            Expect((await s.Do(Click(id))).Failed, "once");
        }
    });
    /// <summary>A list that is drawn anew, with another "Delete" in it, is not the confirmation of the first.</summary>
    [Fact] public void AYesEndsWithItsStep() => Loop.Run(async () =>
    {
        var first = C("button", "Delete", around: "Ada: Can you delete this?");
        var page = new Fake(new Dictionary<int, Control> { [1] = first });
        var s = With(page);
        async Task<bool> after(Control c, params Act[] between)
        {
            page.Controls = new() { [1] = first };
            page.Shows = ["# Comments", "Ada: Can you delete this? [1 button \"Delete\"]", "Bob: Are you sure? [2 button \"Reply\"] [3 button \"Delete\"]"];
            await s.Look();
            await s.AskUser("Delete Ada’s comment?", 1);
            Expect(!(await s.Do(Click(1))).Failed);
            page.Controls[9] = c;
            if (between.Length > 0) await s.Do(between);
            return !(await s.Do(Click(9))).Failed;
        }
        Expect(!await after(C("button", "Delete", around: "Bob: Are you sure? Reply Delete")), "that question was there before");
        Expect(!await after(C("button", "Delete", around: "Bob: Are you sure? Reply Delete") with { IsInDialog = true }), "also in a dialog");
        Expect(!await after(C("button", "Delete", around: "Cem: What time is it? Reply Delete")), "a question about something else");
        Expect(!await after(C("button", "Delete", around: "Delete this comment? This can’t be undone."), new Act("scroll", "down")), "not after looking further");
        Expect(await after(C("button", "Delete", around: "Delete this comment? This can’t be undone. Cancel Delete")));
        Expect(await after(C("button", "Delete", around: "Remove it for everyone? Cancel Delete") with { IsInDialog = true }));
        page.Controls[10] = C("field", "Comment");
        Expect(!await after(C("button", "Delete", around: "Delete this comment? This can’t be undone."), new Act("set", "x", 10)), "filling in something else ends it");
    });
    /// <summary>A list that is drawn anew can use the same button, with the same number, for another row.</summary>
    [Fact] public void AYesIsForItsRow() => Loop.Run(async () =>
    {
        var page = new Fake((1, "Delete"));
        var s = With(page);
        page.Rows[1] = "a.txt 3 KB Delete";
        await s.AskUser("Delete a.txt?", 1);
        page.Rows[1] = "b.txt 4 KB Delete";
        Expect((await s.Do(Click(1))).Failed && page.Pressed.Count == 0);
        await s.AskUser("Delete b.txt?", 1);
        Expect((await s.Do([new("double_click", id: 1)])).Failed && page.Pressed.Count == 0, "a yes to one click is none to two");
        Expect(!(await s.Do(Click(1))).Failed);
        await s.AskUser("Press Return?", null, new("key", "return"));
        page.Anywhere = C("button", "Send to everyone");
        Expect((await s.Do([new("key", "return")])).Failed && page.Pressed.SequenceEqual([1]), "something else has the keyboard by now");
    });
    /// <summary>Two dialogs in a row, or a page that was loaded anew: the second question is another one.</summary>
    [Fact] public void AYesCoversOneDialog() => Loop.Run(async () =>
    {
        static Control dialog(string t) => C("dialog", t);
        var page = new Fake();
        var s = With(page);
        async Task start(Control? c = null)
        {
            (page.Controls, page.Pressed) = (new() { [1] = c ?? C("button", "Delete") }, []);
            await s.AskUser("Delete a.txt?", 1);
            Expect(!(await s.Do(Click(1))).Failed);
        }
        await start();
        page.Controls = new() { [90] = dialog("Delete a.txt?") };
        Expect(!(await s.Do(Click(90))).Failed);
        page.Controls = new() { [90] = dialog("Delete b.txt?") };
        Expect((await s.Do(Click(90))).Failed, "the next one");
        await start(dialog("Delete a.txt?"));
        page.Controls = new() { [90] = dialog("Delete b.txt?") };
        Expect((await s.Do(Click(90))).Failed, "the yes was to the dialog itself");
        var sure = C("button", "Delete", around: "Delete this file? This can’t be undone.");
        foreach (var (what, change) in new (string, Action)[]
        {
            ("it was only out of view", () => page.Controls[9] = sure with { IsOld = true }), ("a notice asks nothing", () => page.Controls[9] = sure with { Around = "a.txt will be permanently deleted in 30 days. Delete" }),
            ("a question mark alone", () => page.Controls[9] = C("button", "Delete", around: "Files ? Delete") with { IsInDialog = true }), ("another page", () => page.Count++),
        })
        {
            await start();
            page.Controls[9] = sure;
            change();
            Expect((await s.Do(Click(9))).Failed, what);
        }
        await start();
        page.Controls[9] = sure;
        Expect(!(await s.Do(Click(9))).Failed);
    });
    /// <summary>An app can take seconds to quit, and meanwhile nothing may be pressed in the others.</summary>
    [Fact] public void StopReachesEveryWindowFirst() => Loop.Run(async () =>
    {
        var s = Of(true);
        List<string> heard = [];
        for (var i = 0; i < 2; i++) s.Add(new Fake { Told = heard.Add });
        await s.Close();
        Expect(heard.SequenceEqual(["halt", "halt", "close", "close"]), string.Join(' ', heard));
    });
    /// <summary>An app can take a minute to open. Whoever opens it has to hear at once that it was stopped.</summary>
    [Fact] public void StopReachesAnAppThatIsOpening() => Loop.Run(async () =>
    {
        var (hasBegun, heard) = (false, false);
        List<string> last = [];
        var late = new Fake { Told = last.Add };
        var s = new Session(false, async (_, stop) =>
        {
            hasBegun = true;
            for (var i = 0; i < 500; i++) { if (stop.IsCancellationRequested) { heard = true; break; } await Task.Delay(10); }
            return late;
        }, (_, _) => Task.FromResult(true));
        var t = s.Open("shop.example");
        await Eventually("it opens", () => hasBegun);
        await s.Close();
        Expect(await Throws<OperationCanceledException>(() => t));
        await Eventually("and what still came is closed", () => heard && last.Contains("close"));
    });
    /// <summary>The user pauses between the check and the click, and the page goes on by itself.</summary>
    [Fact] public void AStepIsJudgedAgainAfterAPause() => Loop.Run(async () =>
    {
        var page = new Fake((1, "Next"));
        var passes = 0;
        var s = new Session(false, (_, _) => throw new Failure("no"), (_, _) => Task.FromResult(true), check: async () => { if (++passes == 2) { page.Controls[1] = C("button", "Pay now"); await Task.Delay(80); } });
        s.Add(page);
        Expect((await s.Do(Click(1))).Failed && page.Pressed.Count == 0);
        (page.Controls[1], page.Churns) = (C("button", "Next"), true);
        Expect((await s.Do(Click(1))).Text.Contains("keeps loading") && page.Pressed.Count == 0);
    });
    /// <summary>The user stops an agent, or it closes the window, while its page is still loading.</summary>
    [Fact] public void ClosingWhileAPageLoads() => Loop.Run(async () =>
    {
        for (var how = 0; how < 3; how++)
        {
            var page = new Fake((1, "Next"));
            var s = new Session(false, (_, _) => Task.FromResult<ISurface>(page), (_, _) => Task.FromResult(true));
            if (how > 0) await s.Open("example.com");
            page.Waits = true;
            var t = how == 1 ? s.Do(Click(1)) : s.Open("example.com", keep: true);
            await Eventually("it loads", () => page.IsAsked);
            if (how == 2) { await s.Close(1); await s.Close(2); } else await s.Close();
            page.Waits = false;
            bool failed;
            try { failed = (await t).Failed; } catch (Exception e) when (e is Failure or OperationCanceledException) { failed = true; }
            Expect(failed, $"{how}");
        }
    });
    [Fact] public void ANoIsFinal() => Loop.Run(async () =>
    {
        var s = Of(false);
        Expect((await s.AskUser("Send?", 1)).Text.Contains("said no"));
        Expect(s.Refused);
        Expect((await s.Do(Click(1))).Failed && shop.Pressed.Count == 0);
    });
    [Fact] public void ClosedSitesAreNotOpened() => Loop.Run(async () =>
    {
        var opened = 0;
        var s = new Session(false, (_, _) => { opened++; return Task.FromResult<ISurface>(new Fake()); }, (_, _) => Task.FromResult(true));
        foreach (var a in new[] { "chase.com", "https://mail.google.com", "PowerShell", "ftp://x" }) Expect((await s.Open(a)).Failed, a);
        Expect(opened == 0);
        Expect(!(await s.Open("example.com")).Failed && opened == 1);
        await s.Open("example.org", keep: true);
        Expect(opened == 2);
    });
    /// <summary>A question never waits for its picture for long, also when that can't be stopped.</summary>
    [Fact] public void TheQuestionDoesntWaitForItsPicture() => Loop.Run(async () =>
    {
        var page = new Fake((1, "Pay")) { Takes = 5 };
        var (start, after) = (Awake.Now, 0.0);
        var s = new Session(true, (_, _) => Task.FromResult<ISurface>(page), (_, _) => { after = Awake.Now - start; return Task.FromResult(false); }) { Pictured = p => Expect(p == null) };
        await s.Open("shop.example");
        await s.AskUser("Pay?", 1);
        Expect(after is > 1.4 and < 3, $"{after}");
    });
    /// <summary>A model may open the same page twice, side by side.</summary>
    [Fact] public void TheSamePageIsNotOpenedTwice() => Loop.Run(async () =>
    {
        var opened = 0;
        var s = new Session(true, (_, _) => { opened++; return Task.FromResult<ISurface>(new Fake((1, "Next"))); }, (_, _) => Task.FromResult(false));
        await s.Open("https://mail.google.com");
        Expect((await s.Open("https://mail.google.com", keep: true)).Text.Contains("already") && opened == 1);
        await s.Open("https://example.com", keep: true);
        Expect(opened == 2);
        await s.Do(Click(1), 1);
        await s.Open("https://mail.google.com", keep: true);
        Expect(opened == 3, "the first one has gone on");
    });
    [Fact] public void OnlyOrdinarySecureAddresses()
    {
        foreach (var s in new[] { "https://mail.google.com", "HTTPS://example.com", "youtube.com", "http://example.com/x" }) Expect(Session.ShownPage(s)?.Scheme == "https", s);
        foreach (var s in new[] { "https://google.com@evil.example/", "https://a:b@evil.example/", "javascript:alert(1)", "file:///C:/Windows/win.ini", "mailto:a@b.c", "ms-settings:privacy", "https://localhost/", "https://ch%61se.com/", "https://chase.com/", "Notepad", @"C:\Windows\notepad.exe", "" }) Expect(Session.ShownPage(s) == null, s);
    }
    [Fact] public void Targets()
    {
        static string? page(string s) => (Session.TargetOf(s) as Target.Page)?.At.AbsoluteUri;
        Expect(page("example.com/a?b=c") == "https://example.com/a?b=c");
        Expect(page("http://example.com") == "https://example.com/");
        foreach (var s in new[] { "file:///C:/Windows/win.ini", "javascript://x", "ms-settings:privacy", "shell:startup" }) Expect(Session.TargetOf(s) is not Target.Page, s);
        Expect(Session.TargetOf("Notepad") is Target.App);
    }
    [Fact] public void QuestionsHaveNoInternalNumbers()
    {
        Expect(Session.PlainQuestion("Click the second Delete button (id 7) [7]?") == "Click the second Delete button?");
        Expect(Session.PlainQuestion("Delete report (2023) and 3 files (12)?") == "Delete report (2023) and 3 files (12)?");
    }
    /// <summary>One question for one message, with the text in it: it isn't asked while the message is still empty, and never held up twice.</summary>
    [Fact] public void TheMessageIsTypedBeforeTheQuestion() => Loop.Run(async () =>
    {
        var chat = new Fake(new Dictionary<int, Control>
        {
            [1] = C("button", "Send"), [2] = C("field", "Message", message: true), [3] = C("field", "To"), [4] = C("field", "Search messages", message: true), [5] = C("textbox", "Reply", message: true), [6] = C("field", "A message for the seller (optional)", message: true),
        });
        async Task<(Session, Func<int>)> fresh()
        {
            var n = 0;
            var s = new Session(true, (_, _) => throw new Failure("no"), (_, _) => { n++; return Task.FromResult(true); });
            s.Add(chat);
            await s.Look();
            return (s, () => n);
        }
        static Act[] set(int i, string t = "Hello") => [new("set", t, i)];
        const string empty = "[2 field \"Message\" = \"\"]";
        foreach (var lines in new string[][]
        {
            [empty], [$"[3 field \"To\" = \"Ada\"] {empty}"], ["[4 field \"Search messages\" = \"Ada\"]", empty], ["[2 field = \" \"]"], ["[5 textbox \"Reply\" = \"\" (disabled)]"],
            // What may be left out is another one.
            [$"[3 field \"Phone (optional)\" = \"\"] {empty}"], ["Phone (optional) [3 field = \"\"] Message [2 field = \"\"]"], [$"{empty} Phone (optional) [3 field = \"555\"]"],
        })
        {
            chat.Shows = [.. lines];
            var (t, count) = await fresh();
            var r = await t.AskUser("Send it to Ada?", 1);
            Expect(r.Failed && r.Yes == null && r.Text.Contains("still empty") && count() == 0, $"{lines[0]}: {r.Text}");
            Expect((await t.Do(Click(1))).Failed, "nothing was agreed to");
            Expect((await t.AskUser("Send it to Ada?", 1)).Yes == true && count() == 1, $"told once: {lines[0]}");
        }
        // Typed after that, it is asked once, and the next message is a new one.
        chat.Shows = [empty];
        var (s, asked) = await fresh();
        foreach (var n in new[] { 1, 2 })
        {
            Expect(!(await s.Do(set(3, "Ada"))).Failed, "whom it is for is no message");
            Expect((await s.AskUser("Send it to Ada?", 1)).Failed && asked() == n - 1);
            chat.Shows = ["[2 field \"Message\" = \"Hello\"]"];
            Expect(!(await s.Do(set(2))).Failed);
            Expect((await s.AskUser("Send “Hello” to Ada?", 1)).Yes == true && asked() == n);
            chat.Shows = [empty];
            Expect(!(await s.Do(Click(1))).Failed);
            Expect((await s.Do(Click(1))).Failed, "one yes, one message");
        }
        // As strict as before: another text after the yes ends it.
        chat.Shows = ["[2 field \"Message\" = \"Hello\"]"];
        Expect(!(await s.Do(set(2))).Failed && (await s.AskUser("Send “Hello” to Ada?", 1)).Yes == true && !(await s.Do(set(2, "Bye"))).Failed && (await s.Do(Click(1))).Failed);
        // Asked at once: a field that says nothing about itself, none at all, one with a text besides an empty one, and one that looks empty after typing.
        foreach (var (lines, types) in new (string[], bool)[] { (["[2 field \"Message\"]"], false), (["Chat with Ada"], false), ([empty, "[5 textbox \"Reply\" = \"Hello\"]"], false), (["[4 field \"Search messages\" = \"\"]"], false), (["[6 field \"A message for the sel…\" = \"\"]"], false), ([$"Message (Optional) {empty}"], false), ([$"{empty} (optional) [1 button \"Send\"]"], false), ([empty], true) })
        {
            chat.Shows = [.. lines];
            var (t, count) = await fresh();
            if (types) await t.Do(set(2));
            Expect((await t.AskUser("Send it to Ada?", 1)).Yes == true && count() == 1, lines[0]);
        }
        // What was refused or went wrong is not in the field.
        chat.Shows = [empty];
        foreach (var isWrong in new[] { false, true })
        {
            var (t, count) = await fresh();
            chat.Wrong = isWrong ? "[2] can't be typed into" : null;
            Expect((await t.Do([new("type", isWrong ? "Hello" : "Hello\n", 2)])).Failed);
            chat.Wrong = null;
            Expect((await t.AskUser("Send it to Ada?", 1)).Text.Contains("still empty") && count() == 0, $"{isWrong}");
        }
        // The text is in the step itself.
        var (last, heard) = await fresh();
        Expect((await last.AskUser("Send “Hello” to Ada?", null, new("type", "Hello\n", 2))).Yes == true && heard() == 1);
    });
}
