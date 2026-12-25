import Foundation

/// Speed multiplier for the island's open and close animations.
/// Higher values shorten the spring response while preserving its damping.
enum NotchAnimationSpeed {
    static let minimum = 0.5
    static let maximum = 2.0
    static let step = 0.1
    static let normal = 1.0

    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return normal }
        return min(max(value, minimum), maximum)
    }

    static func response(base: TimeInterval, speed: Double) -> TimeInterval {
        base / clamped(speed)
    }
}

enum NotchAnimationMetrics {
    /// Unscaled spring responses at 1.0x speed.
    static let baseResponse: TimeInterval = 0.28

    static var response: TimeInterval {
        NotchAnimationSpeed.response(base: baseResponse, speed: storedSpeed)
    }

    private static var storedSpeed: Double {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: SettingsKey.notchAnimationSpeed) != nil else {
            return NotchAnimationSpeed.normal
        }
        return NotchAnimationSpeed.clamped(defaults.double(forKey: SettingsKey.notchAnimationSpeed))
    }
}
