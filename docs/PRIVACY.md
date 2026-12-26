# What leaves your computer

There is no server of ours, no account and no statistics.

| | Where it goes |
|---|---|
| Your voice | nowhere. Hearing, telling people apart and speaking run on your computer |
| What you say or type as a task | to Anthropic, with your own API key |
| Text of the pages and windows a task works in, sometimes a picture of them | to Anthropic, while that task runs |
| Words it searches the web for | to the search engine, as if you had searched yourself: Google on the Mac (out of sight DuckDuckGo, when Google wants something done first), DuckDuckGo on Windows |
| The name of the app in front of you when you give a task. For Safari it is just "a page in Safari"; the name of the site goes along only with `"tabs": true` in `settings.json`, which is off by default. Banks, password managers and sites in private windows are never named | to Anthropic, with that task |
| Small talk | stays on your Mac (Apple's own model). Harder questions go to Anthropic, unless you switch that off in Settings |
| Titles and addresses of your other tabs, names and paths of your files | nowhere. They are looked up on your computer. Only the one file that a task is about is named to the model |
| What agents such as Claude Code do in the line | what they read goes to them, so to whoever runs that agent |

Opening a site or an app by name, closing tabs, pausing music and similar things ask no model at all.

## What is kept on your Mac

- `~/Library/Application Support/Understudy`: settings, the last 200 tasks with their results, what was spent. Logins you allowed for hidden pages are encrypted, and the key is in your Keychain.
- `~/Library/Application Support/Talk Back`: written transcripts of your talks, if that is switched on in Settings. The sound isn't saved unless you switch that on too.
- Your API key: only in the Keychain (on Windows in the Credential Manager).

`mac/setup.sh uninstall` says what it removes, and asks before it deletes any of this.

What Anthropic does with what it gets is in its own terms: https://www.anthropic.com/legal
