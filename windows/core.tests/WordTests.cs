namespace Understudy.Tests;

public class WordTests : Checks
{
    static string Shown(string s) => string.Join(", ", Words.Closings(s));
    /// <summary>A request that is taken back halfway.</summary>
    const string telorix = "find me a table at telorix in the background and show it once it's booked, actually nvm just open up the page where telorix takes bookings";
    [Fact] public void WhatTheUserSaysAboutIt()
    {
        foreach (var s in new[] { "Find me a video about cats in the background", "do that in background please", "Go to Gmail but don't open it", "don’t open it", "dont show me the page", "look it up without opening it", "no need to open it", "Do not open the page", "run it on the background", "you don't have to open it", "I don't want you to open it", "you shouldn't open it", "don't just open it", "I'd rather you didn't open it", "I'll open it myself", "no, not open it, just tell me", "dont you open that", "can you not open it", "don't actually open it", "find me the video about cats, I don't need to see it", "find me the video but I don't want to watch it now", "don't open it, not in the background either", "never mind, just give me the link", "just tell me the title instead", "don't take me there" }) { Expect(Words.Background(s) == true, $"{s}"); }
        foreach (var s in new[] { "open it", "actually open it for me", "ok show me that", "bring it up", "not in the background", "no not in the background open it", "no, open it", "take me there" }) { Expect(Words.Background(s) == false, $"{s}"); }
        foreach (var s in new[] { "find me the last video by ada the cook", "Go to my Gmail", "open youtube.com", "Open one more tab in Safari", "show me that in euros", "is it open that day", "I can't find it, open youtube", "I don't know the address. Open the library's page", "in pounds please", "click the second link and open it to check the weight", "what year did the metro open in Lisbon?" }) { Expect(Words.Background(s) == null, $"{s}"); }
        foreach (var s in new[] { "open it", "Okay, open it.", "bring it up", "now show me the page please" }) { Expect(Words.IsOpenIt(s), $"{s}"); }
        foreach (var s in new[] { "open item 5", "open it in Notes and add a line", "open youtube.com", "show me cats" }) { Expect(!Words.IsOpenIt(s), $"{s}"); }
    }
    [Fact] public void WhatIsSaidLastWins()
    {
        Expect(Words.Instead(telorix)?.Now == "open up the page where telorix takes bookings" && Words.Background(telorix) == false && Words.Later(telorix) == null);
        foreach (var s in new[] { "find me a flight in the background, actually just open google flights", "look it up in the background. No wait, show me", "in the background, find a recipe, nvm open youtube", "check my mail in the background actually never mind open it" }) { Expect(Words.Background(s) == false, $"{s}"); }
        foreach (var s in new[] { "open youtube, actually no wait do it in the background", "open github, never mind, find the repo in the background", "find me a flight in the background, actually make it two people", "in the background, look up the weather, no wait make it for Rome", "find it in the background, never mind the cookie notice", "don't actually open it", "I don't want you to actually open it" }) { Expect(Words.Background(s) == true, $"{s}"); }
        foreach (var s in new[] { "find me a flight later, actually do it now", "later, find a hotel in Lisbon, nvm just open youtube", "add it to the queue, no wait, open it now" }) { Expect(Words.Later(s) == null, $"{s} {(Words.Later(s) ?? "-")}"); }
        foreach (var (s, g) in new[] { ("open youtube, no wait, do it later", "Open youtube"), ("open youtube, never mind, open github later", "Open github") }) { Expect(Words.Later(s) == g, $"{s} {(Words.Later(s) ?? "-")}"); }
        foreach (var s in new[] { "open what it actually costs", "find out who actually won", "never mind", "open github" }) { Expect(Words.Instead(s) == null, $"{s}"); }
    }
    // Only then a task may end with the page and nobody looks at it.
    [Fact] public void NothingMoreThanOpening()
    {
        foreach (var s in new[] { "go to youtube", "open up my calendar", "Go to GitHub (github.com) in the web browser", "open youtube.com", "search youtube for otters", "please open my github notifications", "take me to amazon", "open youtube, actually nvm just go to github" }) { Expect(Words.IsOnlyOpening(s), $"{s}"); }
        foreach (var s in new[] { telorix, "go to telorix and sign in for me", "go to Delorix support and ask somebody there about a refund", "go to schoolweb and log in", "open schoolweb and sign me in", "go to github, sign in", "go to youtube then play lofi", "open the telorix chat", "go to amazon and add batteries to my cart", "open Sam's newest video", "go to netflix so I can log in", "search youtube for otters and play the first one", "open youtube and github", "what is on schoolweb", "log me in to schoolweb", "open the library page where I can see my loans" }) { Expect(!Words.IsOnlyOpening(s), $"{s}"); }
    }
    [Fact] public void WhatPlainlyAsksToSee()
    {
        foreach (var s in new[] { "find me the last video by ada the cook", "On books.toscrape.com, show me the book \"A Light in the Attic\"", "play despacito", "open my github notifications", "Go to GitHub (github.com) in the web browser", "Open YouTube and play a song by Adele", "find a video about cats" }) { Expect(Words.WantsToSee(s), $"{s}"); }
        foreach (var s in new[] { "Look up on Wikipedia in which year the metro opened in Lisbon", "Go to books.toscrape.com and tell me the first price", "find me a video about cats, in the background", "is the library open today?", "How much is the first book on books.toscrape.com", "find ada's latest youtube video but don't open it", "Go to example.com and check the price", "Find out if I need a visa to go to Japan", "find the cheapest train to go to Malmö", "Go to example.com and download the PDF", "go to amazon and add batteries to my cart", "Find me a video about otters, just the link", "Open an issue in my repo saying the build is broken" }) { Expect(!Words.WantsToSee(s), $"{s}"); }
    }
    [Fact] public void AListIsNotTheVideo()
    {
        var last = "find me sam's last video"; var all = "show me sam's videos";
        foreach (var s in new[] { "https://www.youtube.com/@sam/videos", "https://www.youtube.com/results?search_query=sam", "https://youtube.com/" }) { Expect(Words.IsOnlyAList(U(s), last) && !Words.IsOnlyAList(U(s), all), $"{s}"); }
        foreach (var s in new[] { "https://www.youtube.com/watch?v=x", "https://www.youtube.com/shorts/x", "https://vimeo.com/x", "https://notyoutube.com/" }) { Expect(!Words.IsOnlyAList(U(s), last), $"{s}"); }
    }

    // Without a question only what was said as plainly as can be. Everything else is asked about.
    [Fact] public void ThePlainestWordsForClosing()
    {
        foreach (var s in new[] { "close this tab", "close it", "Close it, please.", "Close the current tab.", "close the tab I'm on", "would you mind closing this tab", "get rid of this tab", "close this page please", "close this tab for me", "close the tab in front of me", "shut this one", "Can you close this tab?", "Ok, close this tab now.", "close this tab and open YouTube", "find me a flight\nLater the user added: close this tab" }) { Expect(Words.Closings(s) .SequenceEqual([Words.Closing.ThisTab]), $"{s} {Shown(s)}"); }
        foreach (var s in new[] { "close all my tabs", "Close all browser tabs", "close every single tab", "clear all my tabs", "close all of my open tabs in Safari", "please close all my tabs and open YouTube", "close all the tabs I have open on my computer", "don't close anything\nLater the user added: ok close all the tabs", "I want you to close all tabs. Then search for flights to Rome.", "close all my tabs and play some music on youtube", "close all my tabs, go to github.com." }) { Expect(Words.Closings(s) .SequenceEqual([Words.Closing.AllTabs]), $"{s} {Shown(s)}"); }
        foreach (var (s, w, n) in new[] { ("close the github tab", "github", 1), ("close the You Tube ones", "youtube", 3), ("close the tabs about cats", "cats", 2), ("close the tab about cats", "cats", 1), ("close github.com", "github.com", 1), ("close the github tab in Safari", "GitHub", 1), ("close the github and the youtube tab", "youtube", 1), ("close the github and the youtube tab", "github", 1), ("Close all my YouTube tabs", "youtube", 3), ("close github\nLater the user added: also close youtube", "github", 1) }) { Expect(Words.IsNamed(w, Words.Closings(s), tab: true, count: n), $"{s} {Shown(s)}"); }
        foreach (var (s, w) in new[] { ("quit Spotify", "Spotify"), ("please close the spotify app and open mail", "Spotify"), ("close Safari", "Safari"), ("quit Spotify and Discord", "Discord"), ("Could you quit Discord, please?", "Discord") }) { Expect(Words.IsNamed(w, Words.Closings(s), tab: false), $"{s} {Shown(s)}"); }
        // Nothing of this is plain.
        foreach (var s in new[] { "find restaurants close to me", "what is the closing time of the library", "what time does the library close", "find a clear explanation of quicksort on youtube", "stop closing my tabs", "take a close look at this page", "clear the cache of this page", "is this shop close by", "what was the closing price of all my stocks", "why are all my tabs gone", "close all tabs except youtube", "close all tabs. don't close youtube", "close all other tabs", "close all tabs in this window", "clear everything", "close everything", "close all open apps", "close the last tab", "close the old tabs", "close these",
                  "close all my tabs\nLater the user added: no don't close them", "close github\nLater the user added: no, leave it open", "close the github tab, not the youtube one", "quit Spotify but keep Chrome open", "find the github tab and close it", "open issue 42 in Safari, comment fixed and close it", "close this app", "the quit button of this page",
                  "look up how to quit Safari", "find out how to quit Discord", "remind me to quit Spotify", "how to close this tab", "why did you close this tab", "Did you close all my tabs?", "look up how to close all tabs in Safari", "close all tabs, let YouTube stay open", "close all my tabs, I still need the github one", "close all my tabs. No, this one", "Quit Spotify. Actually, no", "Look at my tabs about the trip and then close all those tabs", "close all those tabs", "close all my tabs\nLater the user added: no", "quit Spotify\nLater the user added: wait", "open issue 42 on github\nLater the user added: close it",
                  "close all tabs and open the github one", "close all my tabs and open YouTube, leaving GitHub open", "close all my tabs and open YouTube, GitHub stays open", "close all my tabs and open YouTube, GitHub should remain open", "close all my tabs and open YouTube keeping GitHub", "close all my tabs and open YouTube, excluding GitHub", "Close all my tabs and open YouTube. Nevermind.", "close this tab and open my mail when the upload is done", "quit Handbrake and open Photos after the export finishes", "close all tabs and open YouTube tomorrow morning", "quit Slack and Teams tonight", "Close all my tabs and open YouTube. Spare GitHub.", "Close all my tabs and open YouTube. Ignore GitHub.", "Close all my tabs and open YouTube. Oops.", "Close all my tabs and open YouTube... GitHub too", "Quit Spotify and open YouTube. Nah.", "close all my tabs and open YouTube unlike GitHub", "quit it", "kill that", "close this tab and find me a video - or wait", "close all tabs and search for flights in an hour", "close all my tabs, open a new tab", "close one of my github tabs", "close a github tab", "close the tab I opened yesterday", "close the tab playing music", "close my account on this page", "close all open issues on github", "close all tabs but this", "read it and then close the tab", "close it later", "close this tab when the video is over", "should I close this tab", "I want to know how to close this tab", "you can close this tab if you want", "close Spotify and let YouTube stay", "close this github tab" }) { Expect(Words.Closings(s).Count == 0, $"{s} {Shown(s)}"); }
        // And here only what they did say.
        foreach (var (s, w, tab) in new[] { ("close the github tab in Safari", "Safari", false), ("close the tab about Notes", "Notes", false), ("close the github tab", "the", true), ("close the github tab", "tab", true), ("close the github tab in safari", "in", true), ("close this tab and find me a video on youtube", "youtube", true) }) { Expect(!Words.IsNamed(w, Words.Closings(s), tab: tab), $"{w} in {s}: {Shown(s)}"); }
        foreach (var s in new[] { "close the github tab", "close github", "close the tab about github" }) { Expect(!Words.IsNamed("github", Words.Closings(s), tab: true, count: 2), $"one said, two open: {s}"); }
        foreach (var s in new[] { "close all my youtube tabs", "close this account" }) { Expect(!Words.Closings(s).Contains(Words.Closing.ThisTab) && !Words.Closings(s).Contains(Words.Closing.AllTabs), $"{s} {Shown(s)}"); }
    }
    [Fact] public void SaidAndDoneWithoutAModel()
    {
        var all = new (Words.Quick, string[])[]
        {
            (Words.Quick.Pause, ["Pause", "pause it", "pause the song that is playing in this browser", "please pause the music", "can you pause this video", "pause the video I'm watching", "stop the music", "pause whatever's playing", "hey, pause the song for a second", "pause the music in the background"]),
            (Words.Quick.Play, ["play", "Resume the video", "unpause it", "play the video again", "continue the music"]),
            (Words.Quick.Next, ["skip this song", "next song", "play the next track", "skip"]), (Words.Quick.Previous, ["previous song", "go back to the previous track"]),
            (Words.Quick.CloseAll, ["Close all browser tabs", "close all my tabs", "please close all of the open tabs in Safari", "close every tab", "close all the tabs I have open"]),
            (Words.Quick.CloseTab, ["close this tab", "Close the current tab."]), (Words.Quick.NextTab, ["next tab", "go to the next tab"]), (Words.Quick.PreviousTab, ["switch to the previous tab"]),
        };
        foreach (var (q, some) in all) { foreach (var s in some) { Expect(Words.Quickly(s)?.What == q, $"{s}"); } }
        foreach (var s in new[] { "pause the video and open youtube", "play despacito", "play the song Hello by Adele", "close all tabs except youtube", "close all my YouTube tabs", "continue", "stop", "resume", "start", "next", "skip the introduction", "close the window", "pause the download" }) { Expect(Words.Quickly(s) == null, $"{s}"); }
    }
    [Fact] public void InFrontUnlessTheySayOtherwise()
    {
        foreach (var s in new[] { "I won't start before Monday, find me a flight", "find a movie I haven't watched yet", "don't play the video", "the page won't open, try another one" }) { Expect(Words.Background(s) != true, $"{s}"); }
        foreach (var s in new[] { "no, let me see it, not in the background", "always show it, except when I ask for the background", "do it on my screen instead of in the background", "stop doing that in the background", "Don't open a new tab, use this one" }) { Expect(Words.Background(s) == false, $"{s}"); }
        foreach (var s in new[] { "what is running in the background", "how is the task in the background going", "is that still working in the background" }) { Expect(Words.Background(s) == null, $"{s}"); }
        foreach (var s in new[] { "Find me a flight in the background", "in the background, look up the weather", "keep it running in the background", "leave that working in the background", "look up this word, don't open a new tab", "find me a flight, don't open a new tab", "don't open any page" }) { Expect(Words.Background(s) == true, $"{s}"); }
    }
    [Fact] public void AppsOnlyByName()
    {
        Expect(Named.App("Microsoft Word", "open word please") && Named.App("Notes", "open my notes app") && !Named.App("Microsoft Word", "open microsoft excel") && !Named.App("Terminal", "open notes") && !Named.App("Notes", "open the notesapp site"));
        Expect(Named.App("zoom.us", "mute me in Zoom") && Named.App("Roblox Studio", "press play in roblox studio") && Named.App("ChatGPT", "ask chat gpt"));
        Expect(!Named.App("Messages", "there is an error message, close it") && !Named.App("Font Book", "close the book") && !Named.App("Photo Booth", "open the photo") && !Named.App("QuickTime Player", "pause the player"));
    }

}
