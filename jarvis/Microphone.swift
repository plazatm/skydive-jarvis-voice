import AVFoundation
import CoreAudio

/// The default microphone, without Apple's voice processing: that can take the microphone
/// away from other apps, and Skydive needs it at the same time.
final class Microphone: SpeechMicrophone {
    struct Unavailable: LocalizedError { let errorDescription: String? }

    private var engine: AVAudioEngine?
    private var deviceChange: NSObjectProtocol?

    static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    func start(_ onSamples: @escaping ([Float], Double) -> Void) throws {
        // Opening the microphone without permission would make macOS prompt; only the menu may.
        guard Self.permission == .authorized else {
            throw Unavailable(errorDescription: "no microphone permission")
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate >= 8000, format.channelCount > 0 else {
            throw Unavailable(errorDescription: "no microphone")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            DispatchQueue.main.async { onSamples(samples, format.sampleRate) }
        }
        self.engine = engine
        // macOS stops the engine when the microphone changes, for example when AirPods connect. It is
        // replaced after this notification returns, because releasing it any sooner can deadlock.
        deviceChange = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.engine === engine else { return }
                self.stop()
                do { try self.start(onSamples) }
                catch { Log.write("barge-in lost the microphone: \(error.localizedDescription)") }
            }
        }
        engine.prepare()
        do { try engine.start() } catch { stop(); throw error }
    }

    func stop() {
        if let deviceChange { NotificationCenter.default.removeObserver(deviceChange) }
        deviceChange = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

/// Whether sound is going to headphones. Anything not positively identified counts as speakers.
enum OutputDevice {
    static func isHeadphones() -> Bool {
        guard let device = defaultOutput() else { return false }
        return types(of: device).contains { ["hdph", "hdpn"].contains($0) }
    }

    static func describe() -> String {
        guard let device = defaultOutput() else { return "none" }
        return "\(isHeadphones() ? "headphones" : "not recognised as headphones") (reports: \(types(of: device).joined(separator: ", ")))"
    }

    private static func defaultOutput() -> AudioObjectID? {
        let id: AudioObjectID? = value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
        return id == kAudioObjectUnknown ? nil : id
    }

    /// The device's data source and the terminal type of each output stream, as four-letter codes.
    private static func types(of device: AudioObjectID) -> [String] {
        var codes: [UInt32] = []
        if let source: UInt32 = value(device, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput) { codes.append(source) }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 {
            var streams = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &streams) == noErr {
                for stream in streams {
                    if let type: UInt32 = value(stream, kAudioStreamPropertyTerminalType) { codes.append(type) }
                }
            }
        }
        return codes.map { code in
            let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> UInt32($0)) }
            return bytes.allSatisfy { (32...126).contains($0) } ? String(decoding: bytes, as: UTF8.self) : String(code)
        }
    }

    private static func value(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                              _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var result: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr ? result : nil
    }
}
