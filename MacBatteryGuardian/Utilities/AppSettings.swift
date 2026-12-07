import Foundation
import Combine

/// User preferences, persisted in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    enum Key {
        static let alertsEnabled = "alertsEnabled"
        static let lowThreshold = "lowThreshold"
        static let resetThreshold = "resetThreshold"
        static let criticalAlertEnabled = "criticalAlertEnabled"
        static let criticalThreshold = "criticalThreshold"
        static let notificationsEnabled = "notificationsEnabled"
        static let soundEnabled = "soundEnabled"
        static let soundName = "soundName"
        static let pollingInterval = "pollingInterval"
        static let showPercentageInMenuBar = "showPercentageInMenuBar"
        static let hasAppliedLaunchAtLoginDefault = "hasAppliedLaunchAtLoginDefault"
        static let latchLowFired = "alertLatch.lowFired"
        static let latchCriticalFired = "alertLatch.criticalFired"
    }

    static let lowThresholdRange = 10...80
    static let resetThresholdMaximum = 95
    static let criticalThresholdMinimum = 5
    static let pollingIntervalOptions: [TimeInterval] = [60, 120, 300]

    static let defaultValues: [String: Any] = [
        Key.alertsEnabled: true,
        Key.lowThreshold: 35,
        Key.resetThreshold: 40,
        Key.criticalAlertEnabled: false,
        Key.criticalThreshold: 20,
        Key.notificationsEnabled: true,
        Key.soundEnabled: true,
        Key.soundName: SoundService.defaultSoundName,
        Key.pollingInterval: 60.0,
        Key.showPercentageInMenuBar: true,
        Key.hasAppliedLaunchAtLoginDefault: false,
    ]

    private let defaults: UserDefaults

    @Published var alertsEnabled: Bool {
        didSet { defaults.set(alertsEnabled, forKey: Key.alertsEnabled) }
    }

    /// Alert when the battery reaches or drops below this level.
    @Published var lowThreshold: Int {
        didSet {
            let clamped = min(max(lowThreshold, Self.lowThresholdRange.lowerBound), Self.lowThresholdRange.upperBound)
            if clamped != lowThreshold { lowThreshold = clamped }
            // Keep critical < low < reset.
            if resetThreshold <= lowThreshold { resetThreshold = min(lowThreshold + 5, Self.resetThresholdMaximum) }
            if criticalThreshold >= lowThreshold { criticalThreshold = max(lowThreshold - 5, Self.criticalThresholdMinimum) }
            defaults.set(lowThreshold, forKey: Key.lowThreshold)
        }
    }

    /// Re-arm the alert once the battery is back at or above this level.
    @Published var resetThreshold: Int {
        didSet {
            let clamped = min(max(resetThreshold, lowThreshold + 1), Self.resetThresholdMaximum)
            if clamped != resetThreshold { resetThreshold = clamped }
            defaults.set(resetThreshold, forKey: Key.resetThreshold)
        }
    }

    @Published var criticalAlertEnabled: Bool {
        didSet { defaults.set(criticalAlertEnabled, forKey: Key.criticalAlertEnabled) }
    }

    @Published var criticalThreshold: Int {
        didSet {
            let clamped = min(max(criticalThreshold, Self.criticalThresholdMinimum), lowThreshold - 1)
            if clamped != criticalThreshold { criticalThreshold = clamped }
            defaults.set(criticalThreshold, forKey: Key.criticalThreshold)
        }
    }

    @Published var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Key.notificationsEnabled) }
    }

    @Published var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Key.soundEnabled) }
    }

    @Published var soundName: String {
        didSet { defaults.set(soundName, forKey: Key.soundName) }
    }

    /// Only used if event-driven monitoring is unavailable.
    @Published var pollingInterval: TimeInterval {
        didSet { defaults.set(pollingInterval, forKey: Key.pollingInterval) }
    }

    @Published var showPercentageInMenuBar: Bool {
        didSet { defaults.set(showPercentageInMenuBar, forKey: Key.showPercentageInMenuBar) }
    }

    /// Whether the "launch at login: on" default has been applied (or the user chose).
    var hasAppliedLaunchAtLoginDefault: Bool {
        get { defaults.bool(forKey: Key.hasAppliedLaunchAtLoginDefault) }
        set { defaults.set(newValue, forKey: Key.hasAppliedLaunchAtLoginDefault) }
    }

    /// Persisted so an app restart during a low-battery event does not repeat the alert.
    var alertLatch: AlertLatch {
        get {
            AlertLatch(
                lowFired: defaults.bool(forKey: Key.latchLowFired),
                criticalFired: defaults.bool(forKey: Key.latchCriticalFired)
            )
        }
        set {
            defaults.set(newValue.lowFired, forKey: Key.latchLowFired)
            defaults.set(newValue.criticalFired, forKey: Key.latchCriticalFired)
        }
    }

    var alertConfiguration: AlertConfiguration {
        AlertConfiguration(
            lowThreshold: lowThreshold,
            resetThreshold: resetThreshold,
            criticalEnabled: criticalAlertEnabled,
            criticalThreshold: criticalThreshold
        )
    }

    init(defaults: UserDefaults = .standard) {
        defaults.register(defaults: Self.defaultValues)
        self.defaults = defaults

        alertsEnabled = defaults.bool(forKey: Key.alertsEnabled)
        notificationsEnabled = defaults.bool(forKey: Key.notificationsEnabled)
        soundEnabled = defaults.bool(forKey: Key.soundEnabled)
        criticalAlertEnabled = defaults.bool(forKey: Key.criticalAlertEnabled)
        showPercentageInMenuBar = defaults.bool(forKey: Key.showPercentageInMenuBar)

        let storedSound = defaults.string(forKey: Key.soundName) ?? SoundService.defaultSoundName
        soundName = SoundService.systemSoundNames.contains(storedSound) ? storedSound : SoundService.defaultSoundName

        let storedInterval = defaults.double(forKey: Key.pollingInterval)
        pollingInterval = Self.pollingIntervalOptions.contains(storedInterval) ? storedInterval : 60

        // Fall back to defaults if stored thresholds are out of range or inconsistent.
        let low = defaults.integer(forKey: Key.lowThreshold)
        let reset = defaults.integer(forKey: Key.resetThreshold)
        let critical = defaults.integer(forKey: Key.criticalThreshold)
        let valid = Self.lowThresholdRange.contains(low)
            && reset > low && reset <= Self.resetThresholdMaximum
            && critical >= Self.criticalThresholdMinimum && critical < low
        lowThreshold = valid ? low : 35
        resetThreshold = valid ? reset : 40
        criticalThreshold = valid ? critical : 20
    }
}
