import Foundation

/// One 0...1 slider scale: the lower half is regular display brightness,
/// the upper half is XDR boost on top of full brightness.
struct BrightnessScale {
    static let xdrStart = 0.5
    static let coarseStep = 1.0 / 16
    static let fineStep = 1.0 / 64

    let maxBoost: Double

    func position(brightness: Double, boost: Double) -> Double {
        guard boost > 1, maxBoost > 1 else {
            return min(max(brightness, 0), 1) * Self.xdrStart
        }
        let fraction = min(log(boost) / log(maxBoost), 1)
        return Self.xdrStart + fraction * (1 - Self.xdrStart)
    }

    // Boost is exponential so that equal slider steps look equally bright.
    func levels(at position: Double) -> (brightness: Double, boost: Double) {
        let position = min(max(position, 0), 1)
        guard position > Self.xdrStart else { return (position / Self.xdrStart, 1) }
        let fraction = (position - Self.xdrStart) / (1 - Self.xdrStart)
        return (1, pow(maxBoost, fraction))
    }

    func boost(_ boost: Double, steppedBy delta: Double) -> Double {
        guard maxBoost > 1 else { return 1 }
        let fraction = min(max(log(boost) / log(maxBoost) + delta, 0), 1)
        return fraction < 0.001 ? 1 : pow(maxBoost, fraction)
    }
}
