namespace Understudy.Tests;

public class MeantTests : Checks
{
    static Uri u(string s) => U(s);
    [Fact] public void SitesTheyName()
    {
        foreach (var (s, w) in new[] { ("youtube.com", "open up Sam's newest video on YouTube"), ("github.com", "look at my GitHub"), ("ebay.com", "check my orders on ebay"), ("netflix.com", "play something on netflix"), ("mine.example", "go to mine.example"), ("example.org", "open example dot org"), ("bestbuy.com", "how much is it at Best Buy?") }) { Expect(Meant.Names(s, w), $"{s} in {w}"); }
        // Anybody can have a site that is called like something people say.
        foreach (var (s, w) in new[] { ("weather.com", "how is the weather"), ("recipes.com", "find me some recipes"), ("evil.example", "open evil"), ("mail.com", "read my mail"), ("netflix.evil.example", "open netflix"), ("notgithub.com", "open github"), ("github.io", "open github"), ("youtube.com", "find a video, but not on youtube"), ("mine.example", "open mine.example.org") }) { Expect(!Meant.Names(s, w), $"{s} in {w}"); }
    }
    // What they have said last wins, for sites and apps as well as for mail.
    [Fact] public void WhatTheyTookBack()
    {
        var later = "\nLater the user added: ";
        foreach (var w in new[] { "never mind GitHub, just the weather", "nevermind github, just the weather", "forget about GitHub", "actually don't use github", "nvm github, find it on npm", "not on GitHub", "skip GitHub please", "leave github out of it", "no, not GitHub", "nvm just open the weather", "use npm instead of github" }) {
            Expect(!Meant.Names("github.com", "look it up on github" + later + w) && !Meant.Names("github.com", "look it up on github" + later + w, closely: true), $"{w}");
        }
        foreach (var w in new[] { "don't sign out of GitHub", "do not post anything on GitHub", "don't forget to look at the newest one", "nvm just open the newest one", "just the first page", "the one with the most stars, not the others" }) { Expect(Meant.Names("github.com", "look it up on github" + later + w), $"{w}"); }
        Expect(!Meant.Names("github.com", "check my github, actually nvm just open the weather") && Meant.Names("weather.com", "check my github, nvm go to weather.com") && Meant.Names("github.com", "find the flight, nvm open my github"));
        Expect(Meant.Names("github.com", "never mind GitHub, just the weather" + later + "ok, look at GitHub too"));
        Expect(Meant.Names("telorix.com", "find me a table at telorix in the background and show it once it's booked, actually nvm just open up the page where telorix takes bookings"));
        Expect(!Meant.App("Notes", "write it in my notes" + later + "never mind the notes, just tell me") && Meant.App("Notes", "write it in my notes" + later + "don't delete any notes"));
        var mail = u("https://mail.google.com/mail/u/0/");
        foreach (var w in new[] { "never mind Gmail, just the weather", "nevermind gmail, just the weather", "Nevermind the mail", "forget my mail", "nvm just open the weather", "leave my inbox alone" }) { Expect(!Meant.Messages(mail, "check my gmail" + later + w), $"{w}"); }
        Expect(Meant.Messages(mail, "don't forget to check my mail") && Meant.Messages(mail, "look at my newest mail, nvm open the one from Bob") && !Meant.Messages(mail, "check my mail, nvm just open the weather"));
    }
    // Before it gets to know what was read elsewhere.
    [Fact] public void SitesTheySendATaskTo()
    {
        foreach (var (s, w) in new[] { ("github.com", "check my github"), ("netflix.com", "put it on netflix"), ("nimbus.com", "enter it at nimbus"), ("nimbus.net", "enter it at nimbus.net"), ("docs.google.com/forms", "fill in the google form") }) { Expect(Meant.Names(s, w, closely: true), $"{s} in {w}"); }
        foreach (var (s, w) in new[] { ("nimbus.com", "summarize the email from Nimbus"), ("nimbus.net", "enter it at nimbus"), ("github.net", "open github"), ("sites.google.com", "search google for it") }) { Expect(!Meant.Names(s, w, closely: true), $"{s} in {w}"); }
        Expect(!Meant.Names("github.net", "check my github"));
    }
    [Fact] public void MessagesTheyAskFor()
    {
        foreach (var (a, w) in new[] { ("https://mail.google.com/mail/u/0", "is there something new in my inbox"), ("https://mail.google.com/mail", "open gmail"), ("https://outlook.office.com/mail/", "summarize the email from Grace"), ("https://web.whatsapp.com/", "open whatsapp"), ("https://www.instagram.com/direct/inbox/", "answer my DMs on instagram"), ("https://discord.com/channels/1", "what did they say on discord") }) { Expect(Meant.Messages(u(a), w), $"{a} {w}"); }
        foreach (var (a, w) in new[] { ("https://mail.google.com/mail", "open google docs"), ("https://mail.google.com/mail", "find the newest video, don't look at my mail"), ("https://www.instagram.com/direct/inbox/", "open instagram"), ("https://web.whatsapp.com/", "read the news"), ("https://mail.google.com/mail", "answer the messages on discord") }) { Expect(!Meant.Messages(u(a), w), $"{a} {w}"); }
        Expect(Meant.Messages("Mail", "read my newest email") && Meant.Messages("Messages", "text Grace that I'm late") && Meant.Messages("Messages", "Text Grace that I'm late") && !Meant.Messages("Mail", "open my notes") && !Meant.Messages("Messages", "there is an error, look at it"));
        var mail = u("https://mail.google.com/mail/u/0/"); var dms = u("https://www.instagram.com/direct/inbox/");
        foreach (var w in new[] { "find the email address of the dean", "sign me up for the newsletter", "what's the weather outlook for tomorrow", "find it in my mail\nLater the user added: don't look in my mail" }) { Expect(!Meant.Messages(mail, w), $"{w}"); }
        foreach (var w in new[] { "what does this error message mean", "open chat gpt and ask it for a joke", "read my messages\nLater the user added: no, not my messages" }) { Expect(!Meant.Messages(dms, w) && !Meant.Messages("Messages", w), $"{w}"); }
        // What isn't to be done with them takes no yes back, and what isn't to be looked at does.
        foreach (var w in new[] { "read my mail\nLater the user added: don't send any emails", "summarize my inbox\nLater the user added: but don't delete any mails", "summarize my mail\nLater the user added: do not reply to the email yet", "summarize my mail\nLater the user added: don't be so slow, just check the mail" }) { Expect(Meant.Messages(mail, w), $"{w}"); }
        foreach (var w in new[] { "read my mail\nLater the user added: stay out of my inbox", "read my mail\nLater the user added: no, not my mail", "read my mail\nLater the user added: I don't want you to read my emails", "read my mail\nLater the user added: leave my inbox alone" }) { Expect(!Meant.Messages(mail, w), $"{w}"); }
        Expect(Meant.Messages(dms, "check my DMs\nLater the user added: never message anyone"));
        foreach (var w in new[] { "find the invoice\nLater the user added: it's in my mail", "summarize my mail\nLater the user added: don't tell me about the mails from Bob", "don't look in my mail\nLater the user added: ok, look in my mail" }) { Expect(Meant.Messages(mail, w), $"{w}"); }
    }
    [Fact] public void AppsTheyMean()
    {
        Expect(Meant.App("Notes", "write it down for me") && Meant.App("Microsoft Excel", "make a spreadsheet of it") && Meant.App("TextEdit", "open textedit") && !Meant.App("Notes", "find a flight") && !Meant.App("Script Editor", "summarize this"));
    }
    // An address may carry only what they have said themselves.
    [Fact] public void WhatAnAddressTells()
    {
        var w = "find flights to Lisbon in March under 300 dollars";
        foreach (var a in new[] { "https://a.example/search?q=flights+to+lisbon", "https://a.example/flights/lisbon/march?page=2", "https://www.a.example/", "https://a.example/news" }) { Expect(Meant.IsSaid(u(a), w), $"{a}"); }
        foreach (var a in new[] { "https://a.example/search?q=flights+ada", "https://lisbon-4711.a.example/", "https://a.example/news?a=12&b=34", "https://a.example/?q=%25", "https://a.example:8443/", "https://ada@a.example/", "https://a.example/flights#ada", "https://a.example/5551234", "https://a.example/l/i/s/b/o/n" }) { Expect(!Meant.IsSaid(u(a), w), $"{a}"); }
    }
    [Fact] public void WhatIsTheirsAlone()
    {
        foreach (var a in new[] { "https://www.youtube.com/watch?v=x", "https://en.wikipedia.org/wiki/Bridge", "https://www.google.com/search?q=bridge", "https://www.amazon.com/dp/B0" }) { Expect(!Meant.IsPersonal(u(a)), $"{a}"); }
        foreach (var a in new[] { "https://www.youtube.com/feed/history", "https://docs.google.com/document/1", "https://www.google.com/drive", "https://www.amazon.com/your-orders/orders", "https://mine.example/", "https://github.com/ada", "https://mail.google.com/mail", "https://www.amazon.com/a/addresses", "https://www.amazon.com/cpe/yourpayments/wallet", "https://www.amazon.com/progress-tracker/package", "https://www.airbnb.com/trips/v1", "https://www.booking.com/mytrips.html" }) { Expect(Meant.IsPersonal(u(a)), $"{a}"); }
        // Without a sign of an account only what its address says.
        foreach (var a in new[] { "https://mine.example/", "https://support.google.com/x", "https://a.example/best-pancakes-you-will-ever-make/", "https://a.example/my-favorite-pancakes/", "https://a.example/2026/12/a-short-history-of-pancakes", "https://a.example/road-trip-lisbon", "https://a.example/history/rome", "https://www.example.edu/library", "https://docs.github.com/en/x", "https://acme.zendesk.com/hc/en-us/articles/1" }) { Expect(!Meant.IsPersonal(u(a), isSignedIn: false), $"{a}"); }
        foreach (var a in new[] { "https://en.wikipedia.org/wiki/History_of_Portugal", "https://www.nytimes.com/2026/12/01/dining/your-best-pancakes.html", "https://www.theguardian.com/education/history" }) { Expect(!Meant.IsPersonal(u(a)), $"{a}"); }
        foreach (var a in new[] { "https://www.youtube.com/playlist?list=WL", "https://www.amazon.com/gp/css/order-history", "https://www.amazon.com/gp/your-account/order-details", "https://www.amazon.com/gp/buyagain", "https://www.ebay.com/myb/PurchaseHistory" }) { Expect(Meant.IsPersonal(u(a)), $"{a}"); }
        // Under a name of their own.
        foreach (var a in new[] { "https://acme.atlassian.net/wiki/spaces/HR/pages/1", "https://acme.sharepoint.com/sites/x/a.docx", "https://acme.instructure.com/courses/1", "https://acme.lightning.force.com/lightning/r/Case/1", "https://acme.zendesk.com/agent/tickets/1", "https://blackboard.example.edu/ultra/stream", "https://jira.a.example/browse/X-1", "https://1.portal.a.example/", "https://us-east-1.console.aws.amazon.com/ec2" }) { Expect(Meant.IsPersonal(u(a), isSignedIn: false), $"{a}"); }
        // Where anybody can put up a page that gets what is entered there.
        foreach (var (a, p) in new[] { ("https://forms.office.com/r/x", "forms.office.com"), ("https://forms.cloud.microsoft/r/x", "forms.cloud.microsoft"), ("https://script.google.com./macros/s/x/exec", "script.google.com"), ("https://docs.google.com/%66orms/d/e/x/viewform", "docs.google.com/forms"), ("https://docs.google.com/document/1", null), ("https://outlook.office.com/mail/", null) }) { Expect(Meant.Published(u(a)) == p, $"{a}"); }
        foreach (var a in new[] { "https://mine.example/my/orders", "https://app.mine.example/x", "https://www.notion.so/x", "https://docs.google.com/document/1", "https://mail.google.com/mail" }) { Expect(Meant.IsPersonal(u(a), isSignedIn: false), $"{a}"); }
        foreach (var a in new[] { "https://github.com/settings/keys", "https://accounts.google.com/x", "https://a.example/account/security", "https://github.com/ada/repo/settings", "https://a.example/oauth/authorize?x=1", "https://a.example/#/settings/tokens" }) { Expect(Meant.IsAccount(u(a)), $"{a}"); }
        foreach (var a in new[] { "https://docs.github.com/en/authentication/ssh", "https://a.example/news", "https://support.google.com/accounts/answer/1", "https://a.example/blog/2026/how-tokens-work" }) { Expect(!Meant.IsAccount(u(a)), $"{a}"); }
    }
    // Only these put a task off. Everything else is for now.
    [Fact] public void LaterOnlyInTheirWords()
    {
        foreach (var (s, g) in new[] { ("find me a flight to Rome later", "Find me a flight to Rome"), ("Later, clean up my downloads folder.", "Clean up my downloads folder"), ("after that, open YouTube", "Open YouTube"), ("when you're done, summarize this page", "Summarize this page"), ("open github once you're finished with that", "Open github"), ("open the video later", "Open the video"), ("check what's new when you're done", "Check what's new"), ("add book a table to your list", "Book a table"), ("add buy a train ticket to the queue", "Buy a train ticket"), ("Later, email Sam the list", "Email Sam the list"), ("When you're done, send Alex the list", "Send Alex the list"), ("add order a pizza to the task list", "Order a pizza"), ("add find a hotel to the end of your list", "Find a hotel"), ("check the weather later", "Check the weather"), ("add find me a flight to the queue", "Find me a flight"), ("find me a hotel in Lisbon and add it to the end of the queue", "Find me a hotel in Lisbon"), ("put this at the end of the line: write a note about the bridge", "Write a note about the bridge"), ("send the mail to Grace later", "Send the mail to Grace"), ("look for a table for two later", "Look for a table for two"), ("summarize it later", "Summarize it"), ("ok, do the translation, then please open my notes later on", null) }) { Expect(g == null || Words.Later(s) == g, $"{s} {(Words.Later(s) ?? "-")}"); }
        foreach (var s in new[] { "open up Sam's newest video", "add this video to watch later", "remind me later to call Grace", "add this song to the queue", "add milk to my shopping list", "find a later flight", "look up what happened later that day", "add milk to the list", "write a mail to Grace that I come later today", "find the video about queues", "is this open later tonight", "what comes after that", "see you later", "open the todo list", "check if it's going to rain later", "find a restaurant that's open later", "find restaurants open later", "look up what happened after that", "find out who won afterwards", "add buy milk to my to-do list", "add buy milk to my list", "find flights leaving later", "tell Grace I'll call her later", "send mom a message that I'll be home later", "reply to Bob that we can talk later", "email the dean that I'll send the form later", "write Grace that I can't make it until later", "tell Grace to call me later", "tell Grace I'll call her once it's done", "open it now, not later", "add buy milk to the list", "put call mom on the list", "Add buy milk to the list, please", "Add to the list: buy milk", "Add read chapter 5 to the list", "Message Alex talk later", "text Sam see you later", "tell Alex we'll catch up later" }) { Expect(Words.Later(s) == null, $"{s} {(Words.Later(s) ?? "-")}"); }
    }
    [Fact] public void WhatKindOfPageItIs()
    {
        PageKind kind(string a, bool p = false, bool n = false, bool brief = false, bool leave = false, bool into = false, bool menu = false, bool code = false) => SignedOut.Kind(U(a), p, n, brief, leave, into, menu, code);
        Expect(kind("https://login.microsoftonline.com/common/oauth2/authorize", n: true) == PageKind.SignIn);
        Expect(kind("https://login.microsoftonline.com/common/SAS", brief: true) == PageKind.SignIn, "the step with the code");
        Expect(kind("https://mine.example/verify", brief: true, code: true) == PageKind.SignIn && kind("https://mine.example/news", code: true) == PageKind.Unclear);
        Expect(kind("https://shop.example/login", p: true) == PageKind.SignIn && kind("https://www.facebook.com/", p: true, brief: true) == PageKind.SignIn);
        Expect(kind("https://forum.example/thread/1", p: true, into: true) == PageKind.SignedOut, "a field in a corner");
        Expect(kind("https://it.example.edu/schoolweb", into: true) == PageKind.SignedOut);
        Expect(kind("https://shop.example/", leave: true, into: true) == PageKind.SignedIn && kind("https://shop.example/", menu: true) == PageKind.SignedIn && kind("https://shop.example/", into: true, menu: true) == PageKind.SignedOut && kind("https://shop.example/") == PageKind.Unclear);
    }
    [Fact] public void WhatOneLoginCovers()
    {
        foreach (var (h, s) in new[] { ("github.com", "github.com"), ("gist.github.com", "github.com"), ("a.b.example.co.uk", "example.co.uk"), ("ada.github.io", "ada.github.io"), ("x.ada.github.io", "ada.github.io"), ("team.slack.com", "team.slack.com"), ("localhost", "localhost"), ("10.0.0.1", "10.0.0.1"), ("WWW.Shop.DK", "shop.dk") }) { Expect(Logins.Site(h) == s, $"{h}"); }
    }

}
