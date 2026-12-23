import Cocoa

final class BrightnessSliderView: NSView {
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let titleLabel = NSTextField(labelWithString: "Brightness")
    private let valueLabel = NSTextField(labelWithString: "")
    private let onChange: (Double) -> Void

    init(onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 58))
        autoresizingMask = .width

        titleLabel.font = .menuFont(ofSize: 0)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor

        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.isContinuous = true
        slider.numberOfTickMarks = 3
        slider.setAccessibilityLabel("Brightness")

        for view in [titleLabel, valueLabel, slider] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            valueLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
            slider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            slider.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(position: Double?, text: String) {
        slider.isEnabled = position != nil
        if let position = position, abs(slider.doubleValue - position) > 0.001 {
            slider.doubleValue = position
        }
        valueLabel.stringValue = text
    }

    @objc private func sliderMoved() {
        // Snap to 100% so plain full brightness is easy to hit.
        let value = slider.doubleValue
        let snapped = abs(value - BrightnessScale.xdrStart) < 0.015 ? BrightnessScale.xdrStart : value
        onChange(snapped)
    }
}
