# Understudy for Windows: where it stands

Not ready to use yet. This file says what is there and how it was tried.

## 1. Core, with the rules and their tests

There: the line of tasks, the rules, what the user's words mean, names of sites and apps, the loop with Claude, spending limits, the pipe's protocol, the command, the MCP server, and how a window or a page is turned into
text with numbered controls. No Windows in it, so its tests run on every system.

Tried: 227 tests, on macOS and in GitHub Actions on Windows (x64 and ARM). Most are the Mac app's own tests with Windows's words, keys and programs in them. A browser and an app made of a few named things take the place of real ones.

Not taken over from the Mac's tests:

- What belongs to macOS or Safari: the page's own scripts, permission switches, Backstage, Studio's own copy, the helper's socket.
- Logins and accounts for hidden pages. That part doesn't exist on Windows yet: such a step is the user's.
- Voice.

Two things are stricter than on the Mac, because Windows says less: a key without a number goes only to what had the keyboard when it was judged, and a tab that comes up right after a step counts as the step's only when it
leads where the link leads, or when the user has pressed nothing themselves.
