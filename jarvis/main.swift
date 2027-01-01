import AppKit
import ApplicationServices
import ServiceManagement

// MARK: - Entry

let (settings, mode) = Settings.parse(Array(CommandLine.arguments.dropFirst()))

switch mode {
case "status":
    let o = Detector.observe(settings)
    print("skydive running:     \(o.skydive.map { "yes (pid \($0.processIdentifier))" } ?? "no")")
    print("mic capture active:  \(o.captureActive) (\(settings.captureBundleID))")
    print("listening layer:     \(o.listeningWindow) (layer \(settings.listeningLayer), informational)")
    print("skydive panel:       \(o.panel.rawValue)\(o.panelReadable ? "" : settings.usePanel ? " (needs Accessibility and Skydive's launcher panel)" : " (disabled by --no-panel)")")
    print("=> listening:        \(o.listening) (from \(o.panelReadable ? "panel" : "mic capture fallback"))")
    print("idle source:         \(o.panelReadable ? "Skydive panel activity" : "keyboard/mouse fallback")")
    print("overlay anchor:      \(o.overlay.map { "\(Int($0.width))x\(Int($0.height)) at (\(Int($0.minX)), \(Int($0.minY)))" } ?? "none found")")
    print("idle:                \(Int(o.idle)) s")
    print("accessibility:       \(Stopper.trusted() ? "trusted" : "not granted")")
    print("barge-in:            \(settings.bargeIn ? "on" : "off")")
    print("microphone:          \(["not asked", "restricted", "refused", "allowed"][Microphone.permission.rawValue])")
    print("sound output:        \(OutputDevice.describe())")
case "request-accessibility":
    // Shows macOS's own prompt, which adds Jarvis to System Settings → Accessibility.
    // The user switches it on there; nothing is granted here.
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    let trusted = AXIsProcessTrustedWithOptions(opts)
    print("accessibility: \(trusted ? "already granted" : "prompt shown; switch Jarvis on in System Settings")")
    Log.write("accessibility requested -> \(trusted)")
    RunLoop.current.run(until: Date().addingTimeInterval(2))
case "enable-login":
    do {
        try SMAppService.mainApp.register()
        let st = SMAppService.mainApp.status
        print("open at login: \(st == .enabled ? "on" : st == .requiresApproval ? "needs approval in System Settings → Login Items" : "status \(st.rawValue)")")
        Log.write("open at login enabled via flag -> \(st.rawValue)")
    } catch {
        print("open at login failed: \(error.localizedDescription)"); exit(1)
    }
case "test-stop":
    let result = Stopper.stop(settings)
    print("stop result: \(result.rawValue)")
    Log.write("test-stop -> \(result.rawValue)")
    exit(result == .stopped ? 0 : 1)
default:
    let me = ProcessInfo.processInfo.processIdentifier
    if let id = Bundle.main.bundleIdentifier,
       NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
        Log.write("another Jarvis is already running; exiting")
        exit(0)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)   // no Dock icon, never steals focus on launch
    let jarvis = Jarvis(settings)
    jarvis.start()
    app.run()
}
