// Offline tests for the app's queue, speech detector and barge-in. A shell script stands in
// for the voice engine and generated samples for the microphone: no sound in or out.
import Foundation

enum Log {
    static var lines: [String] = []
    static func write(_ message: String) { lines.append(message) }
}

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("  FAILED line \(line): \(what)") }
}
func test(_ name: String, _ body: () throws -> Void) {
    let before = failures
    do { try body() } catch { failures += 1; print("  threw \(error)") }
    print("\(failures == before ? "ok  " : "FAIL") \(name)")
}
func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
@discardableResult func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end { if condition() { return true }; spin(0.01) }
    return condition()
}

/// Records what it was asked to do. "long…" speaks until stopped; anything else is brief.
final class FakeEngine {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-test-\(UUID().uuidString)")
    var path: String { dir.appendingPathComponent("engine").path }
    init() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        log="$(dirname "$0")/log"
        if [ "$1" = stop ]; then
          echo "stop begin" >> "$log"; sleep 0.2; echo "stop end" >> "$log"; exit 0
        fi
        for text; do :; done
        trap 'echo "killed $text" >> "$log"; exit 143' TERM
        echo "say $text" >> "$log"
        case "$text" in long*) while :; do sleep 0.02; done ;; *) sleep 0.05 ;; esac
        echo "end $text" >> "$log"
        """
        try script.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }
    var log: [String] {
        ((try? String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }
    deinit { try? FileManager.default.removeItem(at: dir) }
}

final class FakeMicrophone: SpeechMicrophone {
    var onSamples: (([Float], Double) -> Void)?
    var starts = 0
    var refuses = false
    var isOpen: Bool { onSamples != nil }
    func start(_ onSamples: @escaping ([Float], Double) -> Void) throws {
        starts += 1
        if refuses { throw NSError(domain: "test", code: 1) }
        self.onSamples = onSamples
    }
    func stop() { onSamples = nil }
    func hear(_ samples: [Float]) { onSamples?(samples, 48000) }
}

// MARK: Generated sound

func sound(_ seconds: Double, rate: Double = 48000, _ f: (Double) -> Double) -> [Float] {
    (0..<Int(seconds * rate)).map { Float(f(Double($0) / rate)) }
}
struct Noise { var x: UInt64 = 42; mutating func next() -> Double { x = x &* 6364136223846793005 &+ 1442695040888963407; return Double(x >> 33) / Double(1 << 30) - 1 } }
var noise = Noise()
func quiet(_ seconds: Double, rate: Double = 48000) -> [Float] { sound(seconds, rate: rate) { _ in 0.0005 * noise.next() } }
func hiss(_ seconds: Double) -> [Float] { sound(seconds) { _ in 0.3 * noise.next() } }
/// A gliding pitch with harmonics, swelling about four times a second as syllables do.
func voiceSound(_ seconds: Double, pitch: Double = 130, rate: Double = 48000, level: Double = 0.2,
                swell: Double = 0.7) -> [Float] {
    var phase = 0.0
    return sound(seconds, rate: rate) { t in
        phase += 2 * .pi * pitch * (1 + 0.08 * sin(2 * .pi * 1.3 * t)) / rate
        let syllable = 1 - swell + swell * abs(cos(2 * .pi * 2 * t))
        return level * syllable * (sin(phase) + 0.6 * sin(2 * phase) + 0.4 * sin(3 * phase) + 0.2 * sin(5 * phase)) / 2
            + 0.0005 * noise.next()
    }
}
func typing(_ seconds: Double) -> [Float] {
    sound(seconds) { t in
        let sinceKey = t.truncatingRemainder(dividingBy: 0.11)
        return sinceKey < 0.012 ? 0.6 * noise.next() * exp(-sinceKey * 250) : 0.0005 * noise.next()
    }
}

// MARK: Queue

test("replies play in order without overlapping") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path)
    v.say("a"); v.say("b"); v.say("c")
    waitFor { e.log.contains("end c") }
    check(e.log == ["say a", "end a", "say b", "end b", "say c", "end c"], "\(e.log)")
}
test("stop silences the current reply, drops the rest, and reaches other processes") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path)
    v.say("long one"); v.say("b"); v.say("c")
    waitFor { e.log.contains("say long one") }
    v.stop()
    check(!v.isSpeaking && v.waiting == 0, "queue emptied at once")
    waitFor { e.log.contains("killed long one") && e.log.contains("stop end") }
    spin(0.3)
    check(e.log.contains("killed long one"), "current reply killed")
    check(!e.log.contains("say b") && !e.log.contains("say c"), "\(e.log)")
}
test("a reply queued right after a stop waits for the stop, then plays") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path)
    v.say("long one")
    waitFor { e.log.contains("say long one") }
    v.stop(); v.say("next")
    waitFor { e.log.contains("end next") }
    let stopEnd = e.log.firstIndex(of: "stop end") ?? .max, next = e.log.firstIndex(of: "say next") ?? -1
    check(stopEnd < next, "\(e.log)")
}
test("replies wait while the user talks and play afterwards") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path)
    v.say("long one")
    waitFor { e.log.contains("say long one") }
    v.interrupt(); v.say("answer")
    waitFor { e.log.contains("stop end") }
    spin(0.3)
    check(!e.log.contains("say answer"), "held while talking")
    v.release()
    check(waitFor { e.log.contains("end answer") }, "played after")
}
test("a very short interruption still waits for the stop to finish") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path)
    v.say("long one")
    waitFor { e.log.contains("say long one") }
    v.interrupt(); v.say("answer"); v.release()
    waitFor { e.log.contains("end answer") }
    let stopEnd = e.log.firstIndex(of: "stop end") ?? .max, answer = e.log.firstIndex(of: "say answer") ?? -1
    check(stopEnd < answer, "\(e.log)")
}
/// Stands in for the speak bar.
final class FakeBar {
    var text = ""
    let v: VoiceOut
    init(_ v: VoiceOut) { self.v = v; v.draft = { [unowned self] in text } }
    func open() { edit("") }
    func edit(_ new: String) { text = new; v.draftChanged(to: new) }
    func type(_ new: String) { for c in new { edit(text + String(c)) } }
    /// Select all, then type over it: the bar is never empty.
    func replace(with new: String) { edit(String(new.first!)); type(String(new.dropFirst())) }
    func submit() { let t = text; text = ""; v.submitDraft(t) }
}
test("an answer typed after the interruption is spoken, even if the bar was already open") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path), bar = FakeBar(v)
    v.say("long one"); waitFor { e.log.contains("say long one") }
    bar.open()
    v.interrupt()
    bar.text = "Four."; bar.submit()
    v.release()
    check(waitFor { e.log.contains("end Four.") }, "\(e.log)")
}
test("a reply already being typed when the user interrupts is dropped, and only that one") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path), bar = FakeBar(v)
    v.say("long one"); waitFor { e.log.contains("say long one") }
    bar.open(); bar.text = "sta"
    v.interrupt(); v.release()
    bar.text = "stale"; bar.submit()
    bar.open(); bar.text = "fresh"; bar.submit()
    waitFor { e.log.contains("end fresh") }
    check(!e.log.contains("say stale") && e.log.contains("end fresh"), "\(e.log)")
}
/// Speaks what is submitted after `edits` are made to a draft the user has talked over.
func spoken(_ draft: String, _ edits: (FakeBar) -> Void) throws -> [String] {
    let e = try FakeEngine(), v = VoiceOut(command: e.path), bar = FakeBar(v)
    bar.open(); bar.type(draft)
    v.interrupt(); v.release()
    edits(bar); bar.submit()
    v.say("last"); waitFor { e.log.contains("end last") }
    return e.log.filter { $0.hasPrefix("say ") && $0 != "say last" }.map { String($0.dropFirst(4)) }
}
test("a stale draft that is replaced while the bar stays open does not taint the answer") {
    for (how, edits) in [
        ("typed over", { $0.replace(with: "It is four, sir.") }),
        ("set at once", { $0.edit("It is four, sir.") }),
        ("set without a change notice", { $0.text = "It is four, sir." }),
        ("cleared first", { $0.edit(""); $0.type("It is four, sir.") }),
        ("closed and reopened", { $0.open(); $0.type("It is four, sir.") }),
    ] as [(String, (FakeBar) -> Void)] {
        let got = try spoken("It has been saved to your desktop") { edits($0) }
        check(got == ["It is four, sir."], "\(how): \(got)")
    }
}
test("a stale draft that is finished or corrected is still dropped") {
    for (how, edits) in [
        ("finished", { $0.type("top, sir.") }),
        ("corrected", { $0.edit("It has been saved to your de"); $0.type("sktop, sir.") }),
    ] as [(String, (FakeBar) -> Void)] {
        let got = try spoken("It has been saved to your desk") { edits($0) }
        check(got.isEmpty, "\(how): \(got)")
    }
}
test("a replacement that is itself talked over is dropped") {
    let got = try spoken("It has been saved") { bar in
        bar.replace(with: "Four"); bar.v.interrupt(); bar.v.release(); bar.type(", sir.")
    }
    check(got.isEmpty, "\(got)")
}
test("the latest interruption decides whether a draft is stale") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path), bar = FakeBar(v)
    bar.open()
    v.interrupt(); v.release()
    bar.text = "typed between"
    v.interrupt(); v.release()
    bar.submit(); spin(0.5)
    check(!e.log.contains("say typed between"), "\(e.log)")
}
test("a manual stop does not discard text being typed") {
    let e = try FakeEngine(), v = VoiceOut(command: e.path), bar = FakeBar(v)
    bar.open(); bar.text = "typed"
    v.stop()
    bar.submit()
    check(waitFor { e.log.contains("end typed") }, "\(e.log)")
}

// MARK: Speech detector

func events(_ samples: [Float], rate: Double = 48000, _ d: inout SpeechDetector) -> [SpeechDetector.Event] {
    stride(from: 0, to: samples.count, by: 1024).flatMap {
        d.process(Array(samples[$0..<min($0 + 1024, samples.count)]), sampleRate: rate)
    }
}
test("detects one stretch of speech at common pitches and sample rates") {
    for rate in [16000.0, 24000, 44100, 48000] {
        for pitch in [95.0, 130, 210, 280] {
            var d = SpeechDetector()
            let got = events(quiet(0.5, rate: rate) + voiceSound(2, pitch: pitch, rate: rate) + quiet(1.2, rate: rate), rate: rate, &d)
            check(got == [.started, .ended], "\(Int(pitch)) Hz at \(Int(rate)): \(got)")
        }
    }
}
test("detects speech within 200 ms") {
    var d = SpeechDetector()
    _ = events(quiet(0.5), &d)
    check(events(voiceSound(0.2), &d) == [.started], "started")
}
test("ignores silence, hiss, typing and a brief blip") {
    for (name, samples) in [("silence", quiet(5)), ("hiss", hiss(3)), ("typing", typing(5)), ("blip", quiet(0.5) + voiceSound(0.06) + quiet(1))] {
        var d = SpeechDetector()
        let got = events(samples, &d)
        check(got.isEmpty, "\(name): \(got)")
    }
}
test("a pause between words does not end speech") {
    var d = SpeechDetector()
    let got = events(voiceSound(0.6) + quiet(0.5) + voiceSound(0.6), &d)
    check(got == [.started], "\(got)")
}
func mix(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 + $1 } }
func every(_ gap: Double, _ seconds: Double, _ f: (Double) -> Double) -> [Float] {
    sound(seconds) { f($0.truncatingRemainder(dividingBy: gap)) + 0.0005 * noise.next() }
}
func tone(_ f: Double, _ t: Double) -> Double { sin(2 * .pi * f * t) }
/// An extractor fan: a steady motor note in rushing air.
func machine(_ seconds: Double) -> [Float] {
    sound(seconds) { t in
        let low = tone(180, t) + 0.8 * tone(360, t)
        let high = 0.7 * tone(540, t) + 0.6 * tone(720, t)
        return 0.05 * (low + high) + 0.02 * noise.next()
    }
}
test("ignores beeps, ringing metal and thuds") {
    let sounds: [(String, [Float])] = [
        ("beep", every(1, 5) { $0 < 0.5 ? 0.3 * tone(2000, $0) : 0 }),
        ("chime", every(1, 5) { $0 < 0.5 ? 0.2 * tone(880, $0) + 0.1 * tone(1320, $0) : 0 }),
        ("glass", every(1.2, 5) { 0.4 * tone(1870, $0) * exp(-$0 * 3) }),
        ("pan", every(1.2, 5) { (0.2 * tone(1130, $0) + 0.2 * tone(1790, $0) + 0.1 * tone(2610, $0)) * exp(-$0 * 4) }),
        ("thud", every(1, 5) { 0.6 * tone(110, $0) * exp(-$0 * 8) }),
    ]
    for (name, samples) in sounds {
        var d = SpeechDetector()
        let got = events(quiet(0.5) + samples, &d)
        check(got.isEmpty, "\(name): \(got)")
        check(d.loudestNoise != nil, "\(name) noted as noise")
    }
}
test("a machine already running is ignored, and speech over it is not") {
    var d = SpeechDetector()
    check(events(machine(3), &d).isEmpty, "the machine")
    check(events(mix(machine(0.6), voiceSound(0.6, level: 0.6)), &d).first == .started, "speech over it")
}
test("a machine that starts mid-reply is let go within about a second") {
    var d = SpeechDetector()
    check(events(quiet(0.5) + machine(1.2), &d) == [.started, .ended], "started, then recognised")
    check(events(machine(3), &d).isEmpty, "not again")
}
test("clatter after speech does not keep Jarvis silent") {
    var d = SpeechDetector()
    let clatter = every(0.3, 2) { (0.3 * tone(2130, $0) + 0.3 * tone(3370, $0)) * exp(-$0 * 20) }
    check(events(quiet(0.5) + voiceSound(1) + clatter, &d) == [.started, .ended], "ended")
}
test("long speech is not mistaken for a machine") {
    var d = SpeechDetector()
    let got = events(quiet(0.5) + voiceSound(8), &d)
    check(got == [.started], "\(got)")
}
test("a fairly flat voice is kept, but one held note is let go as a machine") {
    var d = SpeechDetector()
    let flat = events(quiet(0.5) + voiceSound(4, swell: 0.6), &d)
    check(flat == [.started], "syllables 8 dB apart: \(flat)")
    d = SpeechDetector()
    let note = events(quiet(0.5) + voiceSound(1.2, swell: 0.1), &d)
    check(note == [.started, .ended], "a known limit: \(note)")
}
test("the start of the microphone's sound does not look like speech") {
    var d = SpeechDetector()
    check(events([Float](repeating: 0, count: 9600) + machine(2), &d).isEmpty, "silence, then a machine")
}

// MARK: Barge-in

struct Rig {
    let e: FakeEngine, v: VoiceOut, m = FakeMicrophone(), b: BargeIn
    final class Output { var headphones = true }
    let output = Output()
    init(enabled: Bool = true) throws {
        e = try FakeEngine(); v = VoiceOut(command: e.path)
        let output = output
        b = BargeIn(voice: v, microphone: m) { output.headphones }
        let barge = b
        v.onChange = { _, _ in barge.update() }
        if enabled { b.enabled = true }
    }
    func speakLong() { v.say("long one"); waitFor { e.log.contains("say long one") && (m.isOpen || !b.enabled) } }
}
test("off by default: the microphone never opens") {
    let r = try Rig(enabled: false)
    r.v.say("long one"); waitFor { r.e.log.contains("say long one") }; spin(0.1)
    check(r.m.starts == 0, "opened")
    r.v.stop(); spin(0.3)
}
test("the microphone is open only while Jarvis speaks") {
    let r = try Rig()
    spin(0.1); check(!r.m.isOpen, "closed before")
    r.v.say("short"); check(waitFor { r.m.isOpen }, "opened")
    check(waitFor { r.e.log.contains("end short") && !r.m.isOpen }, "closed after")
}
test("through speakers it stays off, and unplugging headphones closes it") {
    let r = try Rig(); r.output.headphones = false
    r.v.say("long one"); waitFor { r.e.log.contains("say long one") }; spin(0.1)
    check(r.m.starts == 0, "opened on speakers")
    r.output.headphones = true; r.b.update(); check(r.m.isOpen, "opened on headphones")
    r.output.headphones = false; r.b.update(); check(!r.m.isOpen, "closed on unplug")
    check(!r.e.log.contains("killed long one"), "still speaking")
    r.v.stop(); spin(0.3)
}
test("talking stops Jarvis, drops the queue, and holds new replies until quiet") {
    let r = try Rig(); r.speakLong(); r.v.say("queued")
    let bar = FakeBar(r.v)
    bar.open(); bar.text = "stale"
    r.m.hear(quiet(0.3) + voiceSound(0.5))
    check(waitFor { r.e.log.contains("killed long one") }, "stopped")
    bar.submit()
    bar.open(); bar.text = "answer"; bar.submit()
    spin(0.5)
    check(r.m.isOpen, "still listening for the end")
    check(!r.e.log.contains("say answer"), "held")
    r.m.hear(quiet(1))
    check(waitFor { r.e.log.contains("end answer") }, "answered")
    check(!r.e.log.contains("say queued") && !r.e.log.contains("say stale"), "\(r.e.log)")
    check(waitFor { !r.m.isOpen }, "closed")
}
test("switching it off, or losing the headphones, while held releases the hold") {
    for change in ["off", "speakers"] {
        let r = try Rig(); r.speakLong()
        r.m.hear(quiet(0.3) + voiceSound(0.5)); r.v.say("answer")
        check(r.v.held, "held")
        if change == "off" { r.b.enabled = false } else { r.output.headphones = false; r.b.update() }
        check(waitFor { r.e.log.contains("end answer") }, change)
    }
}
test("a hold never outlasts its limit, even if the microphone goes dead") {
    let r = try Rig(); r.speakLong()
    r.m.hear(quiet(0.3) + voiceSound(0.5)); r.v.say("answer")
    r.b.update(now: Date().addingTimeInterval(BargeIn.longestHold - 1)); check(r.v.held, "held before the limit")
    r.b.update(now: Date().addingTimeInterval(BargeIn.longestHold + 1)); check(!r.v.held, "released after it")
    check(waitFor { r.e.log.contains("end answer") }, "answered")
}
test("a microphone that won't open leaves Jarvis speaking and is not retried mid-reply") {
    let r = try Rig(); r.m.refuses = true
    r.v.say("long one"); waitFor { r.e.log.contains("say long one") }
    for _ in 0..<5 { r.b.update() }
    check(r.m.starts == 1, "tried \(r.m.starts) times")
    check(r.v.isSpeaking, "still speaking")
    r.v.stop(); spin(0.3)
}
test("a voice too quiet to stop Jarvis is logged with its level") {
    let r = try Rig(); r.speakLong()
    r.m.hear(quiet(0.3) + voiceSound(1, level: 0.004))
    check(!r.v.held, "not detected")
    r.v.stop(); waitFor { !r.m.isOpen }
    let line = Log.lines.last { $0.hasPrefix("no speech over Jarvis") } ?? ""
    check(line.contains("loudest voice -") && line.contains("needed -45 dB"), line)
}
test("the log never contains a reply, spoken or dropped") {
    for text in ["long one", "answer", "stale", "It has been", "typed between"] {
        check(!Log.lines.contains { $0.contains(text) }, text)
    }
}

print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
