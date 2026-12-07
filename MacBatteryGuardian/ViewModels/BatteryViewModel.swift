import Foundation
import Combine
import os

/// Connects the battery monitor, alert policy and delivery services to the UI.
/// Holds no UI code; views observe it.
@MainActor
final class BatteryViewModel: ObservableObject {
    @Published private(set) var batteryState: BatteryState = .unknown
    @Published private(set) var notificationAuthorization: NotificationAuthorization = .notDetermined
    @Published private(set) var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    @Published private(set) var launchAtLoginError: String?
    @Published private(set) var monitoringMode: BatteryMonitor.Mode = .stopped
    @Published private(set) var lastAlertDate: Date?

    let settings: AppSettings

    private let monitor: BatteryMonitor
    private let notifier: AlertNotifying
    private let sound: SoundPlaying
    private let loginItem: LaunchAtLoginControlling
    private let isInstalledInApplicationsFolder: Bool
    private var cancellables = Set<AnyCancellable>()
    private var isStarted = false

    init(
        settings: AppSettings,
        monitor: BatteryMonitor = BatteryMonitor(),
        notifier: AlertNotifying = NotificationService(),
        sound: SoundPlaying = SoundService(),
        loginItem: LaunchAtLoginControlling = LaunchAtLoginService(),
        isInstalledInApplicationsFolder: Bool = AppEnvironment.isInstalledInApplicationsFolder
    ) {
        self.settings = settings
        self.monitor = monitor
        self.notifier = notifier
        self.sound = sound
        self.loginItem = loginItem
        self.isInstalledInApplicationsFolder = isInstalledInApplicationsFolder
    }

    // MARK: Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        monitor.pollingInterval = settings.pollingInterval
        monitor.onStateChange = { [weak self] state in
            self?.handle(state)
        }
        settings.$pollingInterval
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] interval in self?.monitor.pollingInterval = interval }
            .store(in: &cancellables)

        monitor.start()
        monitoringMode = monitor.mode

        applyLaunchAtLoginDefaultIfNeeded()
        launchAtLoginStatus = loginItem.status

        // Ask up front (once), so a real alert later is not swallowed by a permission prompt.
        if settings.alertsEnabled && settings.notificationsEnabled {
            Task { notificationAuthorization = await notifier.requestAuthorizationIfNeeded() }
        } else {
            Task { notificationAuthorization = await notifier.currentAuthorization() }
        }
    }

    func stop() {
        monitor.stop()
        monitor.onStateChange = nil
        cancellables.removeAll()
        monitoringMode = .stopped
        isStarted = false
    }

    /// Called when the popover opens: fresh numbers (incl. time remaining) and permission state.
    func refreshForDisplay() {
        monitor.refresh(forcePublish: true)
        monitoringMode = monitor.mode
        launchAtLoginStatus = loginItem.status
        Task { notificationAuthorization = await notifier.currentAuthorization() }
    }

    // MARK: Alerts

    private func handle(_ state: BatteryState) {
        if batteryState != state { batteryState = state }
        guard case .available(let status) = state else {
            Log.battery.info("Battery state: \(String(describing: state), privacy: .public)")
            return
        }
        Log.battery.info("Battery \(status.percentage)%, \(status.chargeState.label, privacy: .public)")
        evaluateAlerts(for: status)
    }

    private func evaluateAlerts(for status: BatteryStatus) {
        guard settings.alertsEnabled else { return }

        let previous = settings.alertLatch
        let result = AlertPolicy.evaluate(status: status, latch: previous, configuration: settings.alertConfiguration)

        if result.latch != previous {
            settings.alertLatch = result.latch
            if previous.lowFired && !result.latch.lowFired {
                Log.alerts.notice("Battery at \(status.percentage)%: alert re-armed")
                notifier.removeDeliveredAlerts()
            }
        }
        if let alert = result.alert {
            Log.alerts.notice("Alert triggered at \(alert.percentage)%")
            deliver(alert, isTest: false)
        }
    }

    private func deliver(_ alert: BatteryAlert, isTest: Bool) {
        if settings.soundEnabled {
            sound.play(named: settings.soundName)
        }
        if settings.notificationsEnabled || isTest {
            notifier.post(alert, isTest: isTest)
        }
        lastAlertDate = Date()
    }

    func sendTestNotification() {
        let alert = BatteryAlert.low(percentage: settings.lowThreshold)
        Task {
            notificationAuthorization = await notifier.requestAuthorizationIfNeeded()
            deliver(alert, isTest: true)
        }
    }

    func previewSound() {
        sound.play(named: settings.soundName)
    }

    func requestNotificationPermission() {
        Task { notificationAuthorization = await notifier.requestAuthorizationIfNeeded() }
    }

    // MARK: Launch at login

    func setLaunchAtLogin(_ enabled: Bool) {
        settings.hasAppliedLaunchAtLoginDefault = true // an explicit user choice wins
        do {
            try loginItem.setEnabled(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
            Log.app.error("Launch at login change failed: \(error.localizedDescription, privacy: .public)")
        }
        launchAtLoginStatus = loginItem.status
    }

    /// Applies the "Launch at login: ON" default once, for an installed copy only.
    private func applyLaunchAtLoginDefaultIfNeeded() {
        guard !settings.hasAppliedLaunchAtLoginDefault, isInstalledInApplicationsFolder else { return }
        settings.hasAppliedLaunchAtLoginDefault = true
        guard loginItem.status == .disabled else { return }
        do {
            try loginItem.setEnabled(true)
        } catch {
            launchAtLoginError = error.localizedDescription
            Log.app.error("Could not enable launch at login: \(error.localizedDescription, privacy: .public)")
        }
    }
}
