import Foundation

/// User-configurable alert thresholds.
struct AlertConfiguration: Equatable, Sendable {
    var lowThreshold: Int = 35
    var resetThreshold: Int = 40
    var criticalEnabled: Bool = false
    var criticalThreshold: Int = 20

    /// The critical alert re-arms once the battery climbs this many points above
    /// the critical threshold, so a second deep discharge is reported again.
    static let criticalRearmMargin = 5
}

/// Remembers which alerts have already fired during the current low-battery event.
/// Persisted so that restarting the app does not repeat an alert.
struct AlertLatch: Equatable, Sendable {
    var lowFired = false
    var criticalFired = false
}

/// An alert to deliver to the user.
enum BatteryAlert: Equatable, Sendable {
    case low(percentage: Int)
    case critical(percentage: Int)

    var percentage: Int {
        switch self {
        case .low(let percentage), .critical(let percentage): return percentage
        }
    }

    var title: String {
        switch self {
        case .low: return "Mac Battery Guardian – Low Battery Alert"
        case .critical: return "Mac Battery Guardian – Critical Battery Alert"
        }
    }

    var message: String {
        switch self {
        case .low(let percentage):
            return "Your MacBook battery is at \(percentage)%. Please connect your charger now to avoid running out of power!"
        case .critical(let percentage):
            return "Your MacBook battery is critically low at \(percentage)%. Connect your charger immediately to avoid losing unsaved work!"
        }
    }

    var notificationIdentifier: String {
        switch self {
        case .low: return "com.macbatteryguardian.alert.low"
        case .critical: return "com.macbatteryguardian.alert.critical"
        }
    }
}

/// Pure, side-effect-free alert decision logic (fully unit tested).
enum AlertPolicy {
    struct Result: Equatable {
        var alert: BatteryAlert?
        var latch: AlertLatch
    }

    /// Decides whether `status` should raise an alert.
    ///
    /// The comparison is `<=` rather than `==`, so a reading that jumps past the
    /// threshold (for example 37% → 33% across sleep) still alerts exactly once.
    static func evaluate(status: BatteryStatus, latch: AlertLatch, configuration: AlertConfiguration) -> Result {
        var latch = latch
        let percentage = status.percentage

        // 1. Re-arm, whether charging or not.
        if percentage >= configuration.resetThreshold {
            latch.lowFired = false
            latch.criticalFired = false
        } else if latch.criticalFired,
                  percentage >= configuration.criticalThreshold + AlertConfiguration.criticalRearmMargin {
            latch.criticalFired = false
        }

        // 2. Only warn while actually running on battery.
        guard status.isOnBattery else { return Result(alert: nil, latch: latch) }

        // 3. Critical takes precedence and also consumes the low alert,
        //    so the user never gets a "35%" message after a "20%" one.
        if configuration.criticalEnabled, percentage <= configuration.criticalThreshold, !latch.criticalFired {
            latch.criticalFired = true
            latch.lowFired = true
            return Result(alert: .critical(percentage: percentage), latch: latch)
        }

        if percentage <= configuration.lowThreshold, !latch.lowFired {
            latch.lowFired = true
            return Result(alert: .low(percentage: percentage), latch: latch)
        }

        return Result(alert: nil, latch: latch)
    }
}
