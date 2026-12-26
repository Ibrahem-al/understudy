# Set it up by hand

This is the Mac. For Windows see [windows/README.md](../windows/README.md#set-it-up). An agent can do all of it except the part [only you can do](#what-only-you-can-do).

## What you need

| | Typing | Talking too |
|---|---|---|
| Mac | Apple silicon, macOS 26 | Apple silicon, macOS 27 |
| Apple's tools | Command Line Tools 27: `xcode-select --install` | Xcode 27 from the App Store, opened once, and `xcodebuild -downloadComponent MetalToolchain` |
| Free space while it builds | 2 GB | 11 GB, about 3.4 GB of it speech models |
| Apple developer account | no | no |
| Anthropic API key | for everything beyond opening sites and apps by name | the same |

## Install

```bash
git clone https://github.com/Ibrahem-al/understudy ~/understudy
cd ~/understudy
mac/setup.sh check     # what is missing. Changes nothing
mac/setup.sh           # builds and installs it. Without talking: mac/setup.sh --no-voice
mac/setup.sh agents    # connects Claude Code, Codex, Gemini CLI, Antigravity, Cursor, VS Code, Windsurf, Devin Desktop and OpenCode
```

Everything is built on your Mac from this folder, so keep it. The app goes to `/Applications`, the command `understudy` to `~/.local/bin`. The first build takes a few minutes, longer with the voice. Running it twice does no harm.

`agents` uses each agent's own command where there is one. Otherwise it adds one entry to its settings file. A copy of every file it changes lies beside it (`….before-understudy`). For Claude Code and Codex it also links the skills into `~/.claude/skills` and `~/.agents/skills`.

## What only you can do

| What | What it is for | Where |
|---|---|---|
| **App Store, Apple's licence, and `sudo`** | Xcode (for talking) and switching `xcode-select` | install Xcode from the App Store, agree to Apple's licence, and enter your Mac's password yourself when `sudo` asks |
| **Your API key** | your tasks. It stays in the Keychain | open Understudy, Settings, "Paste key…". You make one at https://platform.claude.com |
| **Device Control and Data Access** (Accessibility before macOS 27) | steps in apps, play and pause | System Settings, Privacy & Security |
| **Control of Safari** | tasks in your own Safari | press Allow when macOS asks |
| **Allow JavaScript from Apple Events** | the same: reading and clicking on a page | Safari's Settings, Developer. The Developer page shows up after "Show features for web developers" under Advanced |
| **Microphone** and **speech recognition** | talking. Both stay on your Mac | in Understudy's window under Access choose Allow, and press Allow when macOS asks |
| **Signing in** to sites | tasks with your accounts out of sight | in the window that Understudy shows for it |

Without one of them only what it is for doesn't work. The shortcut is ⌥ Space, and you can change it in Settings.

## Settings

Most are in the window. These are only in `~/Library/Application Support/Understudy/settings.json`. Quit Understudy before you change the file.

- `"names": {"example.edu": ["schoolweb"]}`: what you call sites of your own, so that "open schoolweb" and "check the timetable on schoolweb" work.
- `"monthLimit"` and `"dayLimit"`: any amount in dollars.

### Ids and certificate

By these macOS knows the app, so what you allowed hangs on them. Most people never need this. `mac/local.env` holds them, one `NAME=value` in a line; git leaves it alone.

| | Without it |
|---|---|
| `APP_ID`, `VOICE_ID` | `dev.understudy.app`, `dev.understudy.voice` |
| `KEY_ITEM`, `VOICE_KEY_ITEM` | the names of the Keychain items with an API key: one that you put there by hand (`understudy-anthropic`), and the voice's own (the same as `VOICE_ID`). A key pasted into the app has the name of `APP_ID` |
| `SIGN_IDENTITY` | chosen for you, see below. Or a name from `security find-identity -v -p codesigning`, `self`, or `-` for none |
| `MODELS_FOLDER` | one more folder in which the speech model `parakeet-unified-en-0.6b-Q8_0.gguf` may already lie |
| `BETTER_HEARING` | `yes`. With `no` the setup doesn't download the second speech model, 2.35 GB, and names are heard less well. If its file is already there, it is still used |

An app has to be signed, always by the same one, or macOS forgets at every update what you allowed.

- **With a certificate from Apple** ("Apple Development" or "Developer ID Application") the setup uses that.
- **Without one** it makes a certificate that is only for this Mac. It lies in a keychain of its own in `~/Library/Application Support/Understudy/Signing`, and nothing else on your Mac trusts it. Because the certificate and its password sit in your user folder, any program that runs as you could sign itself as Understudy and might get its permissions; if you have an Apple developer certificate, or run untrusted programs under the same macOS account, use an Apple certificate instead. After an update, macOS asks for your Mac's password before the app may read the saved API key, the voice's own copy of the API key, and the key for your saved logins. Press Always Allow (for the API key, pasting it again in Settings also works).
- **With none** (`SIGN_IDENTITY=-`) macOS asks for every permission again after each update, and there is no voice, because the app couldn't tell its own from another program. Only for trying something out.

## Update

```bash
cd ~/understudy && git pull && mac/setup.sh
```

It never ends a task that is running. The version before stays in `mac/app/build/previous`.

## Remove

```bash
mac/setup.sh uninstall
```

It removes the app, the command, the entries in your agents' settings, the speech models, the certificate and what was built. Then it asks whether your settings, tasks, transcripts, logins and API key should go too.

## When something goes wrong

`mac/setup.sh check` says what is missing. All that the build printed is in `mac/build/setup.log`.

| | |
|---|---|
| "Xcode's Metal toolchain is missing" | `xcodebuild -downloadComponent MetalToolchain` |
| Xcode is installed, but it isn't found | `sudo xcode-select -s /Applications/Xcode.app` |
| A download stops | run the setup again. It goes on where it stopped |
| "… is an Understudy with another id" | the installed app was built with other ids. Put them into `mac/local.env`, or remove that app first |
| "the signing keychain in … could not be opened" (or is missing) | move `~/Library/Application Support/Understudy/Signing` away and run `mac/setup.sh` again; macOS will ask for permissions once more |
| It asks for a permission that is switched on already | the certificate has changed. Switch Understudy off and on again there |
| "no Anthropic API key" though it was saved | macOS asked and somebody pressed Deny. Paste the key again in Settings |
| Clicks in Safari don't work | see the two lines about Safari [above](#what-only-you-can-do) |
| ⌥ Space does nothing | another app has it. Settings says so, and lets you choose another one |
| It doesn't listen | "Access" in the window has the switch for the microphone, and shows whether macOS allows it |
| It listens, but does no tasks you say | the voice keeps the API key in an item of its own. Paste the key once more in Settings, for example when you added the voice later |
| It doesn't answer small talk | that needs Apple Intelligence (System Settings). Without it Claude answers, if there is a key |
| Agents don't see it | restart the agent. `mac/setup.sh check` shows which ones are connected |
| "Mac apps, hidden" is off | that needs Backstage, which isn't in this repo yet. Hidden web pages work |

Still stuck? [Open an issue](https://github.com/Ibrahem-al/understudy/issues) with what `check` printed. Leave out names, keys and what your tasks were about.
