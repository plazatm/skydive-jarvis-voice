import Foundation

/// Decides, on this Mac, whether someone is talking. Keeps at most 30 ms of sound; beyond that it
/// remembers only levels: one for each 30 ms of the last second, and the room's.
/// Speech has to rise above the room and be pitched like a voice, and it goes on until that has
/// been missing for `hangover`, as consonants have no pitch. It recognises a voice, not whose it is.
struct SpeechDetector {
    enum Event { case started, ended }

    var marginDB: Float = 9           // above the room and the quietest moment of the last second
    var quietestDB: Float = -45       // never triggers below this
    var minimumPitchStrength: Float = 0.6
    var steadyDB: Float = 6           // a second that varies less than this is a machine
    var onset = 0.12                  // seconds of voice before it counts as talking
    var hangover = 0.8                // seconds of quiet before talking is over

    private(set) var isSpeech = false
    /// The loudest voice-like sound since the last reset, and the level it had to exceed.
    private(set) var loudestVoice: (level: Float, needed: Float)?
    /// The loudest sound since the last reset that was loud enough but not voice-like.
    private(set) var loudestNoise: Float?
    private var roomDB: Float = -60
    private var recent: [Float] = []  // levels over the last second
    private var voiced = 0.0
    private var quiet = 0.0

    private static let rate = 8000.0
    private static let frameLength = 240
    private static let frameTime = Double(frameLength) / rate
    private static let recentFrames = 33
    private static let digitalSilence: Float = -90   // a microphone still starting up
    private var frame: [Float] = []
    private var sum: Float = 0
    private var count: Float = 0
    private var phase = 0.0

    /// Feed consecutive mono samples of any length at any rate of 8 kHz or more.
    mutating func process(_ samples: [Float], sampleRate: Double) -> [Event] {
        var events: [Event] = []
        for sample in samples {
            sum += sample
            count += 1
            phase += Self.rate
            guard phase >= sampleRate else { continue }
            phase -= sampleRate
            frame.append(sum / count)
            sum = 0
            count = 0
            if frame.count == Self.frameLength {
                if let event = step(frame) { events.append(event) }
                frame.removeAll(keepingCapacity: true)
            }
        }
        return events
    }

    /// Forget speech in progress. What it learned about the room is kept.
    mutating func reset() {
        isSpeech = false
        loudestVoice = nil
        loudestNoise = nil
        recent.removeAll(keepingCapacity: true)
        voiced = 0
        quiet = 0
        frame.removeAll(keepingCapacity: true)
        sum = 0
        count = 0
        phase = 0
    }

    /// Treat the present sound as the room, not as speech (a steady hum that never ends).
    mutating func acceptAsRoom() {
        if let quietest = recent.min() { roomDB = max(roomDB, quietest) }
        reset()
    }

    private mutating func step(_ frame: [Float]) -> Event? {
        let mean = frame.reduce(0, +) / Float(frame.count)
        let centred = frame.map { $0 - mean }
        let level = 10 * log10(max(centred.reduce(0) { $0 + $1 * $1 } / Float(centred.count), 1e-10))
        if level > Self.digitalSilence { recent.append(level) }
        if recent.count > Self.recentFrames { recent.removeFirst() }
        if isSpeech {
            if recent.count == Self.recentFrames, recent.max()! - recent.min()! < steadyDB {
                acceptAsRoom()
                return .ended
            }
            let heard = level > max(roomDB + marginDB, quietestDB) && Self.pitchStrength(centred) >= minimumPitchStrength
            quiet = heard ? 0 : quiet + Self.frameTime
            guard quiet >= hangover else { return nil }
            reset()
            return .ended
        }
        // A machine that was already running is as loud as the quietest recent moment.
        let needed = max(max(roomDB, recent.min() ?? roomDB) + marginDB, quietestDB)
        let loud = level > needed
        let pitched = Self.pitchStrength(centred) >= minimumPitchStrength
        if loud && !pitched { loudestNoise = max(loudestNoise ?? level, level) }
        if pitched && level > loudestVoice?.level ?? -.infinity { loudestVoice = (level, needed) }
        if loud && pitched {
            voiced += Self.frameTime
        } else {
            voiced = max(0, voiced - Self.frameTime)
            // Follows the room down quickly and up slowly, so a voice isn't learned as noise.
            roomDB += (level - roomDB) * (level < roomDB ? 0.3 : 0.02)
        }
        guard voiced >= onset - 0.001 else { return nil }
        isSpeech = true
        voiced = 0
        return .started
    }

    /// 0...1: how strongly the sound repeats at a spoken pitch (80 to 400 Hz). 0 for sounds that
    /// also repeat faster than that (beeps, ringing metal and glass) or are nearly all below
    /// 150 Hz (thuds, mains hum).
    private static func pitchStrength(_ x: [Float]) -> Float {
        guard 2 - 2 * similarity(x, lag: 1) > lowestBrightness else { return 0 }
        let shortest = Int(rate / 400)
        let best = (shortest...Int(rate / 80)).map { similarity(x, lag: $0) }.max() ?? 0
        var dipped = false
        for lag in 1..<shortest {
            let s = similarity(x, lag: lag)
            if s < 0.3 { dipped = true }
            if dipped && s > ringing * best { return 0 }
        }
        return best
    }
    private static let ringing: Float = 0.7
    private static let lowestBrightness: Float = 0.015

    /// -1...1: how alike the sound is to itself `lag` samples later.
    private static func similarity(_ x: [Float], lag: Int) -> Float {
        var product: Float = 0, a: Float = 0, b: Float = 0
        for i in 0..<(x.count - lag) {
            product += x[i] * x[i + lag]
            a += x[i] * x[i]
            b += x[i + lag] * x[i + lag]
        }
        let energy = (a * b).squareRoot()
        return energy > 0 ? product / energy : 0
    }
}
