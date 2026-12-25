# Understudy for Windows 11

Press **Ctrl+Alt+Space**, type what you want, press Enter. It happens at once, in your own browser or app. Your agents can put screen work in the same line, with the same tools as on the Mac. There is no talking yet.

**Early, and only tried on machines at GitHub so far**, not on somebody's own PC, and with a stand-in for Claude. [What works, and how that was seen](#what-works-and-how-that-was-seen) says exactly what.

## Set it up

It needs Windows 11 on an Intel, AMD or ARM processor, about 4 GB of free space while it is built, and no administrator. Take a normal PowerShell window, not one that runs as administrator: the setup stops in such a one, and agents that run as administrator can't talk to Understudy. In the folder of this repo:

```powershell
powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Check     # what is missing; changes nothing
powershell -ExecutionPolicy Bypass -File windows\setup.ps1            # builds, installs and starts it; the same again updates it
powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Agents    # connects Claude Code, Codex, Gemini CLI, Antigravity, Cursor, VS Code, Windsurf, Devin Desktop, OpenCode
powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Uninstall # removes it, and asks before it deletes anything of yours
```

Windows doesn't run scripts from a folder without being asked. The words before the script's name ask, for this one time only; nothing stays changed. If .NET 10 is missing, the script says so and gets it from Microsoft into `windows\.dotnet`. That doesn't work in a folder with `[` or `]` in its name; it tells you then what to do.

Then two things are yours: open Understudy from the Start menu and paste your Anthropic API key, and sign in, in your own browser, where tasks are to use your accounts. Without a key it still opens sites and apps by name, closes tabs and sets the volume.

It doesn't start when you sign in to Windows, unless you switch that on in Settings.

## What it does

- **At once and without a model:** open a site or an app by its name, a page of your own ("open localhost 3000"), close this tab, pause and play, volume, mute, "later", "in the background". "Stop" ends everything that is going on, or only the task that you have chosen in the box.
- **Your tasks** in Edge, Chrome or Firefox, whichever is your default browser, each in a window of its own, and in your apps. It reads them as a screen reader does, through UI Automation, and presses their buttons the same way, mostly without moving the cursor. Nothing is added to your browser.
- **Out of sight:** web pages in a WebView2 of its own, never on your screen, signed in nowhere.
- **Agents:** `understudy mcp` is the MCP server, and `understudy help` lists the same as commands. In a turn that you allowed, an agent can use an app on your screen.
- **After a crash** nothing goes on by itself. One card says what was cut off, with a button to go on.
- **The pill** shows questions and results, up in the middle, and never takes the keyboard. Click its x or anywhere else to close it.
- **Keyboard and screen readers:** everything in the box and the window works with the keys. F6 in the box goes to the question in the pill. Questions are also in the window under Tasks.
- **Ctrl+Alt+Esc** takes your screen back while an agent has it. So does moving the mouse.

## What it can't do

Compared with the Mac:

- Talking.
- Logins for hidden pages. A step that needs one is yours, or happens in your own browser.
- Apps out of sight. Agents use an app only in a turn on your screen.
- Other browsers than Edge, Chrome and Firefox. With another default browser, tasks use Edge.
- What is in the browser's own menus: printing, saving a page as a PDF, bookmarks, zoom, full screen, a closed tab back.
- Reading the best results of a search out of sight, all at once. Each page is opened in front of you instead, which is slower.

And on Windows as such:

- Windows that run as administrator, the questions Windows asks on a dark screen, and the lock screen. No other program may use those, and Understudy doesn't try. You do that part.
- Programs that tell screen readers nothing, such as most games. It then has only pictures of the window and the cursor to go by, and is much worse at it.
- Firefox doesn't say what a list on a page offers. Claude then has to say that a wrong choice would be harmless; Understudy chooses by name and looks whether it worked.
- Some apps only answer to a real click, not to what screen readers use. A press then does nothing, and the next look shows that. In front of you it can then click with the cursor instead.
- Edge and Chrome don't say which button belongs to a field. So Return on a page is judged by the strictest button near the field—asking when one needs a yes, or when one like "Reply" or "Invite" can send what was entered—and a click on the right button asks less. It can still miss a button far away from the field, a button outside of its form when the form has another button of its own, or a button such as "Invite", "Reply", "Share", "Register" or "Comment" standing outside of its form in a dialog—and Return can then send without a question. So have an eye on the screen when a task orders, posts or sends something.
- Tasks leave private windows alone: they aren't read, and nothing is done in them. What you say yourself about tabs counts for them too: "close this tab", "close the other tabs", "next tab", "close all tabs" and "close all tabs except …".

## What keeps you safe, and what doesn't

The rules are the ones in [docs/SAFETY.md](../docs/SAFETY.md), in [core](core) (`Rules.cs`, `Meant.cs`, `Words.cs`, `Session.cs`), and the Mac app's tests for them run here too. This part is special to Windows:

**An answer counts only from your own hand.** Any program may send clicks and keys on Windows. So for every "Allow" and for Enter in the box, Windows has to say that this very message came from a device (`GetCurrentInputMessageSource`). For the mouse and the keyboard there is a second check: a hook must just have seen that press without the mark of a program on it. Fingers and pens don't come by that hook, and it needs a moment until it listens; then the first check is the only one. A finger that a program makes up is refused by it; with a made-up pen nobody has tried. The button also offers nothing to press to other programs, waits a moment before it works, and waits again when it has moved or when its window has come to the front. What this can't tell apart from you: a driver, a device that pretends to be a keyboard, and somebody who uses this PC over a remote connection. What it wrongly keeps out: the on-screen keyboard, and keys or clicks remade by AutoHotkey, PowerToys and the like. Then answer with the real mouse or keyboard.

**The connection for agents** is a named pipe that only your own user account can open, not over the network and not from a sandbox. Each side looks which program is at the other end. A program that already runs as you can still start `understudy.exe` itself, and Windows offers nothing against that. So nothing that comes in there can say yes, answer a question or change a setting.

**Your API key** is only in the Windows Credential Manager ("Understudy: Anthropic API key"). It is in no file, log, command line or environment variable. Programs that run as you can read it there; that is how Windows does it.

**What is kept** is in `%LOCALAPPDATA%\Understudy`: settings, the last 200 tasks with their results, what was spent, the data of hidden pages, and `log.txt` with errors: the time, the kind of error and the place in the program, never words of yours or of a page.

## What works, and how that was seen

Every push runs on two fresh machines at GitHub: Windows Server 2025 on an x64 processor, and Windows 11 on ARM.

| | How it was tried |
|---|---|
| The line, the rules, your words, limits, tools for agents | 299 tests, on macOS too |
| Reading and using apps | a practice app of our own, with the cursor and without |
| Clicks by a place in a picture | a window 1,800 pixels wide on a display of 1920 x 1080, with everything drawn at 100 % and at 150 %, and with an app that knows nothing of that and is made larger by Windows |
| Edge, Chrome and Firefox | a practice site on the same machine: read, type, press, scroll, follow links, files to save, questions of a page, private windows |
| Hidden pages | the same site in WebView2: never on the screen, never in front |
| "Allow" only from a hand | clicks, keys, messages and a finger that a program sends (the finger only on x64), and buttons pressed through UI Automation. All refused |
| The box, the pill and the window | the real app: opened with its keys, a task typed and done in the browser, an agent's session. Pictures in light and dark |
| `setup.ps1` | from a fresh copy in a folder with spaces, an apostrophe, brackets and other letters in its name; with Windows PowerShell 5.1 and with PowerShell 7, with and without .NET on the machine: check, install, connect made-up agents, update while an agent is connected, remove. Nothing is left, except the old command in the folder for temporary files as long as an agent that is open still uses it: the setup says so, and takes it away the next time |

Not tried yet, so don't rely on it:

- With the real Claude, a real key and real sites. The loop runs against a stand-in for the API.
- In a window that runs as administrator while your other programs don't. The machines at GitHub know only one kind of rights.
- By a person: a real press on "Allow" (a test can only show that others are refused), Narrator, a real finger or pen.
- Several displays, also with different scales, the see-through materials and round corners (Windows leaves both out on virtual machines).
- With real settings of real agents, and with sound that is really playing.
- Browsers in other languages than English, and other keyboard layouts.

## Work on it

C# on .NET 10. `dotnet build windows` and `dotnet test windows` work everywhere, on a Mac too, but the tests that use windows only run on Windows, and only with `UNDERSTUDY_SCREEN_TESTS=1`, because they take over the mouse, the keyboard and the browsers.

| | |
|---|---|
| [core](core) | everything that isn't Windows: the line, the rules, your words, the loop with Claude, the tools, what the window says. Ported from `mac/app/Sources/AgentCore` with its tests |
| [desk](desk) | Windows: UI Automation, input, browsers, hidden pages, the pipe, the key |
| [app](app) | what you see: `UnderstudyApp.exe` |
| [command](command) | `understudy.exe`: the command, and the MCP server. Two programs, because on Windows a program is either for a console or for windows |
| [practice](practice), [look](look) | an app to practise with, and a tool that writes down what UI Automation says about a window |

A copy that leaves the installed one alone: set `UNDERSTUDY_HOME` to an empty folder before you start it. It has its own settings, pipe and list, and no key.

Packages: [CsWin32](https://github.com/microsoft/CsWin32) (MIT, only for building), [WebView2](https://www.nuget.org/packages/Microsoft.Web.WebView2) (BSD-3-Clause) and [PdfPig](https://github.com/UglyToad/PdfPig) (Apache-2.0), and [xunit](https://xunit.net) (Apache-2.0) for the tests. See [docs/THIRD_PARTY.md](../docs/THIRD_PARTY.md).
