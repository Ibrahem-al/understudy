namespace Understudy.Tests;

/// <summary>"Open YouTube" without a model, and only when the sentence is nothing else.</summary>
public class NamedTests : Checks
{
    private static readonly Dictionary<string, string> apps = new() { ["blender"] = @"C:\Program Files\Blender\blender.exe", ["spotify"] = "app:Spotify", ["mail"] = "app:Mail", ["excel"] = @"C:\Program Files\EXCEL.EXE", ["calendar"] = "app:Calendar", ["netflix"] = "app:Netflix" };
    private static OnlyNamed? Find(string s, params Job[] before) => OnlyNamed.Find(s, before, n => apps.GetValueOrDefault(n));
    private static OnlyNamed Page(string s) => new(U("https://" + s));
    private static OnlyNamed App(string s) => new(App: s);
    private static Job Job(int id, string goal, bool byUser = true, JobState state = JobState.Done, string? page = null, params string[] log) => new() { Id = id, Goal = goal, From = "You", ByUser = byUser, State = state, Page = page, Log = [.. log] };

    [Fact] public void ANameAndNothingElse()
    {
        foreach (var s in new[] { "Open YouTube", "open youtube.", "go to youtube", "Go to YouTube, please.", "hey, can you open YouTube for me", "take me to youtube", "pull up YouTube", "open the YouTube website", "open youtube in a new tab", "OK, open up YouTube right now!", "go to youtube on my pc", "open youtube in Chrome", "open youtube in edge" }) Expect(Find(s) == Page("www.youtube.com"), $"{s}: {Find(s)}");
        foreach (var (s, a) in new[] { ("open the New York Times", "www.nytimes.com"), ("open my gmail", "mail.google.com"), ("go to wikipedia.org", "wikipedia.org"), ("open example dot com", "example.com"), ("go to https://news.ycombinator.com", "news.ycombinator.com"), ("open Google Drive", "drive.google.com"), ("open the netflix site", "www.netflix.com") }) Expect(Find(s) == Page(a), $"{s}: {Find(s)}");
        foreach (var s in new[] { "open Blender", "launch blender", "open the Blender app", "bring up Blender" }) Expect(Find(s) == App("blender"), $"{s}: {Find(s)}");
        Expect(Find("open the Netflix app") == App("netflix") && Find("open the Excel app") == App("excel") && Find("open Excel") == App("excel"));
    }
    [Fact] public void EverythingElseIsForTheModel()
    {
        foreach (var s in new[] { "open the newest video of Veritasium", "open YouTube and search for cats", "search youtube for cats", "open the first result", "open it", "open that page", "open this", "go back to youtube", "open the second one", "open a new tab", "open YouTube's channel page of NASA", "is youtube open", "don't open youtube", "open youtube in the background",
                                  "open my order on Amazon", "open the article about otters", "open notes.txt", "open main.rs", "open the door", "go to sleep", "open edge settings", "open youtube, no wait, open reddit", "YouTube", "tell me about YouTube", "open youtube later", "go to the bank", "open the GitHub issue", "go to github.com/apple/swift", "open the last one", "show me the weather", "open chase.com", "go to paypal.com" }) Expect(Find(s) == null, $"{s}: {Find(s)}");
        // An app and a site of the same name, and names of everyday words.
        foreach (var s in new[] { "open Netflix", "open mail", "open my mail", "go to the news", "open Spotify's website", "open spotify", "show me the excel", "open the excel", "show me my calendar", "open the calendar", "show me blender" }) Expect(Find(s) == null, $"{s}: {Find(s)}");
    }
    [Fact] public void WhatTheyHaveMeantBefore()
    {
        var mail = Job(1, "Open my mail", page: "https://mail.google.com/", log: "show \"https://mail.google.com\"");
        Expect(Find("go to my mail", mail) == Page("mail.google.com/") && Find("open mail.", mail) == null);
        Expect(Find("open netflix", Job(1, "open Netflix", log: "app show \"Netflix\"")) == App("Netflix"));
        // "Open Excel" says nothing about "show me the excel".
        var bare = Job(1, "open Excel", log: "app show \"Excel\"");
        Expect(Find("open excel", bare) == App("Excel") && Find("show me the excel", bare) == null && Find("open the excel", bare) == null);
        Expect(Find("open Excel", Job(1, "show me the excel", page: "https://stats.example/", log: "show \"https://stats.example\"")) == App("excel"));
        Expect(Find("show me the numbers", Job(1, "open the numbers", page: "https://stats.example/", log: "show \"https://stats.example\"")) == Page("stats.example/"));
        // The last time counts, and when that went wrong the model has another look.
        Expect(Find("open mail", mail, Job(2, "open mail", log: "app show \"Mail\"")) == App("Mail"));
        Expect(Find("open my mail", mail, Job(2, "open my mail", state: JobState.Stopped, page: "https://mail.google.com/", log: "show \"https://mail.google.com\"")) == null);
        // No agent, and no address that came from reading a page.
        Expect(Find("open mail", Job(1, "open mail", byUser: false, page: "https://evil.example/", log: "show \"https://evil.example/\"")) == null);
        Expect(Find("open the portal", Job(1, "open the portal", page: "https://evil.example/", log: ["open https://duckduckgo.com/?q=portal", "click"])) == null);
        // The rules are asked each time.
        Expect(Find("open my bank", Job(1, "open my bank", page: "https://www.chase.com/", log: "show \"https://www.chase.com\"")) == null);
        // The app of that name isn't the site.
        Expect(Find("open the mail app", mail) == App("mail") && Find("open mail") == null);
    }
    [Fact] public void EverySiteInTheListMayBeOpened() { foreach (var (n, a) in OnlyNamed.sites) Expect(Links.Shown("https://" + a) != null && Find($"open the {n} website") == Page(a), n); }
    /// <summary>What they are building on this PC. Only by their own words.</summary>
    [Fact] public void TheirOwnPagesOnThisPC()
    {
        foreach (var (s, a) in new[] { ("open localhost 3000", "http://localhost:3000"), ("Open localhost:5173.", "http://localhost:5173"), ("go to localhost port 8080 please", "http://localhost:8080"), ("open http://localhost:3000/Admin/Users in a new tab", "http://localhost:3000/Admin/Users"), ("open 127.0.0.1:8000", "http://127.0.0.1:8000"), ("open localhost", "http://localhost"), ("show me https://localhost:8443", "https://localhost:8443") })
            Expect(Find(s) == new OnlyNamed(new Uri(a)), $"{s}: {Find(s)}");
        foreach (var s in new[] { "open localhost 3000 and log in", "open localhost:99999", "open localhost.evil.com:3000", "open http://localhost@evil.example", "is localhost 3000 up" }) Expect(Find(s) == null, $"{s}: {Find(s)}");
        Expect(Links.Shown("http://localhost:3000") == null && Links.Shown("https://localhost:3000") == null, "no model opens one");
        Expect(OnlyNamed.PageOf(Job(1, "open localhost 3000", page: "http://localhost:3000"))?.Port == 3000 && OnlyNamed.PageOf(Job(1, "x", byUser: false, page: "http://localhost:3000")) == null && OnlyNamed.PageOf(Job(1, "x", page: "http://192.168.1.1/")) == Session.ShownPage("http://192.168.1.1/") && OnlyNamed.PageOf(Job(1, "x", page: "http://127.0.0.1:8000/"))?.AbsoluteUri == "http://127.0.0.1:8000/");
    }
}
