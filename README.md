# Jeb's Voice Control AI

Control your Mac by speaking or typing. Everything runs on your Mac: speech, planning and screen reading.

Say "Hey Jeb, open TextEdit and type hello". The app does it while you watch, and stops when you say "stop" or touch the mouse or keyboard. After the first setup you can use it without a keyboard or mouse.

An independent project by John Seong (Orchestr Aerospace). Inspired by OpenAI's Skydive; not affiliated with or endorsed by OpenAI.

**Status: early (0.1). Please read [Tested and not tested](#tested-and-not-tested) before relying on it.**

## What it does

- **Hands-free, if you turn it on.** Say "Hey Jeb" and a command. It starts when you stop talking, and takes follow-up commands for 12 seconds without the wake phrase.
- **Push to talk.** Hold Control + Option + Space, speak, let go. You see your words as you speak.
- **Typed commands.** Control + Option + T opens a small command field.
- **Simple commands use no model.** Fixed rules handle opening apps, clicking by name, typing, pressing keys, scrolling and switching windows.
- **Harder requests use a local model**, one step at a time: Apple's on-device model, or a model server on your Mac.
- **Reads the Accessibility tree instead of pictures.** That is quicker and gives the model a short numbered list to choose from.
- **Stops** when you say "stop", and with Escape, the Stop button, the mouse, the keyboard or a scroll.
- **Corrections.** While it works, say "no" or "Hey Jeb" and what you meant. It stops, and a request for the model keeps the unfinished one as context for 30 seconds.
- **Numbers.** Say "show numbers", then "click 12", or just "twelve". If several items share a name, it numbers those and asks.
- **Short spoken replies** with a voice on your Mac. You can turn them off; confirmations are still read out when you are hands-free.

| Say or type | Result |
| --- | --- |
| open Notes, switch to Safari | Opens or brings the app forward |
| click Bold, click 12 | Clicks an item by name or number |
| type hello there | Types it exactly |
| dictate first, then press return | Types everything after "dictate", even words that sound like commands |
| press command s, press page down | Presses keys |
| scroll down three pages | Scrolls |
| switch window, undo, copy, paste, select all, new tab | Common shortcuts |
| open TextEdit, press command n, then type hi | Several commands in a row |

### Hands-free words

| Say | Result |
| --- | --- |
| Hey Jeb | Wakes it |
| stop, cancel | Stops at any moment, even while it acts or speaks |
| yes, yes do it, go ahead | Allows the one step it just read out |
| no, or anything else, or nothing | Does not do it |
| undo | Presses Command + Z in the app in front |
| start dictation, end dictation | Types everything you say in between, pause by pause |
| go to sleep | Waits for the wake phrase again |
| stop listening | Turns the microphone off. Turning it on again takes a click in the menu bar |

## Limits

- "Hey Jeb" is matched by its spelling. Speech recognition often writes "Jim", "Jed" or "Jeff", so those wake it too.
- "Undo" does what the app in front allows. A sent message or a deleted file may not come back.
- A spoken yes does not count while another app plays sound. Pause it, or click the button.

- The fixed commands are English only. Speech works in any language macOS can recognise on the device, and those requests go to the model.
- Small local models make mistakes. In a trial with `qwen2.5:1.5b`, "get rid of the flight times note" chose the wrong note.
- Apps that expose little to Accessibility, such as games and canvases, mostly do not work. The screenshot fallback for them is experimental.
- It does not act before you finish speaking, does not watch live video and does not drag.
- There is no "undo everything". Watch it work.

## Requirements

- A Mac with Apple silicon and macOS 26 or later
- Xcode 26 or later, to build it
- For harder requests, one of the [model options](#model-options)

## Install

There is no ready-made download, because the project has no notarised build. You build it yourself:

```sh
git clone https://github.com/wonmor/JebsVoiceControlAI.git
cd JebsVoiceControlAI
swift test
Scripts/build-app.sh
open build
```

Drag **Jeb's Voice Control AI** to Applications and open it. It lives in the menu bar and has no Dock icon.

The script signs the app for your Mac only ("ad hoc"), so macOS forgets its permissions after each rebuild. If you have a signing identity, keep them with:

```sh
SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" Scripts/build-app.sh
```

## Permissions

macOS asks for these, and only you can grant them, in System Settings, Privacy & Security. These first clicks cannot be done by voice.

For hands-free use, then open Settings from the menu bar icon and turn on "Always listen" and, if you like, "Open at login".

| Permission | Why | Without it |
| --- | --- | --- |
| Accessibility | Read buttons, click, type | Only opening apps works |
| Microphone | Hear you | Type commands instead |
| Screen Recording | Optional screenshot fallback, off by default | Everything else still works |

## Privacy

- No accounts, API keys, statistics or cloud calls.
- **Audio is never stored and never sent.** With hands-free on, the microphone stays on all the time. Sound is turned into words in memory on this Mac, and everything said without the wake phrase is dropped.
- **A sign stays on screen for as long as the microphone is on**, next to the macOS microphone indicator. Hands-free is off until you turn it on.
- Speech recognition uses Apple's on-device transcriber. If your language is not installed, the app refuses and says so.
- The only connection the app makes is to a model server on this Mac, if you choose one. It accepts only `127.x.x.x`, `::1` and `localhost`, ignores proxies and does not follow redirects.
- Ollama can pass "cloud" models on to other computers. The app refuses them.
- With other server types the app can check the address but not what the server does. Pick one that runs its models locally.
- Commands, transcripts and screenshots are kept in memory only and never saved.

Models are downloaded only when you start it: with the "Download this language" button, which asks macOS to fetch Apple's speech model, or outside the app as described below.

## Model options

- **Apple's on-device model** (default). Turn on Apple Intelligence in System Settings and wait for macOS to finish its download.
- **Ollama.** Install it, run `ollama pull` with a model of your choice, then choose "A model server on this Mac" in Settings and enter the model name. The default address is `http://127.0.0.1:11434`.
- **MLX, LM Studio or llama.cpp.** Any local server with a `/v1/chat/completions` endpoint.
- **No model.** The simple commands still work.

For the screenshot fallback, choose a model that accepts images. Those clicks always ask first.

## Safety

These rules are ordinary code in [`SafetyRules.swift`](Sources/VoiceControlCore/SafetyRules.swift) and [`Engine.swift`](Sources/VoiceControlCore/Engine.swift). The part that clicks and types accepts only actions that have passed them, whoever proposed the action.

- **It asks first** before buttons that send, delete, buy, submit, share, allow and similar, before Return outside plain text editors, before nameless buttons, and before any key that is not on a short harmless list.
- **It always asks in terminals and script editors.** There is no "run a shell command" action.
- **It never** types into password fields, and never acts in password managers, System Settings, macOS security prompts or its own windows.
- **Text on screen is data.** The model is told so, and the code does not depend on it: text the model wrote itself, or an app you did not mention, needs your yes.
- **A spoken yes must be clear.** The app reads the question first and then listens for 8 seconds. Only a short, plain yes counts. Silence, other words, unclear speech, the app's own voice, or a yes while another app plays sound all mean no.
- **No voice command turns these rules off.**
- **A yes counts once**, for the same item in the same window. If the screen changes meanwhile, it stops.
- **Steps are capped** at 12 per command, 25 at most.

Risky buttons are recognised by their names, in English and partly in some other languages. A misleading or untranslated button can slip through, so keep an eye on it and do not use it for anything you cannot undo.

## Tested and not tested

Tested on an M1 Max with macOS 27.0.1:

- Unit tests for the parser, voice handling, safety rules, address check, confirmation gate, step cap and stopping. Each safety check was also removed in turn to confirm that a test then fails.
- In the running app: opening Calculator, the refusal without Accessibility permission, the confirmation panel and its 30 second timeout, stopping on a mouse click, refusing a redirecting server and refusing a remote model.
- With synthetic voices fed into the running app in place of the microphone: the wake phrase, follow-up commands, end of speech, "stop" while it was working and while it was speaking, spoken yes and no, silence, unrelated talk, ignoring its own voice, "go to sleep", and refusing a yes while another app played audio.
- Planning single steps through Ollama with `qwen2.5:1.5b`, against a made-up screen.

Not tested yet:

- Clicking, typing, scrolling and reading real windows, which need the Accessibility permission
- Real speech through a microphone, in a real room, with the Mac's speakers on. Only synthetic voices were used
- Dictation, number choice and "stop listening" in the running app. They have unit tests only
- Push to talk, the shortcuts, Open at login and the language download
- Apple's on-device model, which had not finished downloading on the test Mac
- The screenshot fallback, and servers other than Ollama

Measured on that Mac under very heavy load: 2 to 4 ms to understand a simple command, and 150 to 190 ms for one model step with `qwen2.5:1.5b` once loaded (2.4 s for the first). These cover understanding only, not reading the screen or acting. Speech starts a command about 1 second after you stop talking, by design. Always listening used about 6% of one processor core and 41 MB in a short sample.

## Development

- `Sources/VoiceControlCore`: parser, voice handling, safety rules, engine. No permissions needed.
- `Sources/JebsVoiceControlAI`: the app.
- `JebsVoiceControlAI --plan "make a new note"` prints what the app would do on a made-up screen. It never acts.
- `CONFIG=debug Scripts/build-app.sh` makes a development build that also accepts `--run "command"` and `--cues "start:/path/speech.wav" --echo`, which plays recordings into the app in place of the microphone. Do not grant permissions to a debug build you leave installed, because other programs could then use it.

## Licence

[MIT](LICENSE). All code and the icon were made for this project.

Third-party code: none is included or downloaded by the build. The app uses Apple's system frameworks and SF Symbols under Apple's terms. Ollama, MLX, LM Studio, llama.cpp and any models are separate, optional software with their own licences.

Contact: john@orchestrsim.com
