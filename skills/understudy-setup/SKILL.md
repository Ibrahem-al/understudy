---
name: understudy-setup
description: Install, update, check, repair or remove Understudy (the app that does spoken and typed tasks on the screen and gives agents a line for screen work) on a Mac or a Windows PC, and connect Claude Code, Codex, Gemini CLI, Cursor and other agents to it. Use when the user says "set up Understudy", "install this repo", "update Understudy", "Understudy doesn't start", "connect my agents to Understudy" or "remove Understudy".
---

# Set up Understudy

Work from a clone of https://github.com/Ibrahem-al/understudy that will stay where it is, for example `~/understudy`. If there is one already, use it. The Windows version is new and can't talk yet: read `windows/README.md` first and tell the user what is missing there.

| | Mac | Windows (PowerShell) |
|---|---|---|
| What is missing (changes nothing) | `mac/setup.sh check` | `… -Check` |
| Build and install | `mac/setup.sh` | `…` alone |
| Without talking (no speech models) | `mac/setup.sh --no-voice` | there is no talking yet |
| Connect the agents | `mac/setup.sh agents` | `… -Agents` |
| Update | `git pull`, then build and install again | the same |
| Remove | `mac/setup.sh uninstall` | `… -Uninstall` |

On Windows, `…` stands for `powershell -ExecutionPolicy Bypass -File windows\setup.ps1`, in the folder of the clone. Windows doesn't run a script from a folder without being asked; the words before its name ask for this one time only. Not in a window that runs as administrator: the setup stops there, and an agent that runs as administrator can't talk to Understudy.

1. Run the check. If Xcode is missing on a Mac, ask the user whether they want Understudy with or without talking: talking needs Xcode from the App Store, typing only needs the Command Line Tools (`mac/setup.sh --no-voice`). Tell the user briefly what will be installed and what they will have to do themselves, and that without an Apple developer certificate one is made that is only for this Mac (`docs/SETUP.md`, "Ids and certificate").
2. Run the setup. The first build takes several minutes (and downloads about 3.4 GB of speech models with talking; `BETTER_HEARING=no` in `mac/local.env` leaves out 2.35 GB of them, and names are heard less well), so give the command a long time limit or run it in the background and read its output.
3. Connect the agents (`mac/setup.sh agents` or `powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Agents`). It keeps a copy of every settings file it changes and links the skills into `~/.claude/skills` and `~/.agents/skills`. A running agent only sees the new tools after a restart; say so.
4. Run the check again (without talking: `mac/setup.sh check --no-voice`). Report what works, what doesn't, and what is left for the user.

## The user's part

Never do these for them, never ask for the values in the chat, and never read the key back:

- **The Mac's password, Apple's licence and the App Store.** Entering the password for `sudo` (such as `sudo xcode-select -s`), agreeing to Apple's licence, and installing Xcode from the App Store.
- **The Anthropic API key.** It goes into the field in the app: open Understudy, then Settings. They make one at https://platform.claude.com. Without it, only opening sites and apps by name works.
- **Permissions** (Mac). The system asks for them, and the user presses Allow: "Device Control and Data Access" (called Accessibility before macOS 27) for apps, the microphone and speech for talking, and control of Safari for tasks in their browser. `check` says which are still missing.
- **Signing in** to sites, in the window that Understudy shows for it.

## When it doesn't work

Read the output, then "When something goes wrong" in `docs/SETUP.md`. Don't get around a check, don't change the system's permission database, and don't use another certificate than the one the setup makes or the user's own. If it can't be solved, offer to write an issue. Leave out names, paths with the user's name, keys and what their tasks were about.
