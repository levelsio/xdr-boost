import Cocoa

/// Regular brightness of the built-in display. macOS has no public API for it,
/// so this loads the private DisplayServices framework at runtime.
final class BuiltInDisplay {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias RegisterObserver = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32

    private let getBrightness: GetBrightness
    private let setBrightness: SetBrightness
    private let registerObserver: RegisterObserver?
    private static var onChange: (() -> Void)?

    init?() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_NOW),
              let get = dlsym(handle, "DisplayServicesGetBrightness"),
              let set = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
        getBrightness = unsafeBitCast(get, to: GetBrightness.self)
        setBrightness = unsafeBitCast(set, to: SetBrightness.self)
        registerObserver = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications")
            .map { unsafeBitCast($0, to: RegisterObserver.self) }
    }

    static var screen: NSScreen? {
        NSScreen.screens.first { screen in
            displayID(of: screen).map { CGDisplayIsBuiltin($0) != 0 } ?? false
        }
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    var displayID: CGDirectDisplayID? { Self.screen.flatMap(Self.displayID(of:)) }

    /// nil while the built-in display is unavailable, e.g. with the lid closed.
    var brightness: Double? {
        guard let id = displayID else { return nil }
        var value: Float = 0
        return getBrightness(id, &value) == 0 ? Double(value) : nil
    }

    @discardableResult
    func set(_ brightness: Double) -> Bool {
        guard let id = displayID else { return false }
        return setBrightness(id, Float(min(max(brightness, 0), 1))) == 0
    }

    func observe(_ handler: @escaping () -> Void) {
        guard let id = displayID, let registerObserver = registerObserver else { return }
        Self.onChange = handler
        _ = registerObserver(id, nil) { _, _, _, _, _ in
            DispatchQueue.main.async { BuiltInDisplay.onChange?() }
        }
    }
}
