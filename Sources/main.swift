import Cocoa
import Carbon.HIToolbox

// MARK: - Kill switch: `xdr-boost --kill` terminates any running instance
if CommandLine.arguments.contains("--kill") || CommandLine.arguments.contains("-k") {
    let pipe = Pipe()
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
    proc.arguments = ["-f", "xdr-boost"]
    proc.standardOutput = pipe
    proc.standardError = pipe
    try? proc.run()
    proc.waitUntilExit()
    fputs("All xdr-boost instances killed\n", stderr)
    exit(0)
}

class XDRApp: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var shouldBeActive = false  // tracks user intent across sleep/lock cycles
    var boostLevel: Double = 1.0
    var lastBoost: Double = 2.0       // what the toggle turns on
    var brightnessBeforeToggle: Double?
    var teardownTimer: Timer?
    var fullBrightnessSince: Date?
    var holdFullUntil: Date?          // macOS also reacts to "down" presses made in XDR
    var holdTimer: Timer?
    var maxEDR: CGFloat = 1.0
    var hotkeyRef: EventHotKeyRef?
    var watchdogTimer: Timer?

    var toggleItem: NSMenuItem!
    var shortcutItem: NSMenuItem!
    var permissionItem: NSMenuItem!
    var sliderView: BrightnessSliderView!

    var display: BuiltInDisplay!
    var xdr: XDRBoost!
    var brightnessKeys: BrightnessKeys!   // fallback when the keys cannot be remapped
    let keyRemap = BrightnessKeyRemap()
    var remapHotkeysReady = false
    var keyRepeatTimer: Timer?
    var hud: BrightnessHUD!

    // Backlight power keeps rising up to 4x; the "potential" EDR value is higher.
    var scale: BrightnessScale { BrightnessScale(maxBoost: min(4.0, Double(maxEDR))) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let display = BuiltInDisplay() else {
            fputs("DisplayServices is unavailable, cannot control brightness\n", stderr); exit(1)
        }
        guard let xdr = XDRBoost(display: display) else {
            fputs("No Metal device\n", stderr); exit(1)
        }
        self.display = display
        self.xdr = xdr
        maxEDR = BuiltInDisplay.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0
        guard maxEDR > 1.0 else {
            fputs("Display doesn't support XDR\n", stderr); exit(1)
        }

        if CommandLine.arguments.count > 1, let v = Double(CommandLine.arguments[1]) {
            if v > 1.0 { lastBoost = min(v, scale.maxBoost) }
        }

        setupStatusBar()
        registerGlobalHotkey()
        observeSleepWake()
        display.observe { [weak self] in self?.syncWithSystemBrightness() }
        startBrightnessKeys()
        syncWithSystemBrightness()
        fputs("XDR Boost ready — click menu bar icon or press Ctrl+Option+Cmd+V to toggle\n", stderr)
        fputs("Emergency kill: run `xdr-boost --kill` or press Ctrl+Option+Cmd+V\n", stderr)
        fputs("Max EDR: \(maxEDR)x\n", stderr)
    }

    // MARK: - Global Hotkey (Ctrl+Option+Cmd+V)

    func registerGlobalHotkey() {
        let hotkeyID = EventHotKeyID(signature: OSType(0x58445242), id: 1) // "XDRB"
        var ref: EventHotKeyRef?
        installHotkeyHandler()

        // Ctrl+Option+Cmd+V  (kVK_ANSI_V = 0x09)
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            UInt32(controlKey | optionKey | cmdKey),
            hotkeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if status == noErr {
            hotkeyRef = ref
        } else {
            fputs("Could not register global hotkey (Ctrl+Option+Cmd+V)\n", stderr)
        }
    }

    func installHotkeyHandler() {
        var eventTypes = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { (_, event, userData) -> OSStatus in
            let app = Unmanaged<XDRApp>.fromOpaque(userData!).takeUnretainedValue()
            var hotkey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { app.handleHotkey(hotkey.id, pressed: pressed) }
            return noErr
        }, eventTypes.count, &eventTypes, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func handleHotkey(_ id: UInt32, pressed: Bool) {
        switch id {
        case 1: if pressed { toggleXDR() }
        case 2, 3: pressed ? beginKeyRepeat(.up, fine: id == 3) : endKeyRepeat()
        case 4, 5: pressed ? beginKeyRepeat(.down, fine: id == 5) : endKeyRepeat()
        default: break
        }
    }

    // MARK: - Status Bar

    func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "☀"
        }

        let menu = NSMenu()
        menu.delegate = self

        sliderView = BrightnessSliderView { [weak self] position in self?.setPosition(position) }
        hud = BrightnessHUD { [weak self] position in self?.setPosition(position) }
        let sliderItem = NSMenuItem()
        sliderItem.view = sliderView
        menu.addItem(sliderItem)
        menu.addItem(NSMenuItem.separator())

        toggleItem = NSMenuItem(title: "Turn XDR On", action: #selector(toggleXDR), keyEquivalent: "b")
        toggleItem.target = self
        menu.addItem(toggleItem)

        shortcutItem = NSMenuItem(title: "Shortcut: Ctrl+Option+Cmd+V", action: nil, keyEquivalent: "")
        shortcutItem.isEnabled = false
        menu.addItem(shortcutItem)

        permissionItem = NSMenuItem(title: "Allow Input Monitoring…", action: #selector(requestKeyPermission), keyEquivalent: "")
        permissionItem.target = self
        menu.addItem(permissionItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Brightness

    func setPosition(_ position: Double) {
        let target = scale.levels(at: position)
        brightnessBeforeToggle = nil
        stopHoldingFullBrightness()
        if target.boost > 1 {
            setBoost(target.boost)
        } else {
            setBoost(1)
            display.set(target.brightness)
        }
        refreshUI()
    }

    func setBoost(_ boost: Double) {
        let wasBoosted = shouldBeActive
        boostLevel = boost
        shouldBeActive = boost > 1
        teardownTimer?.invalidate()
        teardownTimer = nil

        if shouldBeActive {
            lastBoost = boost
            if !wasBoosted { display.set(1) }
        }
        if shouldBeActive {
            xdr.set(boost)
        } else if xdr.isEngaged {
            xdr.set(1)
            scheduleTeardown()
        }
        refreshUI()
    }

    // Keeping the headroom open briefly avoids brightness jumps while the slider
    // is dragged across the XDR boundary.
    func scheduleTeardown() {
        let timer = Timer(timeInterval: 2.0, repeats: false) { [weak self] _ in
            guard let self = self, !self.shouldBeActive else { return }
            self.xdr.disengage()
        }
        RunLoop.main.add(timer, forMode: .common)
        teardownTimer = timer
    }

    /// Follows changes made elsewhere: brightness keys, Control Center, auto-brightness.
    func syncWithSystemBrightness() {
        let brightness = display.brightness
        if let brightness = brightness, brightness < 0.995 {
            fullBrightnessSince = nil
            if let until = holdFullUntil, until > Date() {
                display.set(1)
                return
            }
        } else if brightness != nil, fullBrightnessSince == nil {
            fullBrightnessSince = Date()
        }
        // Lowering system brightness means the user wants a dimmer screen, so XDR
        // ends. The tolerance keeps small auto-brightness drift from ending it.
        if shouldBeActive, let brightness = brightness, brightness < 0.95 {
            brightnessBeforeToggle = nil
            setBoost(1)
        }
        refreshUI()
    }

    func refreshUI() {
        let brightness = display.brightness
        let position = brightness.map { scale.position(brightness: $0, boost: boostLevel) }
        let text: String
        if let brightness = brightness {
            text = shouldBeActive ? String(format: "XDR %.1f×", boostLevel) : "\(Int((brightness * 100).rounded()))%"
        } else {
            text = "Unavailable"
        }
        sliderView.update(position: position, text: text)
        hud.update(position: position, text: text)
        toggleItem.title = shouldBeActive ? "Turn XDR Off" : "Turn XDR On"
        permissionItem.isHidden = keyRemap.isActive || (brightnessKeys?.isRunning ?? false)

        let title = shouldBeActive ? String(format: "☀︎ %.1f×", boostLevel) : "☀"
        if statusItem.button?.title != title { statusItem.button?.title = title }
    }

    // MARK: - Remapped Brightness Keys

    func registerRemapHotkeys() {
        let fineModifiers = UInt32(optionKey | shiftKey)
        let hotkeys: [(id: UInt32, keyCode: UInt32, modifiers: UInt32)] = [
            (2, BrightnessKeyRemap.upKeyCode, 0), (3, BrightnessKeyRemap.upKeyCode, fineModifiers),
            (4, BrightnessKeyRemap.downKeyCode, 0), (5, BrightnessKeyRemap.downKeyCode, fineModifiers),
        ]
        remapHotkeysReady = hotkeys.allSatisfy { hotkey in
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x58445242), id: hotkey.id)
            return RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
        }
    }

    /// Takes over the keys only while the built-in display can be controlled.
    func updateKeyRemap() {
        if remapHotkeysReady && display.brightness != nil {
            keyRemap.apply()
        } else {
            keyRemap.remove()
        }
    }

    func beginKeyRepeat(_ key: BrightnessKeys.Key, fine: Bool) {
        endKeyRepeat()
        guard stepBrightness(key, fine: fine) else { return }
        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.35), interval: 0.08, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if !self.stepBrightness(key, fine: fine) { self.endKeyRepeat() }
        }
        RunLoop.main.add(timer, forMode: .common)
        keyRepeatTimer = timer
    }

    func endKeyRepeat() {
        keyRepeatTimer?.invalidate()
        keyRepeatTimer = nil
    }

    /// Returns false when a held key should stop: entering XDR takes a new press.
    func stepBrightness(_ key: BrightnessKeys.Key, fine: Bool) -> Bool {
        guard let brightness = display.brightness else { return false }
        let step = fine ? BrightnessScale.fineStep : BrightnessScale.coarseStep
        var canRepeat = true
        brightnessBeforeToggle = nil

        if shouldBeActive || (key == .up && brightness >= 0.995) {
            setBoost(scale.boost(boostLevel, steppedBy: key == .up ? step : -step))
        } else {
            let target = min(max(brightness + (key == .up ? step : -step), 0), 1)
            display.set(target)
            canRepeat = target < 0.995
        }
        refreshUI()
        hud.show()
        return canRepeat
    }

    // MARK: - Brightness Keys

    func startBrightnessKeys() {
        brightnessKeys = BrightnessKeys { [weak self] key, fine in
            self?.handleBrightnessKey(key, fine: fine)
        }
        registerRemapHotkeys()
        updateKeyRemap()
        if !keyRemap.isActive && !brightnessKeys.start() {
            BrightnessKeys.requestPermission()
            fputs("Brightness keys need the Input Monitoring permission to reach XDR levels\n", stderr)
        }
    }

    @objc func requestKeyPermission() {
        BrightnessKeys.requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    // macOS handles every press too, so below 100% there is nothing to do here.
    func handleBrightnessKey(_ key: BrightnessKeys.Key, fine: Bool) {
        guard !keyRemap.isActive else { return }
        let step = fine ? BrightnessScale.fineStep : BrightnessScale.coarseStep
        switch key {
        case .up:
            // The press that reaches 100% must not also enter XDR, and macOS may
            // apply it before this runs, so 100% has to have settled first.
            let settled = fullBrightnessSince.map { Date().timeIntervalSince($0) > 0.25 } ?? false
            guard shouldBeActive || settled else { return }
            brightnessBeforeToggle = nil
            setBoost(scale.boost(boostLevel, steppedBy: step))
        case .down:
            guard shouldBeActive else {
                stopHoldingFullBrightness()
                return
            }
            brightnessBeforeToggle = nil
            holdFullBrightness()
            setBoost(scale.boost(boostLevel, steppedBy: -step))
        }
    }

    func holdFullBrightness() {
        stopHoldingFullBrightness()
        holdFullUntil = Date(timeIntervalSinceNow: 0.8)
        let timer = Timer(timeInterval: 0.75, repeats: false) { [weak self] _ in
            self?.syncWithSystemBrightness()
            self?.stopHoldingFullBrightness()
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    func stopHoldingFullBrightness() {
        holdTimer?.invalidate()
        holdTimer = nil
        holdFullUntil = nil
    }

    // MARK: - Watchdog & Display Changes

    func observeSleepWake() {
        // Display config changed (resolution, arrangement, external monitors)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleDisplayChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(handleDisplayChange),
            name: NSWorkspace.didWakeNotification, object: nil)

        // Watchdog: covers sleep/wake, lid close/open, lock/unlock and new keyboards
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.updateKeyRemap()
            if !self.keyRemap.isActive { self.brightnessKeys.start() }
            self.syncWithSystemBrightness()
            self.xdr.refresh()
        }
    }

    @objc func handleDisplayChange() {
        maxEDR = BuiltInDisplay.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0
        xdr.refresh()
        refreshUI()
    }

    // MARK: - Toggle

    @objc func toggleXDR() {
        if shouldBeActive {
            let previous = brightnessBeforeToggle
            stopHoldingFullBrightness()
            brightnessBeforeToggle = nil
            setBoost(1)
            if let previous = previous { display.set(previous) }
        } else {
            brightnessBeforeToggle = display.brightness
            setBoost(lastBoost)
        }
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        xdr.disengage()
        keyRemap.remove()
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }
}

extension XDRApp: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) { refreshUI() }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let del = XDRApp()
app.delegate = del
// Quit through AppKit so the brightness keys are handed back to macOS.
let signalSources = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { NSApp.terminate(nil) }
    source.resume()
    return source
}
app.run()
