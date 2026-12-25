# What keeps you safe, and what doesn't

Understudy clicks and types on your computer. These rules are in the code (`mac/app/Sources/AgentCore`), not in a prompt, and they hold whatever a model or a web page says.

## It asks first

Before it sends, posts, pays, deletes, replaces a file, installs, accepts terms, merges, deploys or changes who has access. You see exactly which button it will press. A yes is for that one step; when something else is done in between, or the text around the button changes, it asks again.

An answer only counts when it comes from your own mouse or keyboard. A click that a program makes doesn't count, so no agent can say yes to itself. Nothing you *say* can allow a risky step either.

## Never

- Banks and payment sites, password managers, account security pages, terminals, System Settings, remote control apps. See `Rules.swift`.
- Typing passwords, codes or card numbers. At a sign-in page it is your turn.
- Your mail and messages, unless your own words ask for them. Agents never get there.

## Pages can't give orders

What a page or window shows is information. Where a task may go and what it may tell a site is decided from your own words, before the task has read anything (`Meant.swift`, `Words.swift`). Something of yours that was read goes to no other site unless you named that site or say yes.

## Agents

They do their own work with their own tools. Here they get a place in your line, a hidden window, and your screen only after a yes. You can move, pause or stop each entry. Nothing on their connection can say yes, change a setting or take the screen.

## Known limits

- A risky button with an unusual name, or an icon without one, is only caught by the model's own judgment.
- All programs under your user account are equal to the system. Understudy keeps well-behaved agents apart and out of trouble. It can't stop malware that already runs as you.
- On a Mac without an Apple certificate, setup makes a local certificate in `~/Library/Application Support/Understudy/Signing` with its password beside it. Any program that runs as you could sign itself as Understudy with it and might get Understudy's permissions. Use an Apple developer certificate if you have one, or if you run untrusted programs under the same macOS account.
- An agent that uses your screen with tools of its own can only be told to stop.
- A yes to a site's login counts for every agent, and the question says so.
- A model can misunderstand you. Everything that is hard to undo asks first, but an ordinary wrong click is possible.

Found a way around any of this? See [SECURITY.md](../SECURITY.md).
