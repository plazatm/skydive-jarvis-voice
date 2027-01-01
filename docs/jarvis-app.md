# Jarvis (menu bar app)

Formerly "Jarvis Sentinel"; renamed and merged with the speaker on 2026-12-15.

A small native macOS app that notices when Skydive has been listening while idle and
shows a quiet reminder next to Skydive's overlay. Skydive has no idle timeout, and
OpenAI documents that background listening counts toward usage even in silence.

**Status (2026-12-15):** menu bar app. Reminder and panel-based idle tested live; stop
tested 17 of 18 valid attempts. Auto-stop is **on by default** (approved after Test 5)
and only acts when Skydive is idle *and* you're away from the keyboard and mouse.

## Install and use

```bash
jarvis/build.sh --install
```

This builds the app and copies it to `~/Applications/Jarvis.app` (quitting a
running copy first). Open it once from there:

```bash
open ~/Applications/Jarvis.app
```

A waveform icon appears in the menu bar:

| Icon | Meaning |
|---|---|
| ◯ waveform (outline) | Skydive not listening |
| ● waveform (filled) | Skydive listening, idle |
| waveform with magnifier | Skydive working |
| waveform with slash | Monitoring paused |

The menu shows Skydive's state (never its task text) and has: **Stop Skydive Now**,
**Pause/Resume Monitoring**, **Remind After** (1–30 min), **Auto-Stop When I'm Away**
(on/off), **Auto-Stop After** (5–60 min, never shorter than the reminder), **Speak
Reminder**, **Greet When Skydive Starts** (on by default), **Stop When I Talk (headphones)** (off by default; asks for the Microphone the first time), **Jarvis Voice** (George / Daniel, Play Sample), **Open at Login**, **Show Log**, **Quit**. Choices are saved and kept across
restarts. Starting Skydive itself isn't possible from outside (no supported way); start
it as usual.

If Accessibility isn't granted, the menu says so and offers **Open Accessibility
Settings…** (it only opens the page; you switch the app on yourself). Builds are signed with
your Apple Development identity, so the grant survives rebuilds (ad-hoc fallback if
that identity is missing).

## Greeting

When Skydive starts, Jarvis says "Good morning / afternoon / evening, sir." from saved
audio (rendered once per voice into `~/Library/Caches/Jarvis/`, so it plays instantly). It speaks while Skydive is still **connecting** (a 4–6 s stage before its
microphone opens), so the greeting is over before Skydive starts listening and can't
trigger it. Once per start; switch off with **Greet When Skydive Starts** in the menu.
If a start is too quick to catch the connecting stage, there's simply no greeting.

## Speak bar (how Skydive and you make Jarvis talk)

| Action | How |
|---|---|
| Open the speak bar | **⌃⌥J**, or menu → **Speak Text…**. If the bar is already open, ⌃⌥J closes it, or empties it when **Stop When I Talk** is on |
| Speak | type, then **Return** (the bar closes itself; focus never leaves your app) |
| Close without speaking | **Esc** |
| Stop speaking | **⌃⌥.**, or menu → **Stop Speaking** (also clears anything queued) |
| Say it again | menu → **Replay Last** |
| Several replies in a row | queued: each plays in full, in order; nothing is cut off |
| While speaking | a **"Jarvis speaking…"** badge (with "(n more)" when queued) sits just above the bar's spot; Skydive is told to wait for it to disappear |
| Left open by mistake | the bar closes itself after 20 s with nothing typed |
| Where it appears | menu → **Speak Bar Position**: Bottom Left (default), Bottom Right, Top Center, or Hidden (experimental: invisible but still takes typing; Skydive can't see it, so it may get confused) |

The bar is small (380×44) and appears on the screen you're working on.

The bar is a non-activating panel: it takes typing without bringing Jarvis to the front,
so whatever you (or Skydive) were using stays active. Its text field is labelled "Message
to speak" for accessibility; accessibility "confirm" also speaks. Hotkeys use the
standard Carbon hotkey API and need no permission. Speech goes through
`bin/jarvis-voice` (local neural voice, streamed sentence by sentence; first audio in
about 0.5–0.75 s when warm). Never sent to ElevenLabs from here.

## Development runs

Read-only check of what Jarvis sees (changes nothing, sends no keys):

```bash
jarvis/build/Jarvis.app/Contents/MacOS/Jarvis --status
```

Run from a terminal (Ctrl-C to quit; flags override saved choices for that run only):

```bash
jarvis/build/Jarvis.app/Contents/MacOS/Jarvis --remind-after 60 --no-speak
```

Only one copy runs at a time; a second launch exits.

Log: `~/Library/Logs/Jarvis/jarvis.log` (state changes, reminders, stops).
Quit an `open`-launched copy with `pkill -x Jarvis`.

| Flag | Default | Meaning |
|---|---|---|
| `--remind-after S` | 300 | Show the reminder after S seconds idle while listening |
| `--snooze S` | 900 | "Keep listening" hides the reminder for S seconds |
| `--no-speak` | speaks | Don't say "Skydive is still listening, sir." (once per reminder) |
| `--barge-in` / `--no-barge-in` | **off** | Stop speaking when you talk, through headphones (needs Microphone, which only the menu item asks for) |
| `--assume-headphones` | | For headphones that macOS doesn't report as headphones. Only affects Stop When I Talk |
| `--speak-command PATH` | project's `bin/jarvis-voice` (recorded at build) | Voice for the reminder line; if missing (drive not mounted) it uses macOS `say -v Daniel` directly |
| `--auto-stop` / `--no-auto-stop` | **on** | When on, it only counts down when Skydive has been idle *and* the keyboard and mouse have been idle for `--stop-after` (you've walked away) |
| `--stop-after S`, `--countdown S` | 600, 30 | Auto-stop timing, only with `--auto-stop` |
| `--status` | | Print detection state and exit |
| `--no-panel` | | Ignore Skydive's panel and use the fallbacks (for testing them) |
| `--test-stop` | | Try one stop now and print the result (used by Test 5) |

The spoken line always uses the local macOS voice (`jarvis-voice say` without
`--cloud`), so nothing goes to ElevenLabs.

## How it works

**Reading Skydive's panel.** With Accessibility permission, Jarvis reads Skydive's
"Skydive Launcher" panel every second through the public macOS accessibility interface:
button labels ("Speak to Skydive", "Cancel voice connection", "Mute microphone",
"Expand voice input") and whether the pill button's value is exactly "Listening". The
pill shows task text while Skydive works; Jarvis compares it with "Listening" and
discards it, never storing or logging it. It never clicks or changes anything there.
The structure is observed, not documented by OpenAI.

**Detecting listening.** From the panel: listening when the pill or the mute button is
present. Fallback when the panel can't be read: "Skydive is running and macOS's
screen-capture service (`com.apple.replayd`, which carries Skydive's mic audio) is
capturing input", from public CoreAudio process objects.

**Idle.** From the panel: time since Skydive last showed it was working (pill not
reading "Listening"), or since listening started. Your own keyboard and mouse use
doesn't count, so the reminder appears even while you work. If Skydive starts working
while the reminder is up, the reminder closes. Fallback when the panel can't be read
(no Accessibility, or the panel changed): keyboard/mouse idle as before, and the
reminder says so. Status shows which source is in use (`--status`, "idle source").

**Placement.** The reminder is a borderless, non-activating panel at a level above
Skydive's overlay. It sits below the smallest Skydive window on layers 103–104
(Skydive's small panel), else above it, else top-right of the main screen. Window
titles aren't visible without Screen Recording, so the anchor is chosen by layer and
size only.

**Staying put.** Once shown, the reminder stays while you're idle. When you become
active it keeps showing (and cancels any countdown), stays while the pointer is over
it, and fades after 30 s of activity without using it.

**Stopping.** "Stop Skydive" uses Skydive's documented control, Esc twice within one
second: activate Skydive, confirm it is frontmost, press Esc, wait 0.25 s, re-confirm
focus, press Esc, then wait up to 3 s for capture to end and return focus to the
previous app. It never sends a key unless Skydive is in front. Needs Accessibility;
without it the button is hidden and the reminder
says why.

## Limits

- **The panel signal is undocumented** and English-specific: a Skydive update or a
  different language can break it. Jarvis then falls back to keyboard/mouse idle.
- **Very short requests** can finish between two 2-second checks and go unseen, so the
  reminder can come slightly early. Unexplained short pill states count as activity.
- **Without Accessibility**, the panel can't be read and Jarvis uses the fallbacks.
- **Locked screen:** Skydive keeps listening through a lock; its panel can't be read
  then (fallbacks apply) and a stop is not expected to work. With this Mac's settings
  (display sleep 30 min, lock 5 min later) the default reminder and auto-stop times act
  well before the lock. ChatGPT also prevents system sleep while it runs.
- **The listening fallback can be fooled** by another app capturing the mic through
  replayd while Skydive is open.
- **Placement is heuristic.** Skydive's small panels move and resize (509×116,
  509×157, 509×191, 397×166 seen), and a layer 103 or 105 icon sometimes appears.
  Layer numbers are observed, not documented, and may change with Skydive updates.
- **Esc twice ends the whole Skydive session**, not just listening. Selecting the
  waveform stops only listening, but there is no supported way to do that from
  outside.
- **Activating Skydive** may bring its main window forward briefly.
- **Stop reliability is unmeasured** beyond one success. Background key delivery to
  Skydive (without bringing it to the front) was tried and ignored.
- **Ad-hoc signature:** after a rebuild, macOS may need the Accessibility grant
  switched off and on again.
- **Usage saved is not observable** from outside; it rests on OpenAI's statement.

## Activity probe (research tool)

`jarvis/probe/activity.swift` records Skydive's CPU, window changes, audio output
and synthetic input every 0.5 s while Skydive listens, with labelled phases and
key-press marks. Build with `jarvis/probe/build.sh`; usage:
`activity --schedule quiet:60,speech:60,request:90,quiet:60 --condition "silent room" --tsv s1.tsv`. Recordings go wherever you run it; `recordings/` is
git-ignored for that purpose.
