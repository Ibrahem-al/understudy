# How it works

This describes the Mac app. The Windows version follows the same parts, words and rules; what is different or missing there is in [windows/README.md](../windows/README.md).

```mermaid
flowchart TD
    You[You: type or talk] --> Words{Can it be done<br/>without a model?}
    Words -- "open, close, pause, volume" --> Now[Done at once]
    Words -- no --> Claude[Claude Sonnet 5.6<br/>Haiku when it is busy<br/>or declines]
    Agents[Claude Code, Codex, …] -- queue_task --> Desk[The line]
    Claude --> Rules
    Desk -- their turn --> Rules
    Rules{Rules: allowed,<br/>ask, or never} -- ask --> Pill[The pill asks you]
    Pill -- yes --> Do
    Rules -- allowed --> Do[Your browser and apps in front of you,<br/>or a window out of sight]
```

## Tasks of yours

They begin at once and in front of you: in a new tab of your own Safari, or in the app you named. "In the background" or "don't open it" keeps a task out of sight, also while it already runs. "Later" and "add it to the queue" put it off. While you use the mouse or keyboard in the same place, the task waits.

## Work of agents

An agent does its work with its own tools. For what would need a screen it calls `queue_task`, waits for its turn, works with `open`, `act` and `look`, and calls `finish_task`. The app's own models never work on an agent's task. A turn in which nothing happens ends after three minutes when others wait, otherwise after ten.

| Tool | What for |
|---|---|
| `queue_task`, `task_status`, `finish_task`, `stop_task` | the place in the line |
| `open`, `act`, `look`, `close` | a page or an app out of sight, as text with a number for every control |
| `ask_user` | your yes before a risky step |
| `get_user` | something only you can do, such as signing in |
| `use_screen`, `screen_status`, `release_screen` | a turn at your real screen and cursor, only after your yes |

The command `understudy` does the same (`understudy help`), and `understudy mcp` is the MCP server.

## The parts (mac/app/Sources)

| | |
|---|---|
| `Desk` | the line: what runs, waits, is paused or put off |
| `Words`, `Meant`, `Media` | what your own words settle without a model: what to do at once, where a task may go, what it may tell |
| `Agent`, `Claude` | the loop with the model, its tools, prices and limits |
| `Session` | checks every single step, for our own model and for agents alike |
| `Rules`, `Languages` | what is never done, and what asks first; risky words in about 30 languages |
| `SafariSurface`, `AppSurface`, `WebSurface` | your Safari, Mac apps, and a hidden browser. Each turns what it sees into short text with numbered controls and reports only what changed |
| `Accounts`, `Vault`, `SignInPage` | logins for hidden pages: once per site, by yourself, kept encrypted |
| `Watch`, `Hand` | notices your own mouse and keys; uses the real cursor during a turn |
| `Commands`, `Wire` | the connection for agents, over a socket only you can open |
| `Voice`, `Helper` | the connection to the voice, see [VOICE.md](../mac/app/VOICE.md) |
| `Notch`, `Pill`, `CommandBox`, `Window` (Understudy) | what you see |

Text instead of pictures is why it is fast and cheap: a picture is only taken when the text isn't enough.

## The voice (mac/voice)

A program inside the app with one end of an unnamed pair of sockets, so no other program can take its place. It hears with NVIDIA's Parakeet and reads every finished sentence once more with Cohere Transcribe 2.0, which hears names better but is too slow for following along. It tells people apart with Nemotron diarization, pulls voices apart that talk at once with PS4, and speaks with Phonon, all on the Mac. What you say becomes a task in your own words. The microphone goes on only for a real press of the key or a real click. It keeps listening so that you can add something: about 30 seconds after the last word, 90 when a question is open, and up to 5 minutes while a task runs. The key makes it stop talking and listen, and pressed while it listens it ends the call. Claude Sonnet talks and hands over the tasks; small talk stays with Apple's own model on the Mac.

## Settings

In the window, and in `~/Library/Application Support/Understudy/settings.json`. Spending stops at $10 a day and $150 a month unless you change `dayLimit` and `monthLimit`.

## Mac apps out of sight

Needs Backstage, a program of its own that keeps an app's windows off your screen. It isn't in this repo yet. Without it, agents can use hidden web pages and, after your yes, your real screen.
