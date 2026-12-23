# Jarvis for Skydive

A JARVIS-style voice and minder for **Skydive**, the computer-use agent in OpenAI's
ChatGPT desktop app on macOS.

Skydive listens and acts on your screen, but it answers only in text, and it keeps
listening (and counting against your usage) until you stop it. Jarvis fills both gaps:

- **It gives Skydive a voice.** Skydive speaks each reply through a small speak bar,
  read out by a composed British voice that runs entirely on your Mac.
- **It watches the listening.** Jarvis reminds you when Skydive is left listening with
  nothing to do, and stops it when you've walked away.

Everything uses public macOS interfaces. Skydive itself is not modified, decompiled or
hooked, and no reply text leaves the Mac.

## What it does

| Feature | How |
|---|---|
| **Skydive speaks** | Skydive presses **⌃⌥J**, types its spoken reply into a small bar in the bottom-left corner, and presses Return. The bar vanishes, focus stays where it was, and Jarvis speaks in about half a second. |
| **No talking over itself** | Replies queue and play in full, in order. A "Jarvis speaking…" badge shows while it talks; Skydive waits for it to clear before its next step. **⌃⌥.** stops speaking. |
| **Stops when you talk** | Off by default, for headphones. With **Stop When I Talk (headphones)** on in the menu, Jarvis falls silent when you start speaking, drops the replies that were waiting, and holds new ones until you've finished (30 seconds at most). |
| **Local neural voice** | [Kokoro](https://github.com/thewh1teagle/kokoro-onnx) running on-device: **George** (default) or **Daniel**, switchable from the menu. Streams sentence by sentence; stays warm while in use, unloads after 10 idle minutes. |
| **Greeting** | "Good evening, sir." when Skydive starts, timed before Skydive's microphone opens so it can't hear itself. |
| **Idle reminder** | A quiet panel beside Skydive's overlay after 5 minutes with no Skydive activity, with **Stop Skydive** and **Keep listening**. |
| **Auto-stop** | When Skydive has been idle *and* you've been away from the keyboard and mouse for 10 minutes, Jarvis stops it with Skydive's documented control (Esc twice). |
| **Menu bar app** | Status, Stop Skydive, Pause, reminder and auto-stop timings, voice choice, speak bar position, greeting on/off, Open at Login. |

## How it works

```
 you ──talk──▶ Skydive (ChatGPT app)
                  │  reads its custom instructions: "speak every reply"
                  │  ⌃⌥J → types reply → Return
                  ▼
            Jarvis.app  (Swift, menu bar)
              ├─ speak bar + hotkeys + queue + "speaking" badge
              ├─ watcher: reads Skydive's panel via Accessibility
              │    (listening / working / not listening; text never stored)
              ├─ idle reminder, auto-stop (Esc ×2, focus-checked)
              └─▶ bin/jarvis-voice say …
                     │  speechify: Markdown, code, links → speakable text
                     ▼
               warm voice process (tts/neural_say.py, Kokoro ONNX)
                     │  sentence-by-sentence WAVs
                     ▼
                  afplay  🔊
```

- **Why a speak bar?** Skydive has no documented way to speak or to hand its replies to
  another app. Instead it is told, in its custom instructions, to type each reply into
  Jarvis. That keeps it deliberate and supported, at the cost of depending on Skydive
  following the instruction.
- **How Jarvis knows what Skydive is doing:** Skydive's own launcher panel exposes its
  state to the macOS accessibility interface (its pill reads "Listening" when idle and
  shows the task while working). Jarvis only compares it with "Listening"; it never
  stores or logs the task text. If the panel can't be read, Jarvis falls back to
  microphone-capture detection and keyboard/mouse idle, and says so.

## Requirements

- macOS 14.2 or later on Apple silicon; Xcode command-line tools (`swiftc`)
- Python 3.14 for the engine (standard library only) and Python 3.13 for the voice
  (`kokoro-onnx`, about 520 MB including the model)
- The ChatGPT desktop app with Skydive
- Permissions: **Accessibility** for Jarvis (to read Skydive's panel and to press Esc
  when stopping it). **Microphone** only if you switch on **Stop When I Talk (headphones)**,
  which is off by default. No Screen Recording or Input Monitoring.

## Setup

**1. Local voice** (inside the project; git-ignored):

```bash
/opt/homebrew/bin/python3.13 -m venv .venv-tts && .venv-tts/bin/pip install kokoro-onnx soundfile
```

```bash
mkdir -p models/tts && cd models/tts && curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/kokoro-v1.0.onnx && curl -LO https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/voices-v1.0.bin
```

Check it:

```bash
bin/jarvis-voice say "Good evening, sir. Diagnostics are complete."
```

**2. Jarvis app.** Builds, signs with your Apple Development identity when you have one
(so the Accessibility grant survives rebuilds; otherwise ad-hoc), and installs to
`~/Applications/Jarvis.app`:

```bash
jarvis/build.sh --install
```

```bash
open ~/Applications/Jarvis.app
```

Then grant Accessibility (System Settings → Privacy & Security → Accessibility → Jarvis)
and switch on **Open at Login** in its menu. Jarvis needs Accessibility only to read
Skydive's panel and to press Esc in Skydive. It asks for nothing else unless you switch on
**Stop When I Talk (headphones)**, when macOS asks for the Microphone.

**3. Skydive.** Paste the block from `skydive/custom-instructions.md` into ChatGPT →
Settings → Integrations → Skydive → Custom instructions, then restart Skydive.

## Using it

| Do | How |
|---|---|
| Make Jarvis say something | **⌃⌥J**, type, **Return** (or menu → Speak Text…) |
| Stop speaking | **⌃⌥.** or menu → Stop Speaking |
| Have it stop when you talk | menu → Stop When I Talk (headphones) |
| Hear the last line again | menu → Replay Last |
| Switch voice | menu → Jarvis Voice → George / Daniel (Play Sample to hear it) |
| Move or hide the speak bar | menu → Speak Bar Position |
| Pause everything | menu → Pause Monitoring |
| Tell Skydive to be quiet | say "quiet"; it presses ⌃⌥. and stops speaking until asked |

Command line:

```bash
bin/jarvis-voice status
```

```bash
bin/jarvis-voice voice bm_daniel
```

```bash
bin/jarvis-voice say --dry-run "**Done.** Report saved to /Users/me/reports/today.txt"
```

Logs: `~/Library/Logs/Jarvis/jarvis.log` (Jarvis) and `.state/jarvis-voice.log` (engine).

## Privacy

- Speech is generated on the Mac. Nothing is sent to any service.
- With **Stop When I Talk** on, the microphone is open only while Jarvis is speaking or waiting for
  you to finish. Sound is examined in memory and never saved or sent. The log keeps timings and
  sound levels, which show when someone talked and for how long.
- Skydive's task text is read only to compare it with "Listening"; it is never stored or
  logged. Logs record states, timings and character counts, not content.
- ElevenLabs support exists in the engine but is **off and unconfigured**. If ever
  enabled (`--cloud`, `[hook] allow_cloud`), the spoken text would be sent to ElevenLabs
  and use credits; a Keychain-stored key is required. See `jarvis-voice.example.toml`.

## Limits

- Skydive speaks only when it follows its custom instructions; it can be told to stay
  quiet and will honour that across restarts.
- Pacing depends on Skydive waiting for the "speaking" badge; the queue alone guarantees
  no overlap.
- Over speakers, Skydive can hear Jarvis and may react; headphones avoid it.
- Skydive's panel structure and the word "Listening" are observed, not documented, and
  are English-only. A Skydive update can change them; Jarvis then falls back and says so.
- Stopping uses Esc twice, which ends the Skydive session (not just listening). It can't
  work on a locked screen; with default display sleep, auto-stop fires well before the
  lock. ChatGPT keeps the Mac awake while it runs.

In testing, the Esc-twice stop worked in 17 of 18 valid trials; the one miss was while
the user was typing into Skydive's own text box (auto-stop only acts when you're away).
See `TESTING.md` for how to run the checks yourself.

## Project layout

```
jarvis/Jarvis.swift              the menu bar app (watcher, reminder, auto-stop, speak bar)
jarvis/main.swift                app entry point and command-line modes
jarvis/VoiceOut.swift            the reply queue: one at a time, stop, hold
jarvis/BargeIn.swift             Stop When I Talk (with Microphone.swift, SpeechDetector.swift)
jarvis/build.sh                  build, sign, --install
jarvis/probe/                    research probes: activity recorder, accessibility walker, scorer
jarvis/trials/esc-trials.sh      repeatable stop trials
bin/jarvis-voice                 voice engine launcher (no install needed)
src/jarvis_voice/                engine: backends, speech clean-up, config, CLI, Stop-hook adapter
tts/neural_say.py                Kokoro voice: one-shot, streaming and warm-server modes
skydive/custom-instructions.md   what to paste into Skydive
hooks/hooks.example.json         Codex Stop-hook example (probe mode; unverified for Skydive)
docs/                            app guide
tests/                           offline unit tests (network blocked); tests/swift/ for the app
```

## Development

```bash
PYTHONPATH=src python3 -m unittest discover -s tests
```

```bash
tests/swift/run.sh
```

```bash
jarvis/build/Jarvis.app/Contents/MacOS/Jarvis --status
```

`--status` is read-only. Development flags (override saved settings for one run):
`--remind-after S`, `--no-auto-stop`, `--no-speak`, `--no-panel`, `--barge-in`, `--test-stop`.

## Not affiliated

Not affiliated with OpenAI or Marvel. "JARVIS" here describes a style: a calm British
butler-engineer voice and manner. It does not use film dialogue or imitate any actor.

## Licence

MIT. See `LICENSE`.
