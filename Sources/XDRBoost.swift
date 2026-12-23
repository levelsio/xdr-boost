import Cocoa
import MetalKit

/// Brightens the built-in display by scaling its transfer table past 1.0. The table
/// applies after window compositing, so Space transitions and screenshots are
/// unaffected. A 1×1 EDR window makes macOS open the brightness headroom.
final class XDRBoost: NSObject, MTKViewDelegate {
    private struct Table {
        var red: [Float], green: [Float], blue: [Float]

        func scaled(by factor: Float) -> Table {
            Table(red: red.map { $0 * factor }, green: green.map { $0 * factor }, blue: blue.map { $0 * factor })
        }
    }

    private let display: BuiltInDisplay
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var window: NSWindow?
    private var baseTable: Table?
    private var level = 1.0

    var isEngaged: Bool { window != nil }

    init?(display: BuiltInDisplay) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.display = display
        self.device = device
        commandQueue = queue
    }

    func set(_ boost: Double) {
        level = boost
        guard let screen = BuiltInDisplay.screen else { return }
        if window == nil {
            baseTable = readTable()
            window = makeHeadroomWindow(on: screen)
        }
        writeTable()
    }

    func disengage() {
        level = 1
        writeTable()
        closeWindow()
    }

    /// macOS resets the table on wake and display changes; puts the boost back.
    func refresh() {
        guard level > 1 else { return }
        guard let screen = BuiltInDisplay.screen else { return closeWindow() }  // lid closed
        guard let window = window else { return set(level) }

        let origin = headroomOrigin(on: screen)
        if window.frame.origin != origin { window.setFrameOrigin(origin) }
        if !window.isVisible { window.orderFrontRegardless() }
        if let current = readTable(), !matchesBoost(current) {
            baseTable = current
            writeTable()
        }
    }

    private func closeWindow() {
        window?.orderOut(nil)
        window = nil
        baseTable = nil
    }

    // MARK: - Transfer table

    // Boost is in linear light while the table holds display-encoded values.
    private var tableFactor: Float { Float(pow(level, 1 / 2.2)) }

    private func readTable() -> Table? {
        guard let id = display.displayID else { return nil }
        let capacity = CGDisplayGammaTableCapacity(id)
        var red = [Float](repeating: 0, count: Int(capacity)), green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        return Table(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))),
                     blue: Array(blue.prefix(Int(count))))
    }

    private func writeTable() {
        guard let id = display.displayID, let table = baseTable?.scaled(by: tableFactor) else { return }
        let result = CGSetDisplayTransferByTable(id, UInt32(table.red.count), table.red, table.green, table.blue)
        if result != .success { fputs("Could not set the display transfer table: \(result.rawValue)\n", stderr) }
    }

    // Values read back are clamped to 1, so compare only the darker part.
    private func matchesBoost(_ current: Table) -> Bool {
        guard let expected = baseTable?.scaled(by: tableFactor), expected.red.count == current.red.count else { return false }
        let index = current.red.count / 4
        return abs(expected.red[index] - current.red[index]) < 0.005
            && abs(expected.green[index] - current.green[index]) < 0.005
            && abs(expected.blue[index] - current.blue[index]) < 0.005
    }

    // MARK: - Headroom window

    // The top-left pixel sits behind the rounded display corner.
    private func headroomOrigin(on screen: NSScreen) -> NSPoint {
        NSPoint(x: screen.frame.minX, y: screen.frame.maxY - 1)
    }

    private func makeHeadroomWindow(on screen: NSScreen) -> NSWindow {
        let size = NSSize(width: 1, height: 1)
        let window = NSWindow(contentRect: NSRect(origin: headroomOrigin(on: screen), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let view = MTKView(frame: NSRect(origin: .zero, size: size), device: device)
        view.colorPixelFormat = .rgba16Float
        view.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        view.preferredFramesPerSecond = 10
        view.clearColor = MTLClearColor(red: 4, green: 4, blue: 4, alpha: 1)
        (view.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = true
        view.delegate = self
        window.contentView = view
        window.orderFrontRegardless()
        return window
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor,
              let buffer = commandQueue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.endEncoding()
        if let drawable = view.currentDrawable { buffer.present(drawable) }
        buffer.commit()
    }
}
