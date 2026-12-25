---
name: understudy-develop
description: Change, test, build or review Understudy's own source code on Mac or Windows. Use when working in the understudy repo on tasks, the pill, the voice, the safety rules, the setup or the Windows version.
---

# Work on Understudy

Read `docs/HOW_IT_WORKS.md` for the parts and `docs/SAFETY.md` for what must stay true.

| | Mac | Windows |
|---|---|---|
| Unit tests | `swift test --package-path mac/app` and `swift test --package-path mac/voice` | `dotnet test windows` (the ones with real windows are skipped) |
| Build without installing | `mac/setup.sh build` | `powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Build` |

- Run a test copy with a folder of its own (`UNDERSTUDY_HOME=/tmp/us-test`), never with the user's data.
- Tests don't open the real microphone, the real browser or windows on the user's screen. There are stand-ins for each. The exception is Windows with `UNDERSTUDY_SCREEN_TESTS=1`: those tests take over the mouse, the keyboard and the browsers, so they are for a machine nobody is using, such as GitHub's.
- Both systems share the tool names, their parameters and the safety rules. When you change one of them, change `docs/HOW_IT_WORKS.md` and say in the pull request what the other system needs.
- A change to what guards the user needs a test that fails without it.
- Nothing from anybody's own use goes into the repo: no real sentences, names, addresses, results or recordings. Run `scripts/check-personal.sh` before you commit.
- Say what you measured and what you only expect. Don't write "faster" without a number.
