import Cocoa

/// Replaces the system brightness indicator while the brightness keys are remapped.
final class BrightnessHUD {
    private let panel: NSPanel
    private let sliderView: BrightnessSliderView
    private var hideTimer: Timer?

    init(onChange: @escaping (Double) -> Void) {
        sliderView = BrightnessSliderView(onChange: onChange)
        let size = NSSize(width: 300, height: 74)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .popover
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 20)
        sliderView.frame = NSRect(x: 4, y: 6, width: size.width - 8, height: 58)
        background.addSubview(sliderView)
        panel.contentView = background
    }

    // A layer corner radius does not clip the blur behind the window; a mask does.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    func update(position: Double?, text: String) {
        sliderView.update(position: position, text: text)
    }

    func show() {
        guard let screen = BuiltInDisplay.screen else { return }
        let area = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 12,
                                     y: area.maxY - panel.frame.height - 8))
        panel.animator().alphaValue = 1
        panel.orderFrontRegardless()
        scheduleHide()
    }

    private func scheduleHide() {
        hideTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: false) { [weak self] _ in self?.hideUnlessInUse() }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func hideUnlessInUse() {
        if panel.frame.contains(NSEvent.mouseLocation) {
            scheduleHide()
            return
        }
        hideTimer = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, self.hideTimer == nil else { return }
            self.panel.orderOut(nil)
        })
    }
}
