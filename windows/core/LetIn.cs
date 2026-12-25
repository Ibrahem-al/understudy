namespace Understudy;

// Before a page in the user's own browser is read.
public sealed partial class Session
{
    /// <summary>Everything that has to be settled before the page in window <paramref name="n"/> is read. Null when it may be.</summary>
    private async Task<Result?> LetIn(int n, BrowserSurface w)
    {
        Result over(string s, bool stays = false)
        {
            if (stays) return new(s, true);
            w.Close().Go();
            windows.Remove(n);
            Forget(n);
            (yes, Current) = (null, Last(n));
            isAdrift = true;
            return new(s, true);
        }
        // On the way in it may go over a page that is off limits or without encryption. Nothing is read there, so it only counts as not being in yet.
        bool isPassing(Uri at) => at.Scheme != "https" || !IsApple(at) && Rules.Site(at, askedByUser, true) != null;
        for (var turns = 0; ;)
        {
            await Pass();
            if (windows.GetValueOrDefault(n) != w) return new($"Window {n} has gone meanwhile.", true);
            if (await w.Here() is not { } u) return over("The user has closed the tab. Don't open it again unless the task still needs it.");
            if (Links.Host(u) == "" || u.Scheme is not ("http" or "https")) return over("The page didn't load.");
            string site = Logins.Site(u), page = PlaceOf(u).Split('#')[0];
            var isApple = IsApple(u);
            var isOnTheWay = !isApple && !isIn.Contains(page) && Rules.IsSignInOnTheWay(u);
            if (!isApple && !isOnTheWay)
            {
                if (Rules.Site(u, askedByUser, true) != null) { Refused = true; Log.Add("-> a page that is off limits"); return over(OffLimits); }
                if (u.Scheme != "https") return over("The tab shows a page without encryption (http) now, and nothing is read there. It stays open for the user.");
            }
            var kind = isApple || isOnTheWay ? PageKind.SignIn : await w.Kind();
            if (kind == PageKind.Check && !isIn.Contains(page))
            {
                // Most of them let one through by themselves after a moment.
                var isStill = true;
                for (var k = 0; k < 12 && isStill; k++) { await Pass(); await Task.Delay(500 / Hurry, stop); isStill = await KindOf(w) == PageKind.Check; }
                if (!isStill) { await w.Settle(); continue; }
                if (++turns > 12) { Refused = true; return over("The site keeps asking whether the user is human. Finish and say so."); }
                Log.Add($"the user's turn to show {site} that they are human");
                var gone = 0;
                var no = await TheirTurn(w, over, () => Front!.Prove(site, async () =>
                {
                    if (await Maybe(w.Here) is not { } at) return true;
                    gone = isPassing(at) || await KindOf(w) == PageKind.Check ? 0 : gone + 1;
                    return gone >= 2;
                }), "the user didn't do it", "The user doesn't want to do that now. Finish and say so. The page is open in front of them.");
                if (no != null) return no;
                if (gone == 0) isIn.Add(page);
                await w.Settle();
                continue;
            }
            if (kind == PageKind.SignIn && !isIn.Contains(page))
            {
                // A step after the other: name, password, code. All of them are one turn, unless something in between was a page of its own.
                if (++turns > 12) { Refused = true; return over("The site keeps asking for a sign-in. Finish and say so."); }
                Log.Add($"the user's turn to sign in at {site}");
                var still = 0;
                var no = await TheirTurn(w, over, () => Front!.Turn(site, async () =>
                {
                    // Twice in a row, because on the way there is often a page that only leads on. Where nothing shows that they are in, it can also be a slow one,
                    // or a step that doesn't look like one.
                    if (await Maybe(w.Here) is not { } at) return true;
                    var k = Links.Host(at) == "appleid.apple.com" || isPassing(at) ? PageKind.SignIn : await KindOf(w) ?? PageKind.Unclear;
                    still = k == PageKind.SignIn ? 0 : still + 1;
                    return still >= (k == PageKind.SignedIn ? 2 : 6);
                }), "the user didn't sign in", "The user doesn't want to sign in there now. Finish and say so. The page is open in front of them.");
                if (no != null) return no;
                // They have said so themselves, and it still looks the same.
                if (still == 0) isIn.Add(page);
                await w.Settle();
                continue;
            }
            // A page has led the task to where somebody's account is run, on a site that the user hasn't named.
            HashSet<string> others = [.. hasSeen.Where(s => s != site)];
            if (kind != PageKind.SignedOut && !w.IsTheirs && others.Count > 0 && Meant.IsAccount(u) && !mayHear.Contains(site) && !Meant.Names(site, Wish) && await MayGoOn(site, others, "opens the account pages there") is { } stopped) return over(stopped.Text, stopped.Text == TookBack);
            // Mail and messages go by themselves, also where the rest of the site was let in before.
            var isMail = Meant.HoldsMessages(u);
            void isRead() { hasSeen.Add(site); if (kind != PageKind.SignedOut && Counts(u, kind == PageKind.SignedIn) is { } s) hasRead.Add(s); }
            if (w.Site == site && (w.IsAllowed || kind == PageKind.SignedOut) && (w.Messages || !isMail)) { isRead(); return null; }
            if (kind != PageKind.SignedOut)
            {
                if (!HasNoAccounts(site))
                {
                    // Without its name, because it may have come up by itself.
                    if (await Permission(site, PlaceOf(u)) is { } no) return over(no.Text == TookBack ? no.Text : "The user said no to working on the page that is in the tab now. It was them, and not the site, so say it like that. Don't ask again. Go on without it if you can, and otherwise finish and say so.", no.Text == TookBack);
                    accounts[n] = (site, PlaceOf(u));
                }
                w.Accept(site, true, isMail);
                // It may have gone on while the user was asked.
                if (await w.Here() is { } at && (Logins.Site(at) != site || Meant.HoldsMessages(at) != isMail)) continue;
                isRead();
                return null;
            }
            w.Accept(site, false, isMail);
            isRead();
            return null;
        }
    }
    /// <summary>The user does something on the page themselves. Null when they have.</summary>
    private async Task<Result?> TheirTurn(BrowserSurface w, Func<string, bool, Result> over, Func<Task<bool>> wait, string log, string no)
    {
        var start = Awake.Now;
        w.IsTheirTurn = true;
        yes = null;
        try
        {
            if (Front != null && await wait()) return null;
            Refused = true;
            Log.Add(log);
            return over(no, false);
        }
        catch (Withdrawn) { return over(TookBack, true); }
        finally { paused += Awake.Now - start; w.IsTheirTurn = false; }
    }

    /// <summary>The model has found a sign-in that wasn't recognized. The user's turn, and then what the page shows. Null when there is no page of theirs here.
    /// <paramref name="isProof"/>: the page wants to see that they are human.</summary>
    public async Task<Result?> HandOver(bool isProof = false)
    {
        var n = Current;
        if (Front == null || windows.GetValueOrDefault(n) is not BrowserSurface w || await w.Here() is not { } u) return null;
        if (!IsApple(u))
        {
            if (Rules.Site(u, askedByUser, true) != null) { Refused = true; Log.Add("-> a page that is off limits"); return new(OffLimits, true); }
            if (u.Scheme != "https" || Links.Host(u) == "") return new("There is no page to sign in to in that tab now. Look again.", true);
        }
        Log.Add($"the user's turn {(isProof ? "to show that they are human" : "to sign in")} at {Links.Host(u)}");
        var was = u.AbsoluteUri;
        var away = 0;
        async Task<bool> isThrough()
        {
            if (await Maybe(w.Here) is not { } at) return true;
            away = at.AbsoluteUri == was ? 0 : away + 1;
            // Only passing through somewhere is no end yet, and nothing is read there.
            if (away < 2 || at.Scheme != "https" || Rules.Site(at, askedByUser, true) != null) return false;
            return await KindOf(w) is not (PageKind.SignIn or PageKind.Check);
        }
        if (await TheirTurn(w, (s, _) => new(s, true), () => isProof ? Front.Prove(Logins.Site(u), isThrough) : Front.Turn(Logins.Site(u), isThrough), "the user didn't do it", $"The user doesn't want to {(isProof ? "do that" : "sign in there")} now. Finish and say so.") is { } no) return no;
        return await Shown(n, $"The user has just {(isProof ? "shown there that they are human" : "signed in")}.\n");
    }
}
