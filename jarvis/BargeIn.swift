import Foundation

/// A source of microphone sound. Calls back on the main thread.
protocol SpeechMicrophone: AnyObject {
    func start(_ onSamples: @escaping ([Float], Double) -> Void) throws
    func stop()
}

/// Stops Jarvis when the user talks over it. Off unless switched on, and the microphone is
/// open only while Jarvis is speaking or waiting for the user to finish. Sound is examined
/// in memory and thrown away. Headphones only: through speakers Jarvis would hear, and
/// interrupt, itself. Main thread only.
final class BargeIn {
    var enabled = false { didSet { update() } }
    private(set) var listening = false

    private let voice: VoiceOut
    private let microphone: SpeechMicrophone
    private let onHeadphones: () -> Bool
    private var detector = SpeechDetector()
    private var heldSince: Date?
    private var failed = false
    private var session = 0
    private var detected = false
    private var openedAt = Date()
    private var lastSound: Date?
    private var firstSoundAfter: TimeInterval?
    private var longestGap: TimeInterval = 0
    static let longestHold: TimeInterval = 30

    init(voice: VoiceOut, microphone: SpeechMicrophone, onHeadphones: @escaping () -> Bool) {
        self.voice = voice
        self.microphone = microphone
        self.onHeadphones = onHeadphones
    }

    /// Call when Jarvis starts or stops speaking, and about once a second in between (the
    /// output device can change mid-sentence, and a hold must not outlive a dead microphone).
    func update(now: Date = Date()) {
        if !voice.isSpeaking && !voice.held { failed = false }
        let wanted = enabled && !failed && (voice.isSpeaking || voice.held) && onHeadphones()
        if wanted && !listening { open() }
        if !wanted && listening { close() }
        if let since = heldSince, now.timeIntervalSince(since) >= Self.longestHold {
            Log.write("still hearing speech after \(Int(Self.longestHold)) s; treating it as background")
            detector.acceptAsRoom()
            release()
        }
    }

    private func open() {
        detector.reset()
        session += 1
        let opened = session
        detected = false
        openedAt = Date()
        lastSound = nil
        firstSoundAfter = nil
        longestGap = 0
        do {
            listening = true
            try microphone.start { [weak self] samples, rate in
                guard let self, self.listening, self.session == opened else { return }
                self.heard(samples, rate)
            }
        } catch {
            Log.write("barge-in unavailable: \(error.localizedDescription)")
            failed = true
            close()
        }
    }

    private func close() {
        if !detected && !failed { Log.write("no speech over Jarvis: \(diagnosis)") }
        microphone.stop()
        listening = false
        release()
    }

    private func heard(_ samples: [Float], _ rate: Double) {
        let now = Date()
        if let lastSound { longestGap = max(longestGap, now.timeIntervalSince(lastSound)) }
        else { firstSoundAfter = now.timeIntervalSince(openedAt) }
        lastSound = now
        for event in detector.process(samples, sampleRate: rate) {
            switch event {
            case .started:
                heldSince = Date()
                detected = true
                Log.write("speech over Jarvis: \(diagnosis)")
                voice.interrupt()
            case .ended:
                if let since = heldSince { Log.write("quiet again after \(Int(Date().timeIntervalSince(since) * 1000)) ms") }
                release()
                update()
            }
        }
    }

    /// Why speech was or wasn't noticed, in timings and levels only. A long gap means the app was
    /// too busy to listen.
    private var diagnosis: String {
        func ms(_ t: TimeInterval) -> String { "\(Int(t * 1000)) ms" }
        let ready = firstSoundAfter.map { "first sound after \(ms($0)), longest gap \(ms(longestGap))" } ?? "no sound arrived"
        let voice = detector.loudestVoice.map { "loudest voice \(Int($0.level)) dB, needed \(Int($0.needed)) dB" } ?? "no voice"
        let noise = detector.loudestNoise.map { "; ignored noise up to \(Int($0)) dB" } ?? ""
        return "\(ready); \(voice)\(noise)"
    }

    private func release() {
        heldSince = nil
        voice.release()
    }
}
