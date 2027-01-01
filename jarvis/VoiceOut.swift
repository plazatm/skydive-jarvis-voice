import Foundation

/// Speaks through the project's voice engine (bin/jarvis-voice: local neural voice, warm
/// and streaming), one utterance at a time. Local only: never passes --cloud.
/// Main thread only.
final class VoiceOut {
    /// One spoken item: text through the engine, or a saved audio file.
    enum Item { case text(String, Int), file(URL) }

    let command: String
    private var current: Process?
    private var stopper: Process?
    private var queue: [Item] = []
    private(set) var lastText: String?
    /// What is typed in the speak bar but not yet submitted.
    var draft: () -> String = { "" }
    /// The draft as it was when the user talked over Jarvis: it can't be an answer to them, however
    /// it goes on. Nil if the bar was empty, or once this text has been replaced.
    private var staleDraft: String?
    /// True while the user is talking: new replies wait instead of starting.
    private(set) var held = false
    /// Called on the main thread whenever speaking starts/stops or the queue changes.
    var onChange: ((_ speaking: Bool, _ waiting: Int) -> Void)?
    var isSpeaking: Bool { current != nil || !queue.isEmpty }
    var waiting: Int { queue.count }

    init(command: String) { self.command = command }

    /// Queues the text. It plays after anything already speaking finishes, so replies never
    /// talk over each other or cut each other off.
    func say(_ text: String, maxChars: Int = 0) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lastText = t
        enqueue(.text(t, maxChars))
    }

    /// Call when the speak bar opens and whenever its text changes. Text that no longer begins with
    /// at least half of the stale draft has replaced it; less change than that is a correction.
    func draftChanged(to text: String) {
        guard let stale = staleDraft else { return }
        if stale.commonPrefix(with: text).count * 2 < stale.count { staleDraft = nil }
    }

    /// Speaks the text typed in the speak bar, unless it is stale.
    func submitDraft(_ text: String, maxChars: Int = 0) {
        draftChanged(to: text)
        if staleDraft != nil {
            staleDraft = nil
            Log.write("dropped a reply typed before the interruption (\(text.count) chars)")
        } else {
            say(text, maxChars: maxChars)
        }
    }

    /// Queues a saved audio file (the greeting).
    func play(_ file: URL) { enqueue(.file(file)) }

    /// Silences everything: the current item, anything waiting, and replies started outside
    /// the app (the Stop hook).
    func stop() {
        let dropped = queue.count
        queue.removeAll()
        if let p = current {
            current = nil
            if p.isRunning { p.terminate() }   // the engine stops its player and the voice generator
        }
        if dropped > 0 { Log.write("stopped speaking; dropped \(dropped) waiting") }
        stopOtherReplies()
        notify()
    }

    /// The user started talking over Jarvis: silence it and keep it silent until `release()`.
    func interrupt() {
        let text = draft()
        staleDraft = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        held = true
        Log.write("interrupted by speech")
        stop()
    }

    /// The user finished talking.
    func release() {
        guard held else { return }
        held = false
        next()
    }

    private func enqueue(_ item: Item) {
        queue.append(item)
        if current == nil && stopper == nil && !held { next() } else {
            Log.write("queued (\(queue.count) waiting)")
            notify()
        }
    }

    /// Runs `jarvis-voice stop`. It silences every reply that has started, so the next one
    /// must not start until it has finished.
    private func stopOtherReplies() {
        guard stopper == nil, FileManager.default.isExecutableFile(atPath: command) else { return }
        let p = process(command, ["stop"])
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async { self?.stopperFinished(proc) }
        }
        do { try p.run(); stopper = p }
        catch { Log.write("stop failed: \(error.localizedDescription)"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.stopper === p else { return }
            Log.write("stop timed out")
            p.terminate()
            self.stopperFinished(p)
        }
    }

    private func stopperFinished(_ p: Process) {
        guard stopper === p else { return }
        stopper = nil
        next()
    }

    private func next() {
        guard current == nil, stopper == nil, !held, !queue.isEmpty else { notify(); return }
        let item = queue.removeFirst()
        let p: Process
        switch item {
        case .text(let t, let maxChars):
            if FileManager.default.isExecutableFile(atPath: command) {
                p = process(command, ["say"] + (maxChars > 0 ? ["--max-chars", String(maxChars)] : []) + ["--", t])
            } else {
                // Project drive not mounted: built-in British voice, directly.
                p = process("/usr/bin/say", ["-v", "Daniel", "-r", "180", t])
            }
            Log.write("speaking (\(t.count) chars)")
        case .file(let url):
            p = process("/usr/bin/afplay", [url.path])
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, self.current === proc else { return }
                self.current = nil
                self.next()
            }
        }
        do { try p.run(); current = p }
        catch { Log.write("speak failed: \(error.localizedDescription)"); current = nil; next(); return }
        notify()
    }

    private func process(_ path: String, _ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        return p
    }

    private func notify() {
        let speaking = isSpeaking, waiting = queue.count
        DispatchQueue.main.async { self.onChange?(speaking, waiting) }
    }
}
