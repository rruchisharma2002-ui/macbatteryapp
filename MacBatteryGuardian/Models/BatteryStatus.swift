import Foundation
import IOKit.ps

/// How the internal battery is currently being powered.
enum ChargeState: Equatable, Sendable {
    /// Running on battery power.
    case discharging
    /// Connected to external power and charging.
    case charging
    /// Connected to external power and full.
    case charged
    /// Connected to external power but charging is paused
    /// (for example Optimized Battery Charging holding at 80%).
    case notCharging

    var isOnExternalPower: Bool { self != .discharging }

    var label: String {
        switch self {
        case .discharging: return "On Battery"
        case .charging: return "Charging"
        case .charged: return "Fully Charged"
        case .notCharging: return "Plugged In, Not Charging"
        }
    }

    var symbolName: String {
        switch self {
        case .discharging: return "battery.50"
        case .charging: return "bolt.fill"
        case .charged: return "powerplug.fill"
        case .notCharging: return "powerplug"
        }
    }
}

/// A snapshot of the internal battery.
struct BatteryStatus: Equatable, Sendable {
    /// Charge level, 0–100.
    var percentage: Int
    var chargeState: ChargeState
    /// Estimated minutes until empty (only while discharging and once macOS has an estimate).
    var minutesToEmpty: Int?
    /// Estimated minutes until full (only while charging and once macOS has an estimate).
    var minutesToFull: Int?

    var isOnBattery: Bool { chargeState == .discharging }

    /// Whether the fields that drive alerts and the menu bar icon differ.
    /// Time-remaining estimates are deliberately excluded: they change often and
    /// must not cause UI or alert work on their own.
    func hasRelevantChanges(comparedTo other: BatteryStatus) -> Bool {
        percentage != other.percentage || chargeState != other.chargeState
    }
}

extension BatteryStatus {
    /// Parses an IOKit power-source description dictionary
    /// (as returned by `IOPSGetPowerSourceDescription`). Returns `nil` if the
    /// dictionary lacks usable capacity information.
    init?(powerSourceDescription description: [String: Any]) {
        guard let current = description[kIOPSCurrentCapacityKey] as? Int,
              let maximum = description[kIOPSMaxCapacityKey] as? Int,
              maximum > 0, current >= 0
        else { return nil }

        // Apple power sources publish both values in percent (max is usually 100),
        // so this is a single integer division in practice.
        let rawPercentage = Int((Double(current) * 100 / Double(maximum)).rounded())
        let percentage = min(max(rawPercentage, 0), 100)

        let isOnExternalPower = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false
        let isCharged = (description[kIOPSIsChargedKey] as? Bool) ?? false

        let chargeState: ChargeState
        if !isOnExternalPower {
            chargeState = .discharging
        } else if isCharging {
            chargeState = .charging
        } else if isCharged || percentage >= 100 {
            chargeState = .charged
        } else {
            chargeState = .notCharging
        }

        self.init(
            percentage: percentage,
            chargeState: chargeState,
            minutesToEmpty: chargeState == .discharging ? Self.validMinutes(description[kIOPSTimeToEmptyKey]) : nil,
            minutesToFull: chargeState == .charging ? Self.validMinutes(description[kIOPSTimeToFullChargeKey]) : nil
        )
    }

    /// IOKit reports -1 while it is still calculating an estimate.
    private static func validMinutes(_ value: Any?) -> Int? {
        guard let minutes = value as? Int, minutes > 0, minutes < 48 * 60 else { return nil }
        return minutes
    }
}

/// What the app currently knows about the battery.
enum BatteryState: Equatable, Sendable {
    /// Not read yet.
    case unknown
    /// This Mac has no internal battery (for example a Mac mini or iMac).
    case noBattery
    case available(BatteryStatus)

    var status: BatteryStatus? {
        if case .available(let status) = self { return status }
        return nil
    }
}

/// Result of a single read of the power-source information.
enum BatteryReadResult: Equatable, Sendable {
    case available(BatteryStatus)
    case noBattery
    /// The information was temporarily unavailable or malformed.
    case unavailable
}
