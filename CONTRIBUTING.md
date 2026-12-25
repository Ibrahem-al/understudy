# Helping

Issues and pull requests are welcome, also small ones, and also when an agent wrote them. You are then the one who has read them.

## Good places to start

- A site or an app where a task goes wrong. Say what you typed, what happened and what should have happened. Leave out anything private.
- Windows: it is new. Trying it on a real PC helps most; [windows/README.md](windows/README.md) says what is missing.
- Words in your language: risky buttons (`Languages.swift`) and how people ask for things (`Words.swift`).

## Before you open a pull request

1. One thing per pull request, with a test. For a bug: a test that fails without your change.
2. Mac: `swift test --package-path mac/app` and `swift test --package-path mac/voice`. Windows: `dotnet test windows`.
3. `scripts/check-personal.sh`. No real sentences, names, addresses, recordings or results from your own use. Make up examples.
4. Say what you tried and what you only expect. For speed, give the numbers and how you measured them.

A change to what guards the user (what is off limits, what asks first, who may say yes, where text of the user's may go) gets a second reader and a test for each way around it that you can think of.

Everything you contribute is under the [Apache-2.0 licence](LICENSE).
