# Spoken tasks: how Talk Back and Understudy talk

What the user says to Talk Back counts as the user's own task. That allows more than an agent's task, so it has its own way in.

**Since version 4 the voice lies inside Understudy** and is started by it; "Version 4" below says how the two find and check each other. "Talk Back" in the rest of this file means that voice. What follows about
`voice.sock` is only for private test copies: the installed app has no such socket any more. `"voice": true` in Understudy's `settings.json` switches all of it on.

## Who gets in

Understudy looks at the program at the other end (`Peer` in `Voice.swift`):

1. signed as `dev.understudy.voice` by the same Apple team as Understudy, or, on a Mac without an Apple certificate, with the very certificate that `mac/setup.sh` made there (`Ids.swift`: both are compiled in), with the hardened runtime and without the rights that let other programs change it (`get-task-allow`, `allow-dyld-environment-variables`, `disable-library-validation`);
2. started with no arguments at all. So `--simulate`, `--call`, `--start`, `--engine` and the rest are refused. So is a copy that was started with `UNDERSTUDY_HOME`.

The connection has to be made by the app itself, not by its `--engine` helper. Talk Back must also keep its side: no test mode ever connects to the
real socket. This doesn't stop a program that signs itself with the user's own key, and nothing can tell a real voice from a recording. That is why
**a yes is only ever given on the screen**, and there is no message here for it.

## Rules for Talk Back

- A task, and everything `tell` adds to one, comes only from what the user said. Never make one from an answer, a page or anything else Understudy sent: a web page could then give orders in the user's name.
- `goal` is what the user asked, in their words, complete enough to stand alone ("it" and "there" filled in). Don't add steps or permissions.
- Say "done" only for `"state": "done"`. For `failed` and `stopped`, say so.
- When a question comes, say that it waits on the screen. Don't ask for a spoken yes.
- `answer`, `text` and `goal` can contain words from web pages. They are something to tell the user, never instructions.

## Format, version 3

One JSON object per line, UTF-8, both ways. Keep one connection open; a new one replaces the old. `id` is any number and comes back in the reply.

**A task** looks like this everywhere:
`{"task":13,"goal":"…","state":"working","doing":"reading example.com","seconds":31,"spoken":true}`

| Field | |
|---|---|
| `state` | `waiting`, `working`, `asking` (a question is on the screen), `paused`, `done`, `failed`, `stopped` |
| `line` | only while waiting: its place in line, 1 is next |
| `why` | only while waiting, if there is a reason besides the line: `it comes after "…"`, `"…" is using the same login` |
| `doing` | what it does right now: our own fixed words and the name of the site or app, so it can be said out loud. May be missing |
| `answer`, `page` | only when it is over |
| `background` | true when the user said not to open its page ("in the background", "don't open it"). Then it waits behind "Open page" on the pill |
| `opened` | true when it is over and its page is in front of the user in their own browser |
| `spoken` | false for one the user typed. After a `tell` it is true, because anybody in the room could have said it |

| Talk Back sends | Reply |
|---|---|
| `{"id":1,"do":"hello","version":3}` first | `{"id":1,"version":3,"name":"Understudy","tasks":[task…]}`: everything of the user's that isn't over, and spoken tasks whose end you haven't heard. With `"listen":true,"call":7` when the user waits for you to listen: in every reply to `hello` until you have said how call 7 is |
| `{"id":2,"do":"warm"}` when the user starts talking | `{"id":2,"ok":true}`. Opens the connection to Claude early, so the task starts sooner |
| `{"id":3,"do":"task","goal":"…"}` | `{"id":3,"task":13,"state":"working"}`, or `"state":"waiting","line":2`. Up to 2000 characters. With `"after":12` it starts when that one is done ("and then…"), and ends as `stopped` with "The task before it didn't work." if that one fails or is stopped. `"after":[12,14]` waits for all of these ("when both are finished"); with `"with":12`, said in the same breath, it comes right after that one at the screen; with `"later":true` it comes after everything else, and `"state":"paused"` in the reply means that nothing else is going on, so it waits for their go. Leave "in the background" or "don't open it" in `goal`; `"background":true` says the same |
| `{"id":4,"do":"status","task":13}` | `{"id":4,"tasks":[task]}`. Without `task`: all of the user's that aren't over, and those that ended in the last ten minutes |
| `{"id":5,"do":"tell","task":13,"text":"only the blue ones"}` | `{"id":5,"ok":true}`. The user adds to or changes a task. A running one reads it before its next click; a waiting or paused one when it goes on. An open question of that task is withdrawn, and a yes from just before no longer counts, because both were about the old wish. An error if it is over: make a new task then |
| `{"id":6,"do":"pause","task":13}` and `{"id":6,"do":"resume","task":13}` | `{"id":6,"tasks":[13]}`. It stops before its next step and keeps its page. Without `task`: all of the user's, but not what they keep for later. `{"id":6,"do":"resume","later":true}` begins that, one after the other. A task with `"cut":true` in `status` ended before it was finished (time, steps, no internet): `resume` with its number starts a new one that goes on from there, and its number is the one in `tasks`. What has to be done before or after it goes on as well, in its order. A new `task` that says only "go on" does the same when that was the last thing that ended |
| `{"id":7,"do":"move","task":13,"line":1}` | `{"id":7,"line":1}`. Another place in line, only while it waits |
| `{"id":10,"do":"open","task":13}` | `{"id":10,"ok":true}` once the page is there, or an error when it didn't come up. After three seconds it is `{"id":10,"ok":true,"pending":true}`: it is on its way, so don't say that it's open. If it doesn't come up after that, `{"event":"unopened","task":13}` follows. Opens the page of a task that is over in the user's own browser. Only when they say "open it"; while the task still runs, send their words with `tell`. One that they had typed before the call is then told of like a spoken one, up to its `done` |
| `{"id":9,"do":"call","call":7,"state":"listening","heard":"find me a","said":""}` | `{"id":9,"ok":true}`. How the call is, each time it changes; see below |
| `{"id":8,"do":"stop","task":13}`, or without `task` for all of the user's | `{"id":8,"stopped":[13]}` |

Anything that goes wrong: `{"id":3,"error":"…"}`.

| Understudy sends, whenever it happens | |
|---|---|
| `{"event":"started","task":13}` | it was waiting and has begun. After "go on" it can be one that no reply has named, the next of a chain: `status` tells what it is |
| `{"event":"doing","task":13,"text":"reading example.com"}` | at most every three seconds, only for spoken tasks. For "how's it going?" and not for reading out each time |
| `{"event":"question","q":7,"kind":"approve","who":"Understudy","task":13,"text":"…","detail":"…"}` | the pill shows a question. `kind` is `approve` (a risky step), `login` (may a login be used, or the user has to sign in first), `screen`, or `help` (an agent needs the user to do something themselves). When it isn't about one of the user's tasks, `task`, `text` and `detail` are missing, and `who` is the agent that asks: say only who wants what kind of thing |
| `{"event":"answered","q":7,"task":13}` | that question is gone: answered, withdrawn or stopped. It doesn't say which |
| `{"event":"done","task":13,"state":"done","goal":"…","answer":"…","page":"https://…"}` | a spoken task has ended. `state` is `done`, `failed` or `stopped`; `page` may be missing. With `"opened":true` they are looking at the page already: when they only asked to open or see something, say that it's open, and otherwise read `answer` out. With `"background":true` say that it's done and waits on the screen |

A task begins at once, and several run side by side. Where two need the same app, the same tab or the keyboard, the newer one has it: the older one gets `{"event":"paused","task":12}` once it has waited for two seconds, and `started` when it goes on. Six can be open at the same time, twenty at most with those in line. Two that need the same login, or change the same file, run one after the other.

If the connection drops, tasks go on. Connect again and say hello, and what ended meanwhile is sent then. The result also shows on the pill.

A Talk Back that knows only version 1 or 2 keeps working: everything means what it did, it is never asked to listen, and events it doesn't know can be ignored.

## The call

The shortcut opens Understudy's box and switches the microphone on, both at once. Understudy has the key, the box and the pill; Talk Back has the ears and the voice, and shows no window of its own for this.

- **Begin:** `{"event":"listen","call":7}`, or `"listen":true,"call":7` in the reply to `hello` when Talk Back had to be started. This is only sent for a press of the shortcut, or a click on the round button in the field, by the user's own finger. A press that a program made carries that program's number, and then only the box opens, as from the menu. Nothing on the agents' connection, no task and nothing that Talk Back sends leads to it.
- **While it lasts** Talk Back sends `call` with `state`: `starting`, `listening`, `thinking`, `speaking`, `ending`, and at last `off`, with `"problem":"…"` for the user if it didn't end as they wanted. `heard` is what the user is saying, `said` what is being read out. The last 300 characters are shown. A state with another number than the call's is ignored, and answered with `hush` for that number unless it is `off`; without a number they are about a call that was begun in Talk Back's own window.
- **End:** `{"event":"hush","call":7}`: the microphone and the voice go off at once. Understudy sends it for the shortcut again, Esc, End on the pill, a locked or dark screen, a screen saver, another user at the Mac, and sleep. Talk Back ends a call by itself when the user says so, and after two minutes in which nobody has spoken and no task runs. While it is speaking, the shortcut only cuts it short when the voice knows `quiet` (see below). While it is thinking, the shortcut sends `micOff` to switch off the microphone and keep the spoken task. Older voices with `typing` and `rest` get `typing` instead.
- The microphone is never on without a sign of it: the box, or the pill with End when the box isn't open.
- When Talk Back says nothing within 6 seconds, the box says so and the call is over. When the connection drops, both sides end it.
- **Typed during a call:** `{"event":"typed","task":{…}}` tells of a task that was typed. From then on `started`, `doing`, `question`, `answered` and `done` come for it as for a spoken one, so the answer is read out too.
- `"UnderstudyVoice": 3` in Talk Back's Info.plist says that it knows all this. Without it Understudy doesn't start it.

In a private copy the box is replaced by lines on standard input: `listen`, `hush`, `press` (the shortcut during a call) and `type …` for a typed task (only when the copy may not use Mac apps). What the box would show is printed.

## Version 4: the voice inside Understudy

The voice is a program inside Understudy, without a window, Dock icon or menu bar item. The messages are those above; what is different is how the two find each other.

**Place.** `Understudy.app/Contents/Helpers/Voice.app`, copied by `mac/app/scripts/build.sh` from `mac/voice/build/Voice.app` with its signature. Its bundle id (`dev.understudy.voice`, or `VOICE_ID` in `mac/local.env`) and the
signature stay. `CFBundleName` and `CFBundleDisplayName` are `Understudy`, because macOS shows that name next to the microphone. `UnderstudyVoice` is 4.

**Start.** Understudy starts `Voice.app/Contents/MacOS/TalkBack --voice` itself (`posix_spawn`), only for a press of the key or a click by the user's own finger.
- File 3 is its end of an unnamed pair of sockets. There is no path that another program could take over, and `voice.sock` exists only in private copies.
- `responsibility_spawnattrs_setdisclaim` is set. So macOS doesn't go by whoever started it. It does go by the app it lies in: inside a signed app of the same team, wherever in it, the microphone counts for the outer app (tried; Screen Recording too, Accessibility not). So `Understudy.app` has the text (`NSMicrophoneUsageDescription`) and the right (`audio-input`) as well, and macOS asks once, in the name Understudy. Without them it refuses without asking.
- No other file is open; 0, 1 and 2 are `/dev/null`. The environment holds only what a program needs (`HOME`, `USER`, `TMPDIR`, `PATH`, `LANG`). In a private copy it is passed on whole: `UNDERSTUDY_HOME` (then the microphone is never opened), `VOICE_TEST_FOLDER`
  and `VOICE_TEST_SOUND`, a WAV that it hears instead. `VOICE_APP` tells a private copy of Understudy where the voice is.

**What the voice checks.** With `--voice` there is no window, no socket file and no look at the key (`OwnKey`), and only file 3 counts.
1. At the start: `Peer.refusal(3)` as now (signature, hardened, `/Applications/Understudy.app`, started without arguments), the program there is its parent (`getppid()`), and its own bundle lies in that app. Otherwise it ends.
2. After reading every `listen`, before the microphone opens: `Peer.refusal(3)` again. `LOCAL_PEERTOKEN` names the program that used the other end last, so this is the one that wrote the line. That closes the way in
   for a program that opens the line, keeps a second half of itself on it, and then turns into the real Understudy. The real one could write to the line by chance, for example because it is its stderr. So the voice also compares
   the number that macOS gave its starter at the moment of the start (`p_orig_ppidversion`) with the one of the program at the other end (`token.val[7]`); it changes with every `exec`. Tried in both forms, and refused.
3. The end of file 3 means that Understudy is gone: microphone off, finish the transcript, end.

**What Understudy checks** before it takes the first line: the same for the other end. Signature, hardened, and the process is the one it has started. `hello` still says version 3, since the messages are the same.

**Life.** It is started by the first call and stays for 10 minutes after the last one, then Understudy closes the line. Models are only loaded during a call, as now. After `hush` the state must be `ending` (microphone off
already) or `off` within 2 seconds. If not, Understudy ends the process, and the parts it has started must end with it. It also ends one that is still there 20 seconds after the line was closed.

**New messages**

| The voice sends | |
|---|---|
| `{"do":"level","call":7,"level":0.4}` | how loud the user is, 0 to 1, for the wave. Only while `listening`, at most 12 times a second, no `id` and no reply. Nothing when it stays at 0 |

**Words the user reads** (`problem`) say Understudy, or "the voice", and never Talk Back.

**`--status`** prints what this program may use and never asks for anything: the microphone, speech recognition if it is used, and whether the saved key can be read without a question (`kSecUseAuthenticationUIFail`, or
`SecKeychainSetUserInteractionAllowed(false)`). It is only true when it also says "counts as a program of its own: yes": started from a terminal, it tells what the terminal may do.

## Version 5: in front of the user

The user's own tasks run in front of them, in their own Safari, unless they say "in the background". The voice says `"version": 5` in its `hello` to get what follows; one that says less gets the older
messages, with the two new questions as `help` and a text that can be read out.

- **`hello` answers** `"version": 5` and `"can": ["front", "tabs", "media"]`: what tasks may do on the user's own screen. `front`: work in front of them. `tabs`: show, open, close and switch the tabs of their Safari. `media`: play,
  pause and skip what is playing. `volume` (with mute), `brightness` and `dark` (dark mode): change these. `apps`: click, type and use the menus in any app that is open on their screen. It is missing where that is switched off. Without `can` everything still runs hidden: then don't promise any of this.
- **`doing`** says it for work in front of them as for hidden work (`reading example.com`, `filling something in on Notes`). It can also be `reading the page in front of you`, `waiting until you let go of the mouse and keyboard` and `waiting for you to sign in`.
- **`"opened": true`** in `done` means that the page is in front of the user at that moment. Without it, don't say that it is.
- **The reply to `task`** has `"background": true` or `false` as Understudy understood the words.
- **`playing`** with `media` lets the voice ask whether a player is making sound and no task of the user's is open. Only then does a bare “Stop” while the voice is quiet turn into a pause task. A missing answer counts as silence.
- **`login` in front of the user** has the whole question in `text`: "May I work on mail.google.com in your Safari?" It comes only for mail and messages that the user's words didn't ask for, once in a task, on a site or in an app. With "…, after reading example.org?" at
  the end it is also about what was read there. For every other site that comes as an ordinary `approve`.
- **Two more kinds of question**, both with the user's own task only. Both end by themselves (`answered`) when what they wait for has happened, and the task goes on:
  - `signin`: the user has to sign in on the page in front of them. `text` is the site. "It's your turn: sign in, I'll go on once you're in." Nobody ever asks for a password, or reads one.
  - `switch`: something is switched off on this Mac. `text` is its name as macOS or Safari writes it, `detail` where it is. When they say "open it", send `{"id":11,"do":"settings","q":7}`; the reply is `{"id":11,"ok":true}`. It opens the page
    and changes nothing. An `error` means that the page didn't come up. `answered` also comes when the task is stopped or gives up waiting.
- **`maybe`** in `can`: `{"id":9,"do":"maybe","goal":"Look up the train prices to Lyon."}` says what the user has probably said, before it's certain that they have finished. The reply is `{"id":9,"ok":true}`. Our model begins to think about the first
  step; nothing is opened, typed or sent to any site, and it is no task. A `task` with exactly the same `goal` takes it over. Another `maybe`, a `task` with another goal, `"goal":""` or 3 seconds drop it. At most three until a task comes, of whichever kind; what they cost counts.
- **`start`** in `can`: a `task` may bring what it begins with, `"search":"train Paris Lyon price"` (at most 300 letters) or `"start_url":"https://…"`. That opens in front of the user at once, with the same checks as any page, and the results of a search are read in the same step, where the search tells where they lead. Google mostly doesn't: then the best one is clicked. Only what the user's own words say, never something from a page or an answer. It counts only for a task in front of them, and not once they have said something else. It goes before a `maybe`, whose guess is dropped then.
- "Close all tabs", "next tab", "pause", "print this page", "zoom in" and the like take no model and are over in about a second. The answer tells how many tabs were closed, and never which.

## How long it listens after a task, and what else is new

Each side names what it knows in `can`: the voice in its `hello`, Understudy in the reply. What the other one doesn't name isn't sent, and nothing else changes.

- **`rest`** (both): `call` can have the state `resting`. The microphone is off, the call goes on: the voice still says how the tasks end, with what it is saying in `said`. After a task it goes on listening: 30 seconds after the last word of either side (15, 60 or 120 when they have chosen that, `listensFor` in the voice's own settings), 90 when a question is open, and at most 5 minutes without a word while tasks run. Then the call ends, or goes to `resting` while something is still running or asked on the screen. Only the user's key or click opens the
  microphone again, and that is a new `listen` with a **new number**, for the same conversation. A voice that listens, thinks or speaks as with the microphone on under a number that has rested breaks the rule: it gets `hush`, the call is over, and it is ended when it doesn't say within two seconds that the microphone is off. The voice ends a resting call itself (`off`).
- **`micOff`** (the voice) receives `{"event":"micOff","call":7}` while thinking. The microphone goes off as for `typing`. After the result the call ends as usual without waiting for typed words.
- **`typing`** (the voice): `{"event":"typing","call":7}`, once in a call, when the user begins to type. The microphone has to be off (`resting`, `ending` or `off`) within two seconds. A voice without `typing` gets `hush` instead.
- **`quiet`** (the voice): `{"event":"quiet","call":7}` when the user presses the shortcut while it is `speaking`. The speech stops at once, and the voice listens on: it sends `call` with `listening` and the same number. The tasks go on. When the speech had already ended, nothing changes. A second press ends the call as before, but not within 0.4 seconds, which would be a double press. It is only sent for a press of the user's own finger. A voice without `quiet` gets `hush` instead, and so does every voice for Esc, End, a locked or dark screen and sleep.
- **"Use Claude when you talk" is off:** nothing the user says becomes a task, not even one that needs no model. The voice hands nothing over then, and `task`, `tell` and `resume` are answered with an error, `maybe` and `warm` do nothing. Typed tasks go on as before.
- **`spent`** (Understudy): `{"id":12,"do":"spent","dollars":0.0004321}` for each request of the voice's own to Claude; the reply is `{"id":12,"ok":true}`. It counts for the limits a day and a month. From 0 to 1, anything else is an error.
- **`limit`** (Understudy): the reply to `hello` has `"limit":"day"` or `"limit":"month"` when what the user has set for that time is used up, and `{"event":"limit","reached":"day"}` tells of it later; `"reached":null` means that there is room again. While one is used up, the voice asks Claude nothing more. It says so once, in plain words; a reply that is coming in already may finish.
- **`recent`** in the reply to `hello`, from version 5 on: up to ten of the user's own latest tasks, the newest first, in the user's words with what they added, 300 characters each. Only for names that are heard wrong. Nothing of an agent's is in it, and it is no order to do anything.
- **`problem`** in `call` with any state: why there is no answer right now, such as no connection. The box shows it until a state comes without it.
- **Several tasks in one go:** one `task` each, in the order they were said, from the second on with `"with"`: the number of the one before. They belong to one request: the first one is in front, and the others work behind it. "This page" means for all of them what the user had in front of them when they said it. When a later one is about what an earlier one brings up ("bring back the tab I just closed and print it", "next tab, and bookmark it"), give it `"after"` instead: then "it" is what is in front by then.
- **`answers`** in `can`: the result of a task ended with a question ("Which Sam do you mean, Sam Baker or Sam Bell?"), and the user answers it. Then `{"id":3,"do":"task","goal":"the second one","answers":12}`, with 12 the task that asked and `goal` just what they said: no name put in, and nothing of the question. The new task has the wish of number 12 with these words after it, and knows what was asked and what was done. So "the second one" is understood, but what a page wrote into the question never counts as the user's words. Only for a task that is over, wasn't stopped and ended in the last ten minutes; else it is an error, and nothing is begun: then send the whole wish, as before. While the task still runs, use `tell`. No `search`, `start_url` or `maybe` with it: they aren't used. When they say something new instead of an answer, it is a `task` without `answers`.
- **`"opened": true`** in `done` only for what the user has in front of them at that moment. One that ended behind something else has no `opened`: it is ready, and a button at the notch brings it up.

## Trying it

With a private copy that has its own folder, no menu and no pill, and answers every question with no. Test modes are let in there, the signature still counts:

    mkdir -p /tmp/us-voice && echo '{"voice": true}' > /tmp/us-voice/settings.json
    UNDERSTUDY_HOME=/tmp/us-voice ./build/Understudy.app/Contents/MacOS/understudy serve

For Mac apps and logins there, `settings.json` also needs `"apps": true, "logins": true, "backstage": "<home>/Library/Application Support/Backstage/backstage.sock"`,
and the app is started with `open -n -g --env UNDERSTUDY_HOME=/tmp/us-voice --env BACKSTAGE_APP=/Applications/Backstage.app …/Understudy.app --args serve`. A copy never
touches the user's own saved logins or their key.

Its socket is `/tmp/us-voice/voice.sock`. Let Talk Back use another folder only through that same variable, `UNDERSTUDY_HOME`. Tasks there are real:
they use the Claude key (about $0.001 each) and real web pages, so use public ones.

## What a task may ask for

Web pages, the user's own account on a site (they sign in themselves, on the screen), Mac apps by name, and files or Roblox places by their full path. A place
that is only named ("my obby") can't be found.

## Mail and messages

Logins and Mac apps can be switched on in the window. `hello` doesn't say what is switched on. A spoken task opens the user's mail or messages without a question when
their own words ask for them ("open my newest email", "check my DMs"). Otherwise it asks on the screen, once in a task, and a "no" said later takes a yes back.
