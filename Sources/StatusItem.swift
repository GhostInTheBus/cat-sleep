import AppKit
import AVFoundation
import CoreAudio
import AudioToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let defaults = UserDefaults.standard
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let mic = MicMonitor()
    private let log: DebugLog?
    private var floor = NoiseFloor()
    private var brain = Brain()
    private var enabled: Bool
    private var running = false
    private var speakers: AudioDeviceID = 0
    private var lastMic = 0.0
    private var sampleCount = 0
    private var lastWrite: (value: Double, at: Double)?
    private var hardwareListeners: [PropertyListener] = []
    private var deviceListeners: [PropertyListener] = []
    private var startPending = false
    private var startFailures = 0

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(debug: Bool) {
        defaults.register(defaults: ["enabled": true])
        enabled = defaults.bool(forKey: "enabled")
        log = debug ? DebugLog() : nil
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        menu.addItem(withTitle: "Quit Earshot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        for (key, path) in [("dBPerStep", \BrainConfig.dBPerStep), ("hysteresis", \.hysteresis),
                            ("holdSeconds", \.holdSeconds)] where defaults.object(forKey: key) != nil {
            brain.cfg[keyPath: path] = defaults.double(forKey: key)
        }

        mic.onLevel = { [weak self] dB in self?.level(dB) }
        mic.onConfigChange = { [weak self] in self?.restart("audio configuration changed") }

        let system = AudioObjectID(kAudioObjectSystemObject)
        hardwareListeners = [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice].map {
            PropertyListener(system, $0) { [weak self] in
                self?.bindDeviceListeners()
                self?.reevaluate()
            }
        }
        bindDeviceListeners()

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        registerLoginItemOnce()
        log?.write("launched enabled=\(enabled) dBPerStep=\(brain.cfg.dBPerStep)")

        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async { self?.reevaluate() }
            }
        }
        reevaluate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stop()
    }

    // MARK: Status item

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            enabled.toggle()
            defaults.set(enabled, forKey: "enabled")
            reevaluate()
        }
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let reason = enabled ? pauseReason() : nil
        let name = !enabled ? "ear" : reason == nil ? "ear.fill" : "ear.trianglebadge.exclamationmark"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Earshot")
            ?? NSImage(systemSymbolName: "ear", accessibilityDescription: "Earshot")
        image?.isTemplate = true
        button.image = image
        button.alphaValue = reason == nil ? 1 : 0.6
        button.toolTip = !enabled ? "Earshot: off" : reason.map { "Earshot: paused, \($0)" } ?? "Earshot: on"
    }

    private func registerLoginItemOnce() {
        guard !defaults.bool(forKey: "loginItemRegistered"),
              Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        do {
            try SMAppService.mainApp.register()
            defaults.set(true, forKey: "loginItemRegistered")
        } catch {
            log?.write("login item registration failed: \(error.localizedDescription)")
        }
    }

    // MARK: Run state

    private func bindDeviceListeners() {
        deviceListeners.forEach { $0.remove() }
        let out = Audio.defaultOutput
        guard out != 0 else {
            deviceListeners = []
            return
        }
        let output = kAudioDevicePropertyScopeOutput
        deviceListeners = [
            PropertyListener(out, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, output) { [weak self] in
                self?.volumeChanged()
            },
            PropertyListener(out, kAudioDevicePropertyMute, output) { [weak self] in self?.reevaluate() },
            PropertyListener(out, kAudioDevicePropertyDataSource, output) { [weak self] in self?.reevaluate() },
        ]
    }

    private func pauseReason() -> String? {
        let out = Audio.defaultOutput
        if !enabled { return "off" }
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return "no microphone permission" }
        if !Audio.isBuiltInSpeakers(out) { return "output is not the built in speakers" }
        if !Audio.isBuiltIn(Audio.defaultInput) { return "input is not the built in mic" }
        return nil
    }

    private func reevaluate() {
        let reason = pauseReason()
        if reason == nil, running, Audio.defaultOutput != speakers { stop() }
        if reason == nil, !running {
            scheduleStart(after: 0.5)
        } else if let reason, running {
            stop()
            log?.write("paused: \(reason)")
        }
        updateIcon()
    }

    /// Starting is always deferred a little: device changes arrive in bursts
    /// and the input is not usable until they finish.
    private func scheduleStart(after delay: Double) {
        guard !startPending else { return }
        startPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.startPending = false
            if self.pauseReason() == nil, !self.running { self.start() }
            self.updateIcon()
        }
    }

    private func start() {
        let out = Audio.defaultOutput
        guard let volume = Audio.volume(out) else { return }
        speakers = out
        floor.reset()
        brain.rehome(volume: volume, now: now)
        do {
            try mic.start()
            running = true
            startFailures = 0
            log?.write("started home=\(String(format: "%.3f", volume))")
        } catch {
            startFailures += 1
            log?.write("mic failed to start (\(startFailures)): \(error.localizedDescription)")
            if startFailures <= 5 { scheduleStart(after: 2) }
        }
    }

    /// Stops listening (releasing the mic) and puts the speakers back at home.
    private func stop() {
        guard running else { return }
        mic.stop()
        running = false
        if abs(brain.volume - brain.home) > 1e-6 { apply(brain.home) }
    }

    private func restart(_ why: String) {
        log?.write("restart: \(why)")
        stop()
        reevaluate()
    }

    @objc private func willSleep() {
        stop()
        updateIcon()
    }

    @objc private func didWake() {
        restart("woke from sleep")
    }

    // MARK: Levels and volume

    private func level(_ dB: Double) {
        guard running else { return }
        lastMic = dB
        floor.add(dB)
        if let volume = brain.tick(floor: floor.value, now: now) { apply(volume) }

        sampleCount += 1
        if let log, sampleCount % 5 == 0 {
            let f = floor.value.map { String(format: "%6.1f", $0) } ?? "  warm"
            log.write(String(format: "mic %6.1f dB | floor %@ dB | delta %+5.1f | steps %+d | target %.3f | volume %.3f | %@",
                             lastMic, f, brain.delta, brain.steps, brain.target, brain.volume, brain.phase.name))
        }
    }

    private func apply(_ volume: Double) {
        Audio.setVolume(speakers, volume)
        lastWrite = (Audio.volume(speakers) ?? volume, now)
    }

    /// Core Audio reports every volume change, ours included. Ours are
    /// recognised by value and time; anything else is the user setting a new home.
    private func volumeChanged() {
        guard running, let volume = Audio.volume(speakers) else { return }
        if let write = lastWrite, now - write.at < 0.5, abs(volume - write.value) < 0.01 { return }
        if abs(volume - brain.volume) < 0.001 { return }  // repeat notification, nothing moved
        brain.rehome(volume: volume, now: now)
        log?.write(String(format: "manual change: new home %.3f", volume))
    }
}
