# Understudy for Windows: where it stands

Everything of version 1 is there, but no person has used it yet. This file says what there is and how it was tried; [README.md](README.md) says what that means for you.

## 1. Core, with the rules and their tests

There: the line of tasks, the rules, what the user's words mean, names of sites and apps, the loop with Claude, spending limits, the pipe's protocol, the command, the MCP server, and how a window or a page is turned into
text with numbered controls. No Windows in it, so its tests run on every system.

Tried: 301 tests, on macOS and in GitHub Actions on Windows (x64 and ARM). Most are the Mac app's own tests with Windows's words, keys and programs in them. A browser and an app made of a few named things take the place of real ones.

Not taken over from the Mac's tests:

- What belongs to macOS or Safari: the page's own scripts, permission switches, Backstage, Studio's own copy, the helper's socket.
- Logins and accounts for hidden pages. That part doesn't exist on Windows yet: such a step is the user's.
- Voice, and beginning to think before a spoken sentence is over.
- Safari's menus, and the pages of search results that are read out of sight.

Some things are stricter than on the Mac, partly because Windows says less:

- A key without a number goes only to what had the keyboard when it was judged. When a page doesn't say what has it, nothing is pressed. When an app doesn't say what has it, Return, space, typing, Page Up/Down, Home, End, the F keys and Alt+letter are refused there too; only Escape, Tab, arrows and Ctrl shortcuts without Return, Delete, cut or paste go out.
- A tab that comes up right after a step counts as the step's only when it leads where the link leads, or when the user has pressed nothing themselves.
- What is set counts as pressed when it is a button that stays down, and in a list the entry that is chosen counts, by its whole name. Letters and arrows sent to a list by its number need somebody who says that they are harmless.
- Right before a step, what it is about and what Return would press there are compared once more with what was judged.
- A button that is still disabled counts for Return when the step itself fills in the field.

## 2. Reading and using windows

There: UI Automation for apps and for pages in Edge, Chrome and Firefox, real input for what has no other way, programs by their names in the Start menu, volume and playing, and hidden pages in a WebView2 of their own.

Tried in GitHub Actions, on Windows Server 2025 (x64) and Windows 11 (ARM), with real windows: a practice app (WPF), a practice site on the same machine, and the Notepad and the File Explorer of Windows itself. `look` writes down what UI Automation says about a window; that is
where the names of the browsers' own buttons and pages come from.

What Windows made different from the Mac:

- Windows refuses to let a program in the background bring a window to the front. Understudy may once it has sent a piece of input itself, so it sends one that does nothing.
- In Edge and Chrome, rich text fields take a value without telling the page. They are typed into.
- Chrome sometimes shows screen readers no button to go back and none to load the page again, though nothing else has changed. Then going back is done with Alt+Left, and a tab without a page counts as loading.
- On a slow machine Firefox, just started, shows screen readers what has changed only many seconds later.
- Firefox calls everything pressable that lies in something pressable, and doesn't say what a list offers, open or closed. The model has to vouch for a choice there.
- Edge and Chrome tell screen readers nothing of a form without a name, and none of the three says much of a plain box. So on a page the strictest button near the field counts for Return (including ones that may send, such as "Reply" or "Invite"), and a password near it makes Return a way to sign in.
- The text of the Notepad of Windows 11 asks only later which character came, and gets the last one for all of them. There, small letters are typed with their keys, and capitals and other characters one after the other. Return and shortcuts would overtake them, so they wait until the text has come.
- In the Notepad and the File Explorer of Windows 11, several empty panes say that they have the keyboard. Windows is asked which one really has it, and only that one counts.
- Windows doesn't say which button Return presses in a window. So any button around the field that needs a yes counts, and the question says that Return may press it. That asks more often than on the Mac, for example when "Delete" stands beside "Add".
- A window's place has an edge that one doesn't see. Places are counted from the edge that one does see, as in the picture.
- The model gets pictures that are at most 1280 pixels wide. The places it names are turned back into places in the window before anything is judged or clicked.
- An app that knows nothing of large displays draws itself small, and Windows makes that larger for the eye. Its picture is made larger in the same way.

## 3. The pipe, the command, the tools for agents

There: `understudy.exe` (the command, and `understudy mcp`), and the named pipe between it and the app.

Tried with the programs themselves: a line of tasks through the command, a whole session of an agent with a hidden page, and one with the user's screen: asked, allowed, used, taken back with Ctrl+Alt+Esc.

## 4. The box, the pill, the window

There: `UnderstudyApp.exe`, with the sign beside the clock.

Tried: each of them alone in light and dark, with pictures that were looked at; the whole way from Ctrl+Alt+Space to the page in front, with a stand-in for Claude; and that clicks, keys, messages and presses through UI Automation
that a program sends never say yes.

## 5. setup.ps1

Tried from a fresh copy in a folder with an awkward name: Windows PowerShell 5.1 on x64 and ARM, and PowerShell 7 without a .NET SDK on the machine. Check, install, connect made-up agents, a session, no update while a task is going
on, update while an agent stays connected, take the agents out again, remove. Nothing is left, and the agents' settings are as they were, to the letter.

## What is missing

Compared with the Mac: talking, logins for hidden pages, apps out of sight, other browsers, the browser's own menus, and reading search results out of sight. What nobody has tried yet is in [README.md](README.md#what-works-and-how-that-was-seen).
