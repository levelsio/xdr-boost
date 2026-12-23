import Carbon.HIToolbox
import IOKit.hid
import IOKit.hidsystem

/// Turns the brightness keys into F18/F19 so that macOS neither changes the
/// brightness nor shows its own indicator. Lasts until removed or until reboot.
final class BrightnessKeyRemap {
    static let downKeyCode = UInt32(kVK_F18)
    static let upKeyCode = UInt32(kVK_F19)

    private static let property = "UserKeyMapping" as CFString
    private static let sourceKey = "HIDKeyboardModifierMappingSrc"
    private static let destinationKey = "HIDKeyboardModifierMappingDst"
    private static let f18: UInt64 = 0x7_0000_006D
    private static let f19: UInt64 = 0x7_0000_006E

    // Usage page << 32 | usage: built-in keyboard, external Apple keyboards, consumer page
    private static let mapping: [UInt64: UInt64] = [
        0x00FF_0000_0004: f19, 0x00FF_0000_0005: f18,
        0xFF01_0000_0020: f19, 0xFF01_0000_0021: f18,
        0x000C_0000_006F: f19, 0x000C_0000_0070: f18,
    ]

    private let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private(set) var isActive = false

    /// Safe to call repeatedly: covers keyboards connected later.
    func apply() {
        let ours = Self.mapping.map { [Self.sourceKey: $0.key, Self.destinationKey: $0.value] }
        var mappedBuiltIn = false
        for keyboard in keyboards() {
            let (own, others) = currentMapping(of: keyboard)
            let isMapped = own.count == ours.count
                || IOHIDServiceClientSetProperty(keyboard, Self.property, (others + ours) as CFArray)
            if isMapped, isBuiltIn(keyboard) { mappedBuiltIn = true }
        }
        isActive = mappedBuiltIn
    }

    func remove() {
        for keyboard in keyboards() {
            let (own, others) = currentMapping(of: keyboard)
            if !own.isEmpty { _ = IOHIDServiceClientSetProperty(keyboard, Self.property, others as CFArray) }
        }
        isActive = false
    }

    private func keyboards() -> [IOHIDServiceClient] {
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services.filter {
            IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0
        }
    }

    private func isBuiltIn(_ keyboard: IOHIDServiceClient) -> Bool {
        (IOHIDServiceClientCopyProperty(keyboard, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
    }

    private func currentMapping(of keyboard: IOHIDServiceClient) -> (own: [[String: UInt64]], others: [[String: UInt64]]) {
        let entries = IOHIDServiceClientCopyProperty(keyboard, Self.property) as? [[String: UInt64]] ?? []
        let isOwn = { (entry: [String: UInt64]) -> Bool in
            guard let source = entry[Self.sourceKey] else { return false }
            return Self.mapping[source] == entry[Self.destinationKey]
        }
        return (entries.filter(isOwn), entries.filter { !isOwn($0) })
    }
}
