namespace Understudy;

// What is done in a window, and what the user has to agree to first.
public sealed partial class Session
{
    /// <summary>One list after the other, also when an agent sends two at once: a step has several parts, and they must not get between each other.</summary>
    private readonly SemaphoreSlim acting = new(1, 1);
    private static readonly HashSet<string> steps = Words.Set("click double_click right_click drag set type key menu");
    public Task<Result> Do(IReadOnlyList<Act> list, int? window = null) => Patient(async () =>
    {
        await acting.WaitAsync(stop);
        try { return await Steps(list, window); } finally { acting.Release(); }
    });
    private async Task<Result> Steps(IReadOnlyList<Act> list, int? window)
    {
        if (await Recheck() is { } no0) return no0;
        if (await Adrift(window) is { } no1) return no1;
        var n = window ?? Current;
        if (!windows.TryGetValue(n, out var w)) return new(windows.Count == 0 ? "No window is open. Use open first." : $"There is no window {n}.", true);
        if (list.Count == 0) return new("There were no actions.", true);
        Current = n;
        if (w is BrowserSurface) await SeeWhose();
        string? failed = null;
        List<string> old = seen.GetValueOrDefault(n)?.Lines ?? [], before = old, found = [];
        var i = 0;
        // This step can't do without the user's cursor or keyboard, and waits for its turn.
        var isReal = false;
        bool isThere() => windows.GetValueOrDefault(n) == w;
        // Another task of theirs has worked here since this one last looked. What has the same number may belong to another note or page by now, and a yes was for the old one.
        bool isAnothers(Act a, int k)
        {
            if (Front is not { } f || f.Returns == returns.GetValueOrDefault(n) || a.Kind == "scroll") return false;
            (yes, old) = (null, []);
            failed = $"Action {k + 1} ({list[k].Described}) was NOT DONE: another task of the user's has worked in here since you last looked, so something else may be open now. See what is there, and go on from that.";
            return true;
        }
        void handsDone() { if (w is IBefore b) Front?.HandsDone(b); }
        try
        {
            while (i < list.Count)
            {
                var (a, told) = (w.InPixels(list[i]), list[i].Described);
                bool isNews()
                {
                    if (!hasNews()) return false;
                    failed = $"The user has just said something new, so {(i == 0 ? "nothing" : $"action {i + 1} and what follows")} was done yet. Read it first.";
                    return true;
                }
                await Pass();
                if (isNews()) break;
                if (i > 0) await w.Settle();
                if (i + 1 < list.Count && list[i + 1].Kind == "wait") before = (await w.Read()).Lines;
                // Opened like any other page, with everything that is checked for that. What was planned with a number was for the page before.
                if ((w as BrowserSurface)?.Leaves(a) is { } to)
                {
                    Actions++;
                    var r = await Show(to, false, Wish);
                    List<Act> rest = [.. list.Skip(i + 1)];
                    if (!r.Failed && rest.Count > 0 && windows.GetValueOrDefault(Current) == w && rest.All(x => x.Id == null && x.Kind is "find" or "wait" or "scroll")) { i++; (old, before) = ([], seen.GetValueOrDefault(n)?.Lines ?? []); continue; } // all of the new page is news
                    return rest.Count == 0 ? r : r with { Text = $"What was to be done after action {i + 1} was not done, because that is another page.\n" + r.Text };
                }
                string? wrong = null;
                if (a.Kind == "wait") await Wait(a, w, before);
                else if (a.Kind == "find")
                {
                    try { if (await w.Find(a.Text ?? "") is { } f) found.Add(Words.Unmarked(f)); else wrong = "that works on web pages only, and not while one asks something"; } catch (Failure e) { wrong = e.ToString(); }
                }
                else
                {
                    // It goes on when they let go of the mouse and the keyboard. Before it is judged, because they may have changed something.
                    if (w is BrowserSurface s)
                    {
                        if (await Carries(a, s) is { } no) { failed = $"Action {i + 1} ({told}) was NOT DONE: {no.Text}"; break; }
                        if (Front != null) { if (isReal) { await Front.Hands(true); await Front.LetGo(); } else await Front.HandsOff(s); }
                        if (isAnothers(a, i)) break;
                    }
                    else if (w.IsTheirApp)
                    {
                        if (Front != null) { await Front.Hands(isReal); await Front.LetGo(isStep: true); }
                        if (isAnothers(a, i)) break;
                        // They may have gone to another document. A shortcut is for whatever is in front, and the same number may belong to that document by now, so nothing in the
                        // window may have changed.
                        if (Front != null && Front.Touches != touches.GetValueOrDefault(n) && steps.Contains(a.Kind))
                        {
                            if (a.Id != null && a.Kind is not ("drag" or "key") && await Maybe(() => Still(w)) is { } shows && seen.GetValueOrDefault(n) is { } last && shows.SequenceEqual(last.Lines)) touches[n] = Front.Touches;
                            else
                            {
                                failed = $"Action {i + 1} ({told}) was NOT DONE: the user has used the mouse or the keyboard since you last looked, so something else may be in front or selected now. See what is there, and go on from that.";
                                break;
                            }
                        }
                    }
                    string? refused = null;
                    var isStill = false;
                    for (var tries = 0; !isStill && tries < 8 && !(tries > 0 && hasNews()) && isThere(); tries++)
                    {
                        var loads = await w.Loads();
                        var hand = Front?.Touches;
                        refused = await Refusal(a, n, w);
                        // Loading and looking take time, in which the user may have stopped or changed it. So once more, right before it is done.
                        var t = Awake.Now;
                        await Pass();
                        // After a pause, or on a page that was loaded anew, it may be about something else by now.
                        isStill = await w.Loads() == loads && Awake.Now - t < 0.05 && (!w.IsTheirApp || hand == Front?.Touches);
                    }
                    // Judging it takes time too.
                    if (isNews() || isAnothers(a, i)) break;
                    if (!isThere()) { failed = "The window has gone meanwhile, so nothing more was done."; break; }
                    if (!isStill) { failed = w.IsTheirApp ? "The user keeps using this app, so nothing was done. Look what is there now, and go on from that." : "The page keeps loading anew, so nothing was done."; break; }
                    if (refused != null) wrong = refused;
                    else
                    {
                        if (a.Kind != "scroll") untouched.Remove(n);
                        var y = yes;
                        var isCovered = covered != null;
                        Use(a);
                        if (enters != null) entered[n] = enters;
                        // Judged anew when it is its turn, because the app may show something else by then.
                        try { wrong = await w.Do(a with { Guarded = isCovered }); }
                        catch (NeedsHands) when (!isReal) { (isReal, yes) = (true, y); continue; }
                        catch (Failure e) { wrong = e.ToString(); }
                        if (writes != null && wrong == null) wrote[n] = writes;
                        if (isSending && wrong == null) { entered.Remove(n); wrote.Remove(n); }
                    }
                }
                handsDone();
                isReal = false;
                i++;
                Actions++;
                Log.Add(told + (wrong != null ? $"  -> {wrong}" : ""));
                if (wrong != null)
                {
                    failed = $"Action {i} ({told}) {(wrong.StartsWith("NOT DONE") ? "was " : "failed: ")}{wrong}." + (i < list.Count ? " The ones after it were not done." : "");
                    break;
                }
            }
        }
        finally { handsDone(); }
        var (now, gone) = await Ready(n);
        if (now == null) return gone;
        if (!seen.ContainsKey(n)) old = [];
        seen[n] = now;
        // In a list the same line comes again and again, and after scrolling a list of changes can't tell which of them is meant.
        bool isSame = old.SequenceEqual(now.Lines), hasMoved = !isSame && !w.IsApp && list.Any(a => a.Kind == "scroll");
        var view = hasMoved ? Whole(n, now) : isSame && found.Count > 0 ? null : Changes(old, now.Lines) ?? Whole(n, now);
        return new(string.Join('\n', new[] { failed }.Concat(found).Append(view).Where(s => s != null)), failed != null);
    }

    /// <summary>What an action in the user's browser could tell another site. Null when that is nothing, or they agree.</summary>
    private async Task<Result?> Carries(Act a, BrowserSurface s)
    {
        switch (a.Kind)
        {
            case "goto":
                // Their own tab stays where they left it, unless that is what they want.
                if (a.Text == null || a.Text.Equals("back", StringComparison.OrdinalIgnoreCase)) return s.IsTheirs && !Named.Has(Wish, "back") ? new("this tab was open before, so it stays on its page; use open", true) : null;
                return Links.Parse(a.Text) is { } to && Links.Host(to) != "" ? await MayOpen(to) : null;
            case "set" or "type" or "key" or "drag":
                if (a.Kind == "key" && Keys.OnlyMoves(a.Text ?? "")) return null;
                if (await s.Here() is not { } u) return null;
                // It stays unnamed.
                if (!s.IsLetIn(u)) return new("another page has come up in the tab. Look first", true);
                if (HasNoAccounts(Logins.Site(u)) && IsOnlyWords(a.Text ?? "")) return null;
                // A key that is no letter, such as Return, tells nothing by itself. Pasting may, and so may a word where a key should be.
                var isSaid = a.Kind == "key" ? Keys.SaysNothing(a.Text ?? "") : a.Text != null && Meant.IsSaid(a.Text, Wish);
                return await MayCarry(u, a.Text is { } t && Words.Typed(t) is { } typed ? $"enters {typed} on {Links.Host(u)}" : $"enters something on {Links.Host(u)}", isSaid);
            default: return null;
        }
    }

    internal const string Changed = "NOT DONE: the user said yes, but the text around this control has changed since, so it may be about something else now. Look, and call ask_user again if it is still the right one. If something there changes all the time, such as a countdown, say so instead of asking over and over";
    /// <summary>Why an action must not be done now, or null.</summary>
    private async Task<string?> Refusal(Act a, int n, ISurface w)
    {
        (covered, fillsIn, isOther, isSending, enters, writes) = (null, false, false, false, null, null);
        if (!steps.Contains(a.Kind)) return null;
        var c = await w.About(a);
        if (w.IsApp && c == null && a.Id is { } i) return $"[{i}] is no longer in the window";
        var button = c is { MaySubmit: false } && (c.Role == "field" || c.Message) ? c.Submits : null;
        // For a shortcut its own name: the control that has the keyboard says nothing about it.
        var name = button ?? (w.IsApp && (a.Kind == "menu" || a.Kind == "key" && c?.Role != "button" || a.Kind == "right_click" || a.Kind == "set" && c?.Role == "menu button") || a.Kind is "set" or "type" && c?.Role == "select" ? a.Text : c?.Name);
        var named = name != null ? $"\"{name.Cut(60)}\"" : "this";
        var place = await w.Place();
        var verdict = Rules.Judge(a, c, w.IsApp, w.IsTheirApp, place);
        // In a field for a message the reason is that Return sends it, but what it may press is never left out: a postal code can look like a message.
        var guess = c is { MaySubmit: true, Submits: { } g } && a.Kind is "key" or "type" ? "Return may press " + (g == "" ? "a button that isn't known here" : $"\"{g.Cut(60)}\"") : null;
        var isReason = c != null && Rules.Submits(c) == verdict;
        var what = guess != null && isReason ? guess + ", and that" : named;
        var also = isReason || guess == null ? "" : ", and " + guess;
        var on = w.IsTheirApp ? await w.Under(a) : null;
        if (on is { } o) verdict = verdict.Or(o.IsDrop ? Rules.Drop(o.Text) : Rules.Start(o.Text));
        if (verdict is { Is: Is.Unsure, Kind: Kind.Send } && (entered.GetValueOrDefault(n) == place || Rules.Enters(a, c))) verdict = Verdict.Ask(Kind.Send);
        if (Rules.Enters(a, c)) { enters = place; if (c?.Message != false) writes = place; }
        var loads = await w.Loads();
        if (yes is { } y0 && y0.Window == n && y0.Place == place) fillsIn = a.Kind is "set" or "type" && y0.IsFollowUp(a, c);
        async Task<bool> allowed(Kind k)
        {
            if (yes is not { } y || y.Window != n || y.Place != place || y.Returns != (Front?.Returns ?? 0) || y.Until <= DateTime.UtcNow || !(y.Kind == k || k == Kind.Other || y.Kind == Kind.Other && verdict.Is != Is.Ask) || !y.Covers(a, c, loads)) return false;
            if (w.IsTheirApp && y.Touches != (Front?.Touches ?? 0) && (y.Done != null || await Still(w, isSure: true) is not { } shows || !shows.SequenceEqual(y.Shows))) return false;
            if (y.Done == null)
            {
                if (await w.Row(a) != y.Row || y.Onto != null && y.Onto != on?.Text) { isOther = true; return false; }
                // Only once, or what the step has brought up would count as old after a pause.
                covered = await w.Mark();
            }
            isSending = k == Kind.Send;
            return true;
        }
        switch (verdict.Is)
        {
            case Is.Fine: return null;
            case Is.Never: Refused = true; return $"NOT DONE: {verdict.Why}";
            case Is.Ask:
                if (await allowed(verdict.Kind)) return null;
                if (isOther) return Changed;
                if (w.IsTheirApp && a.Kind == "double_click") return $"NOT DONE: {what} {verdict.Kind.Words()}, so the user has to agree first. Click it once, call ask_user with key return, and press exactly that right after a yes";
                // Something that stays pressed does the same when it is clicked, and a click is easier to ask about.
                var isPress = a.Id != null && c != null && Rules.Presses(a, c);
                return $"NOT DONE: {what} {verdict.Kind.Words()}{also}, so the user has to agree first. Set everything else, then call ask_user with {(a.Kind == "click" && a.Id != null || isPress ? "the id of this control" : Front == null ? "this action" : a.Kind is "menu" or "key" ? $"this in {a.Kind}" : "exactly this in action")}, and {(isPress ? "click it" : "do exactly that")} right after a yes: a yes is for one step, and ends when anything else is done first{(c?.MaySubmit == true && a.Kind is "key" or "type" ? ". Nobody can say which button Return presses there, so if you mean another one, click that one and leave Return out" : "")}";
            default:
                if (a.Harmless || await allowed(verdict.Kind)) return null;
                return isOther ? Changed : $"NOT DONE: {what} possibly {verdict.Kind.Words()}{also}. If it really does, call ask_user first. If it can easily be undone or only opens something, repeat the action with \"harmless\": true";
        }
    }
    /// <summary>Marks a yes as used when its step is done, and ends it when something else is done instead.</summary>
    private void Use(Act a)
    {
        // Looking for the control first is fine. After the step, what comes into view is something else.
        if (yes is not { } y || a.Kind == "scroll" && y.Done == null && !(y.Step.Id == null && y.Step.X != null)) return;
        // Filling in what the confirmation asks for, such as the name to repeat before deleting.
        if (covered == null && fillsIn) return;
        yes = covered is { } v && y.Done == null ? y with { Before = v, Done = DateTime.UtcNow } : null;
    }
    private async Task Wait(Act a, ISurface w, List<string> before)
    {
        var end = Awake.Now + Math.Clamp(double.TryParse(a.Text, System.Globalization.CultureInfo.InvariantCulture, out var s) ? s : 3, 0.2, 15);
        while (Awake.Now < end)
        {
            await Pass();
            if (!(await w.Read()).Lines.SequenceEqual(before)) return;
            await Task.Delay(100, stop);
        }
    }

    /// <summary><paramref name="isBrief"/>: whoever looks still has before them what they have read of a page before, so they only get what is different now.</summary>
    public Task<Result> Look(int? window = null, bool isBrief = false) => Patient(async () =>
    {
        if (await Recheck() is { } no0) return no0;
        if (await Adrift(window) is { } no1) return no1;
        var n = window ?? Current;
        if (!windows.TryGetValue(n, out var w)) return new("No window is open.", true);
        await check();
        Looks++;
        Log.Add("look");
        if (w is BrowserSurface)
        {
            var old = isBrief ? seen.GetValueOrDefault(n)?.Lines : null;
            var (v0, no) = await Ready(n);
            if (v0 == null) return no;
            seen[n] = v0;
            return new("There are no pictures of the user's own browser yet, only the text. " + ((old != null ? Changes(old, v0.Lines) : null) ?? Whole(n, v0)));
        }
        if (w.IsTheirApp && Front != null) await Front.Redrawn();
        Front?.Arrived();
        var (hand, turn, isFresh) = (Front?.Touches ?? 0, Front?.Returns ?? 0, Front?.IsFresh == true);
        var v = await w.Read();
        (seen[n], links[n], touches[n], returns[n]) = (v, await w.Link(), hand, turn);
        if (w.IsTheirApp && isFresh) fresh.Add(n); else fresh.Remove(n);
        Picture picture;
        try { picture = await w.Shoot(); }
        catch (Failure e)
        {
            // What the page asks may have come up since it was read, and that is what has to be answered next.
            var later = await Maybe(w.Read) ?? v;
            (seen[n], links[n]) = (later, await w.Link());
            return new($"No picture: {e}. {Whole(n, later)}", true);
        }
        return Drawing?.Marked(picture, v.Items) is { } d ? new("A pixel in the picture is the point to click.", Picture: d) : new("There is no picture of this window.", true);
    });
    public static IDrawing? Drawing { get; set; }

    /// <summary>Without our own numbers for controls, which mean nothing to the user. Other numbers may be what the question is about.</summary>
    internal static string PlainQuestion(string q) => Words.Clean(Rx.Replace(q, @" *(\((id|control|button|link)[ :#]*\[?\d+\]?\)|\[\d+\])", ""));
    /// <summary>The page with what a yes presses, for the question that comes right after. Out of sight only: on their own screen they see it themselves.</summary>
    public Action<byte[]?> Pictured { get; set; } = _ => { };
    private async Task<byte[]?> Around(Act a, ISurface w)
    {
        if (w is IBefore || a.Id == null && a.X == null || Drawing is not { } drawing) return null;
        async Task<Box?> spot() => a.Id == null ? new Box((a.X ?? 0) - 16, (a.Y ?? 0) - 16, 32, 32) : await w.Spot(a);
        async Task<byte[]?> take()
        {
            try
            {
                if (await spot() is not { } r) return null;
                var p = await w.Shoot();
                // It has to be there still, or the mark is around something else.
                return await spot() == r ? drawing.About(r, p) : null;
            }
            catch (Exception e) when (e is Failure or Busy) { return null; }
        }
        // The question comes also without it.
        return await take().Within(1.5);
    }

    /// <summary><paramref name="id"/> is the control that will be pressed after a yes. <paramref name="action"/> is for a step that is something else, such as a shortcut.</summary>
    private bool isToldToType;
    /// <summary>The field for a message, when it can be read, is empty and may not stay that, and no other one has a text in it.</summary>
    private static async Task<int?> Unwritten(IReadOnlyList<string> lines, ISurface w)
    {
        int? empty = null;
        // Each with the text right before it and right after it: what stands around another field is about that one.
        foreach (var m in lines.SelectMany(l => Words.Matches(@"(?:^|[\[\]])([^\[\]]*)\[(\d+) (?:field|textbox)(?: ""(.*?)"")? = ""([\s\u200B\uFEFF]*""(?=[\] ])(?=(?:[^\[\]]*\]([^\[\]]{0,20}))?))?", l)).Take(12))
        {
            if (!int.TryParse(m[2], out var i) || m[3].Contains("search", StringComparison.OrdinalIgnoreCase) || await w.About(new("click", id: i)) is not { Message: true } c) continue;
            if (m[4] == "") return null;
            // What it is called can be cut off in the line, and can stand beside the field.
            const string may = "(?:optional|opcional|optionnel|facultati|facoltativ|fakultativ|freiwillig|optioneel)";
            if (!Rx.Has(m[1] + " " + m[3] + " " + c.Name, @"\b" + may) && !Rx.Has(m[5], @"^\W*" + may)) empty ??= i;
        }
        return empty;
    }

    public async Task<Result> AskUser(string question, int? id, Act? action = null, int? window = null)
    {
        if (windows.GetValueOrDefault(window ?? Current) is not BrowserSurface) return await Patient(() => Question(question, id, action, window));
        // The browser may be busy, or the tab closed. That ends the question, and not the task.
        try { return await Patient(() => Question(question, id, action, window)); } catch (Failure e) { return new($"Not asked: {e}.", true); }
    }
    private async Task<Result> Question(string question, int? id, Act? action, int? window)
    {
        if (await Adrift(window) is { } adrift) return adrift;
        var n = window ?? Current;
        if (!windows.TryGetValue(n, out var w)) return new("No window is open.", true);
        await check();
        string q = PlainQuestion(question), place = await w.Place();
        if (q.Signs() > 500) return new("That question is too long to be shown whole (500 characters at most).", true);
        if (q == "") return new("Say in the question what you are about to do.", true);
        if (id == null && action == null) return new("Give the id of the control you will press after a yes, so the user sees what the yes is for.", true);
        var press = action ?? new Act("click");
        press = w.InPixels(press with { Id = press.Id ?? id });
        var kind = Kind.Other;
        var isClick = press.Kind.Contains("click");
        var then = isClick ? await w.About(press) : null;
        var there = isClick ? await w.Row(press) : null;
        var left = isClick ? await w.LeaveField(press) : Left.Nothing;
        if (left == Left.Question) return new("The page asks something first. Look, answer that, and then ask the user.", true);
        var loads = await w.Loads();
        var needsFront = w is AppSurface { IsInFront: false } && press.Id == null && press.Kind is "type" or "key";
        if (needsFront && Front != null) await Front.Hands(true);
        Control? found;
        string row;
        try
        {
            if (needsFront && Front != null) await Front.LetGo(isStep: true);
            found = await w.About(press);
            row = await w.Row(press);
        }
        finally { if (needsFront && w is IBefore b) Front?.HandsDone(b); }
        if (press.Id is { } i && found == null) return new($"There is no [{i}] in the window.", true);
        // The question is about what was there before, such as a total that is only worked out now.
        if (left == Left.Field && (then?.Name != found?.Name || then?.Role != found?.Role || there != row)) return new("The page changed when the field before this was left, so the question may no longer be right, and the user was not asked. Look, and ask about what is there now. If something there changes all the time, such as a countdown, say so instead of asking over and over.", true);
        var c = found ?? new Control();
        var verdict = Rules.Judge(press, found, w.IsApp, w.IsTheirApp, place);
        var on = w.IsTheirApp ? await w.Under(press) : null;
        var onto = on is { IsDrop: true } ? on.Value.Text : null;
        if (on is { } o) verdict = verdict.Or(o.IsDrop ? Rules.Drop(o.Text) : Rules.Start(o.Text));
        if (verdict.Is is Is.Ask or Is.Unsure) kind = verdict.Kind;
        // A message or a form that Return sends off.
        else if (c.Message) kind = Kind.Send;
        else if (Rules.Submits(c) is { Is: Is.Ask } k) kind = k.Kind;
        // Said by us and not by the model, so the user knows what the yes is for.
        if (Words.Typed(press.Text ?? "") is not { } step) return new("That text is too long for the user to see whole (400 characters at most), so they can't agree to it. Do it in smaller steps, or without the part that needs their yes.", true);
        // A row in a list has no name of its own, only the text in it.
        var name = c.Name == "" && w.IsTheirApp && press.Kind is "right_click" or "drag" ? Words.Plain(row).Trim() : c.Name;
        var thing = name == "" ? "" : Words.Quote(name) + " ";
        var isField = c.Role is "field" or "textbox";
        var onOther = Words.Plain(onto ?? "").Trim();
        var detail = press.Kind switch
        {
            "key" => $"presses {step} in {place}{(isField && !c.MaySubmit && Keys.Read(press.Text ?? "").Key == "return" && c.Submits is { Length: > 0 } main ? $", which presses {Words.Quote(main)}" : "")}",
            "menu" => $"picks {step} from the menus of {place}",
            "right_click" => thing == "" ? $"picks {step} in the menu in {place}" : $"picks {step} in the menu of {thing}in {place}",
            "drag" => $"drags {(thing == "" ? "something " : thing)}in {place} {(onOther == "" ? "to another place" : $"onto {Words.Quote(onOther)}")}",
            "set" when c.Role is "select" or "menu button" => $"chooses {step} {(thing == "" ? "" : "from " + thing)}in {place}",
            "set" when Rules.Presses(press, c) => $"presses {(thing == "" ? "" : thing + "to set it to ")}{step} in {place}",
            "set" or "type" when action != null => $"enters {step} {(thing == "" ? "" : "into " + thing)}in {place}{(press.Kind != "type" || !Rules.IsLines(press.Text) ? "" : c.MaySubmit ? "" : isField && c.Submits is { Length: > 0 } main ? $", which presses {Words.Quote(main)} with Return" : ", with Return")}",
            _ when c.Name == "" => $"on {place}",
            _ when isField => (!c.MaySubmit && c.Submits is { Length: > 0 } b ? $"presses {Words.Quote(b)} with Return, " : "") + $"in {Words.Quote(c.Name)} on {place}",
            _ => $"presses {Words.Quote(c.Name)} on {place}",
        };
        // Nobody knows it for sure, and it is said like that.
        if (c is { MaySubmit: true, Submits: { } may } && (press.Kind == "key" ? Keys.Read(press.Text ?? "").Key == "return" : press.Kind != "set" && (action == null || Rules.IsLines(press.Text)))) detail += (press.Kind == "key" ? ", and that may press " : ", where Return may press ") + (may == "" ? "a button that isn't known" : Words.Quote(may));
        // The question has to be about what is there now, and the yes about what was there when they read it. So it only comes up once a slow app has shown what they
        // opened there last: later, a yes would be for something they haven't seen.
        var isTheirs = w.IsTheirApp;
        var now = isTheirs ? await Still(w, isSure: true) : [];
        Front?.Arrived();
        var (hand, turn) = (Front?.Touches ?? 0, Front?.Returns ?? 0);
        List<string> shows = now ?? [];
        if (now == null || turn != returns.GetValueOrDefault(n) || isTheirs && (hand != touches.GetValueOrDefault(n) || fresh.Contains(n)) && !shows.SequenceEqual(seen.GetValueOrDefault(n)?.Lines ?? [])) return new("Not asked: something else may be open or selected here since you last looked. Look, and ask about what is there now.", true);
        // They read the text they agree to, and are asked once: typed after the yes, it would use that up. Told only once, or a field that stays empty would hold it up for ever,
        // and not after typing, because a field that doesn't tell what is in it looks empty too, and would get the text twice.
        if (kind == Kind.Send && press.Kind is not ("set" or "type") && !isToldToType && wrote.GetValueOrDefault(n) != place && await Unwritten(isTheirs ? shows : seen.GetValueOrDefault(n)?.Lines ?? [], w) is { } bare)
        {
            isToldToType = true;
            Log.Add("not asked yet: the message is still empty");
            return new($"Not asked yet: the message field [{bare}] is still empty. Type the text there first, and then ask once, with exactly that text in the question. If nothing belongs in that field for this step, leave it empty and ask again.", true);
        }
        isToldToType = false;
        Asked.Add(q);
        Log.Add($"ask_user \"{q.Cut(120)}\"");
        var start = Awake.Now;
        bool answer;
        try { Pictured(await Around(press, w)); answer = await ask(q, detail); }
        catch (Withdrawn) { Log.Add("the question was taken back"); return new(TookBack); }
        finally { paused += Awake.Now - start; }
        if (!answer)
        {
            Refused = true;
            Log.Add("the user said no");
            return new("The user said no. Don't do this step or look for another way to do it. Finish now, and say what was left undone.", Yes: false);
        }
        if (windows.GetValueOrDefault(n) != w) return new("The window has closed since you asked, so this yes counts for nothing. Ask again if the step is still needed.", true);
        Front?.Arrived();
        var later = Front?.Touches ?? 0;
        var isMoved = turn != (Front?.Returns ?? 0);
        if (!isMoved && isTheirs && later != hand) isMoved = await Still(w, isSure: true) is not { } s2 || !s2.SequenceEqual(shows);
        if (isMoved) return new("The user said yes, but something else has been opened or selected here meanwhile, so this yes counts for nothing. Look, and ask again if the step is still needed.", true);
        // They have done nothing here since the last look but answer, or it still shows the same.
        if (isTheirs) touches[n] = later;
        yes = new Allowed(n, loads, kind, place, found, row, press) { Touches = later, Shows = shows, Returns = turn, Onto = onto };
        return new("The user says: yes, go ahead. Do exactly this step next. The yes is for this one step, and ends when anything else is done first.", Yes: true);
    }
}
