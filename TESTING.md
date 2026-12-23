# Testing

## Offline checks (no permissions needed)

Unit tests for the voice engine. The network is blocked inside the tests, so nothing is
sent anywhere:

```bash
PYTHONPATH=src python3 -m unittest discover -s tests
```

Preview how a reply will be cleaned up for speech, without playing it:

```bash
bin/jarvis-voice say --dry-run "**Done.** Report saved to ~/Documents/reports/today.txt"
```

Build the app and print what it currently sees. `--status` is read-only:

```bash
jarvis/build.sh
```

```bash
jarvis/build/Jarvis.app/Contents/MacOS/Jarvis --status
```

The app's reply queue, speech detector and barge-in, with a fake engine and generated sound
(no microphone, nothing audible):

```bash
tests/swift/run.sh
```

## Live checks (Skydive running)

1. **Voice.** `bin/jarvis-voice say "Good evening, sir."` should play in George's voice
   within about a second (the first run loads the model).
2. **Speak bar.** Press ⌃⌥J, type a line, press Return. The bar closes, focus returns to
   the app you were in, and the "Jarvis speaking…" badge shows until speech ends.
   Submit two lines quickly: the second waits for the first.
3. **Greeting.** Start Skydive. You should hear the greeting before its microphone opens.
4. **Reminder.** Run Jarvis with a short timer, start Skydive, and leave it listening:

   ```bash
   jarvis/build/Jarvis.app/Contents/MacOS/Jarvis --remind-after 60 --no-auto-stop
   ```

   The reminder appears after a minute of Skydive doing nothing, and closes when Skydive
   starts working.
5. **Stop.** With Accessibility granted, start Skydive listening and run the stop trials.
   Each trial waits for Skydive to be listening, counts down 8 s so you can set up the
   starting state (another app in front, Skydive in front, full screen…), stops it, and
   records the result to `recordings/esc-trials.tsv`:

   ```bash
   jarvis/trials/esc-trials.sh 5 "other app in front, idle"
   ```

   Don't type into Skydive's text box during a trial; that is the one known way an Esc
   gets swallowed. Auto-stop only acts when you've been away from the keyboard and
   mouse, so this doesn't happen in normal use.

## Barge-in checks (mostly not done)

So far, in one session with a Bluetooth headset, Skydive heard tries 1 and 2 of check 1, and one
reply with quiet background noise played to its end. Nothing else below has been done.

Barge-in is off until you switch on **Stop When I Talk (headphones)** in the menu, which is
also when macOS asks for the microphone. Do these in order, wearing headphones, and stop at
the first failure:

1. **Skydive still hears you.** With Jarvis speaking, talk to Skydive 20 times. It must catch
   the first words every time.
2. **Stops promptly.** Speech ends within 250 ms of you starting to talk, 19 times in 20.
3. **No false stops.** Ten minutes of replies in silence: none. Ten minutes with typing and
   coughing: at most one. Then, without talking, ten long replies each with: a tap running,
   plates and cutlery, microwave beeps, cupboard doors, and a fan already running. At most one stop
   in each ten. Repeat check 2 with the tap and the fan on.
4. **No stale replies, no lost answers.** Interrupt while Skydive is typing its next reply: it
   isn't spoken. Ask "what is two plus two?" while Jarvis is speaking: "Four." is.
5. **Devices.** Wired headphones, then AirPods, including connecting one mid-reply. If the
   menu says "not playing through headphones" when you are, start with `--assume-headphones`.

If Jarvis is slow to stop, or doesn't, look for `speech over Jarvis` or `no speech over Jarvis` in
`~/Library/Logs/Jarvis/jarvis.log`. A loudest voice below the level needed means the microphone is
too quiet or the room too loud; `ignored noise` was heard and rejected; `quiet again` is how long
Jarvis was held silent. The log can't tell a voice from a noise that passed for one, so note what
was happening at each stop. A late first sound means it opened late; a gap well over 100 ms means
the app was busy.

## Known gaps

- A reply counts as stale only if some of it was in the bar when Jarvis noticed you talking. One
  Skydive had thought of but not begun to type is spoken; an answer already typed or queued when
  Jarvis notices you late is lost.
- A blender or fan switched on mid-reply, a rung pan, a thud or heavy chopping can still stop
  Jarvis, and so can a radio or television. A single short word ("stop") may be missed: use ⌃⌥.
- A second of sound that varies by less than 6 dB is taken for a machine. One long held note, or a
  microphone that evens out loudness very strongly, can end an interruption early and let the next
  reply start over you.
- An interrupted draft counts as replaced once less than half of its beginning is left. An answer
  pasted over it that begins the same way is still dropped; an old reply mostly retyped is spoken.
- The microphone can be slow to open. In the one live session, on a Bluetooth headset, its first
  sound arrived about 3.2 seconds after opening in every logged reply, and Jarvis can't notice you
  before then. The cause hasn't been found, and whether ⌃⌥. is slower during that time hasn't
  been checked.
- If you are already talking when Jarvis starts a reply, it takes a little longer to notice.
- If you talk for 30 seconds without a pause, Jarvis takes it for background noise. A reply that was
  waiting then starts over you, and is lost when Jarvis notices you again.
- Barge-in recognises that someone is talking, not that it is you. It doesn't cover replies
  started by the Stop hook, which only ⌃⌥. stops.
- Skydive's panel layout and the word "Listening" are observed, not documented, and
  English-only. After a Skydive update, re-run check 4.
- Tested on one Mac so far; other display layouts and macOS versions are untested.
- The Codex `Stop` hook example (`hooks/hooks.example.json`) is unverified for Skydive.
