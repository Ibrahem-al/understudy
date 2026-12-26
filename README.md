# Understudy

**Say or type what you want done, and it happens on your computer. Your coding agents use the same app when their work needs a screen.**

Press a key and say "play the newest NASA video", "close all my tabs" or "look up what the museum costs and when it opens". Understudy does it in your own browser and apps, in front of you, or out of sight if you ask for that. Claude Code, Codex and other agents can put work in the same line, for the few things they can't do in the background. They reach you through a small pill at the top of the screen only when they need you: a login, a risky step, or your real cursor.

> **Status: early.** It changes daily. The whole setup is tested on clean Macs and Windows PCs at GitHub, but few people have gone through it yet. **The Windows version is brand new:** it can't talk yet, and so far it has only run on those test machines, with a stand-in for Claude. [windows/README.md](windows/README.md) says what works there. If something goes wrong, please open an issue with what it printed.
>
> | | Mac (Apple silicon; macOS 26, for talking 27) | Windows 11 |
> |---|---|---|
> | Setup for anybody | works | works |
> | Tasks you type | works | new, in Edge, Chrome, Firefox and your apps |
> | Talking with it | works | planned |
> | Agents' work in line (MCP) | works | new; web pages out of sight, apps only in a turn on your screen |
> | Mac apps out of sight (Backstage) | not in this repo yet | does not apply |

## Set it up: give this repo to your agent

Paste this into Claude Code, Codex, Gemini CLI, Cursor or any other agent that can run commands on your computer:

```text
Set up Understudy on this computer from https://github.com/Ibrahem-al/understudy
Read AGENTS.md in the repo first and follow its setup part.
```

It checks what is missing, builds the app on your computer, installs it, and connects your agents to it. You do three things yourself, because no agent should: paste your Anthropic API key into the app, allow the permissions the system asks for, and sign in where you want tasks to use your accounts.

By hand it is one command, see [docs/SETUP.md](docs/SETUP.md). For the skills alone in Claude Code: `/plugin install understudy --marketplace Ibrahem-al/understudy`

## What it does

- **Your tasks, at once.** Opening a site or an app by name takes no model at all. Everything else is done by Claude Sonnet 5.6, or by Claude Haiku 5.5 when Sonnet is busy or declines. On Windows Haiku goes first, and Sonnet helps when it is stuck.
- **Talking.** Hearing and speaking run on your computer. It can tell several people apart, you can cut in while it talks, and one sentence can hold several tasks.
- **In front of you or out of sight.** "Do that in the background" keeps a task out of your way. "Later" puts it at the end of the line.
- **A line for agents.** Agents do their work with their own tools. When something needs a window, a hidden browser page or your cursor, they queue it, wait for their turn, and do it themselves.
- **You stay in charge.** Before it sends, pays, deletes, installs or agrees to something, it asks. Banks, password managers and security settings are off limits. A web page can't give it orders. See [docs/SAFETY.md](docs/SAFETY.md).

## What it costs and what leaves your computer

The app is free. Tasks use your own Anthropic API key; most cost a cent or two, on Windows less than one. There is a limit per day and per month, and you can change it.

Your voice never leaves your computer. What a task needs to know does go to Anthropic: your words, and the text of the pages and windows it works in. There is no server of ours, no account and no statistics. See [docs/PRIVACY.md](docs/PRIVACY.md).

## What is where

| | |
|---|---|
| [AGENTS.md](AGENTS.md) | what an agent needs to set this up, use it or work on it |
| [skills/](skills/) | the same as skills for Claude Code and others |
| [mac/app](mac/app) | the Mac app: tasks, safety rules, the pill, the window, the command and the MCP server |
| [mac/voice](mac/voice) | the voice that runs inside it |
| [docs/](docs/) | setup, how it works, safety, privacy |

## Help build it

Windows, other languages and sites that don't work yet are where help is needed most. Start with [CONTRIBUTING.md](CONTRIBUTING.md). Found a way around one of the safety rules? Please report it as described in [SECURITY.md](SECURITY.md) and not in a public issue.

Apache-2.0. Not made by, and not connected to, Anthropic, Apple or Microsoft.
