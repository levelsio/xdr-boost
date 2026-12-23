import Cocoa
import os

/// Listens for the brightness keys. The tap is listen-only, so it needs just the
/// Input Monitoring permission; macOS still handles every press itself.
final class BrightnessKeys {
    enum Key: String { case up, down }

    private let onPress: (Key, _ fine: Bool) -> Void
    private let log = Logger(subsystem: "com.xdr-boost.app", category: "keys")
    private var tap: CFMachPort?
    private var lastPress: (key: Key, type: CGEventType, time: TimeInterval)?

    var isRunning: Bool { tap != nil }

    init(onPress: @escaping (Key, _ fine: Bool) -> Void) {
        self.onPress = onPress
    }

    static func requestPermission() {
        CGRequestListenEventAccess()
    }

    /// Returns true when this call started the tap.
    @discardableResult
    func start() -> Bool {
        guard !isRunning, CGPreflightListenEventAccess() else { return false }

        let types: [UInt32] = [
            UInt32(NSEvent.EventType.systemDefined.rawValue),
            CGEventType.keyDown.rawValue,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1)) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                Unmanaged<BrightnessKeys>.fromOpaque(userInfo!).takeUnretainedValue().handle(type, event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("event tap could not be created")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        log.notice("listening for brightness keys")
        return true
    }

    func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard let key = pressedKey(type, event) else { return }

        // Option alone opens Display settings and Control targets external displays.
        let flags = event.flags.intersection([.maskAlternate, .maskShift, .maskControl, .maskCommand])
        let fine = flags == [.maskAlternate, .maskShift]
        guard flags.isEmpty || fine else { return }

        // One press may arrive both as a media key and as a key code.
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPress, last.key == key, last.type != type, now - last.time < 0.05 { return }
        lastPress = (key, type, now)

        log.notice("brightness \(key.rawValue, privacy: .public), event type \(type.rawValue)")
        onPress(key, fine)
    }

    private func pressedKey(_ type: CGEventType, _ event: CGEvent) -> Key? {
        if type == .keyDown {
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144: return .up
            case 145: return .down
            default: return nil
            }
        }
        // Media keys: subtype 8, data1 = key code << 16 | key state << 8
        guard let nsEvent = NSEvent(cgEvent: event),
              nsEvent.type == .systemDefined, nsEvent.subtype.rawValue == 8,
              (nsEvent.data1 >> 8) & 0xFF == 0x0A else { return nil }
        switch (nsEvent.data1 >> 16) & 0xFFFF {
        case 2: return .up   // NX_KEYTYPE_BRIGHTNESS_UP
        case 3: return .down // NX_KEYTYPE_BRIGHTNESS_DOWN
        default: return nil
        }
    }
}
