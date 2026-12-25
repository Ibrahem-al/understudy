---
name: understudy-setup
description: Install, update, check, repair or remove Understudy (the app that does spoken and typed tasks on the screen and gives agents a line for screen work) on a Mac or a Windows PC, and connect Claude Code, Codex, Gemini CLI, Cursor and other agents to it. Use when the user says "set up Understudy", "install this repo", "update Understudy", "Understudy doesn't start", "connect my agents to Understudy" or "remove Understudy".
---

# Set up Understudy

Work from a clone of https://github.com/Ibrahem-al/understudy that will stay where it is, for example `~/understudy`. If there is one already, use it.

| | Mac | Windows (PowerShell) |
|---|---|---|
| What is missing (changes nothing) | `mac/setup.sh check` | `windows\setup.ps1 -Check` |
| Build and install | `mac/setup.sh` | `windows\setup.ps1` |
| Without talking (no speech models) | `mac/setup.sh --no-voice` | `windows\setup.ps1 -NoVoice` |
| Connect the agents | `mac/setup.sh agents` | `windows\setup.ps1 -Agents` |
| Update | `git pull`, then build and install again | the same |
| Remove | `mac/setup.sh uninstall` | `windows\setup.ps1 -Uninstall` |

1. Run the check. Tell the user briefly what will be installed and what they will have to do themselves.
2. Run the setup. The first build takes minutes, so give the command a long time limit or run it in the background and read its output.
3. Connect the agents. A running agent only sees the new tools after a restart; say so.
4. Run the check again. Report what works, what doesn't, and what is left for the user.

## The user's part

Never do these for them, never ask for the values in the chat, and never read the key back:

- **The Anthropic API key.** It goes into the field in the app: open Understudy, then Settings. They make one at https://platform.claude.com. Without it, only opening sites and apps by name works.
- **Permissions.** The system asks for them, and the user presses Allow. On a Mac: "Device Control and Data Access" (called Accessibility before macOS 27) for apps, the microphone and speech for talking, and control of Safari for tasks in their browser. `check` says which are still missing.
- **Signing in** to sites, in the window that Understudy shows for it.

## When it doesn't work

Read the output, then "When something goes wrong" in `docs/SETUP.md`. Don't get around a check, don't change the system's permission database, and don't use another certificate than the one the setup makes or the user's own. If it can't be solved, offer to write an issue. Leave out names, paths with the user's name, keys and what their tasks were about.
