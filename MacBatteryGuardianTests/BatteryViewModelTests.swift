import Testing
import AppKit
@testable import MacBatteryGuardian

/// End-to-end through monitor → view model → alert delivery, with fakes only at
/// the system boundaries (IOKit reading, notifyd, notification center, audio).
@MainActor
@Suite("Alert pipeline")
struct BatteryViewModelTests {
    let defaults = makeIsolatedDefaults()
    let reader = FakeBatteryReader(.available(onBattery(50)))
    let events = FakePowerEventSource()
    let workspace = NotificationCenter()
    let notifier = FakeNotifier()
    let sound = FakeSound()
    let loginItem = FakeLoginItem()

    private func makeViewModel(installed: Bool = false) -> BatteryViewModel {
        BatteryViewModel(
            settings: AppSettings(defaults: defaults),
            monitor: BatteryMonitor(reader: reader, eventSource: events, workspaceCenter: workspace),
            notifier: notifier,
            sound: sound,
            loginItem: loginItem,
            isInstalledInApplicationsFolder: installed
        )
    }

    private func set(_ status: BatteryStatus) {
        reader.result = .available(status)
        events.fire()
    }

    @Test("Spec scenarios 1–9 through the whole pipeline")
    func specificationScenarios() {
        let viewModel = makeViewModel()
        viewModel.start()                                   // 1. 50%
        #expect(notifier.posted.isEmpty)

        set(onBattery(36))                                  // 2. 36%
        #expect(notifier.posted.isEmpty && sound.played.isEmpty)

        set(onBattery(35))                                  // 3. 35%: notification + sound
        #expect(notifier.posted.map(\.alert) == [.low(percentage: 35)])
        #expect(sound.played == ["Glass"])

        set(onBattery(34))                                  // 4. no duplicate
        set(onBattery(25))                                  // 5. no duplicate
        #expect(notifier.posted.count == 1)
        #expect(sound.played.count == 1)

        set(charging(40))                                   // 6. reset; stale banner cleared
        #expect(notifier.removeCount == 1)
        #expect(viewModel.settings.alertLatch == AlertLatch())

        set(onBattery(36))
        set(onBattery(35))                                  // 7. alert again
        #expect(notifier.posted.map(\.alert) == [.low(percentage: 35), .low(percentage: 35)])

        workspace.post(name: NSWorkspace.willSleepNotification, object: nil) // 8. sleep
        reader.result = .available(onBattery(40))
        events.fire()
        #expect(viewModel.batteryState == .available(onBattery(35)))

        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)  // 9. wake → refreshed
        #expect(viewModel.batteryState == .available(onBattery(40)))
        viewModel.stop()
    }

    @Test("Threshold crossed during sleep alerts on wake")
    func crossedDuringSleep() {
        let viewModel = makeViewModel()
        set(onBattery(38))
        viewModel.start()
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        reader.result = .available(onBattery(31))
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(notifier.posted.map(\.alert) == [.low(percentage: 31)])
        viewModel.stop()
    }

    @Test("Restarting the app mid-event does not repeat the alert")
    func restartDoesNotDuplicate() {
        reader.result = .available(onBattery(33))
        let first = makeViewModel()
        first.start()
        first.stop()
        #expect(notifier.posted.count == 1)

        let second = makeViewModel()
        second.start()
        set(onBattery(32))
        #expect(notifier.posted.count == 1)
        second.stop()
    }

    @Test("Sound off: notification only. Notifications off: sound only.")
    func soundAndNotificationToggles() {
        let viewModel = makeViewModel()
        viewModel.settings.soundEnabled = false
        viewModel.start()
        set(onBattery(35))
        #expect(notifier.posted.count == 1)
        #expect(sound.played.isEmpty)

        set(onBattery(40))
        viewModel.settings.soundEnabled = true
        viewModel.settings.notificationsEnabled = false
        set(onBattery(35))
        #expect(notifier.posted.count == 1)
        #expect(sound.played.count == 1)
        viewModel.stop()
    }

    @Test("Alerts disabled: nothing is delivered")
    func alertsDisabled() {
        let viewModel = makeViewModel()
        viewModel.settings.alertsEnabled = false
        viewModel.start()
        set(onBattery(20))
        #expect(notifier.posted.isEmpty && sound.played.isEmpty)
        viewModel.stop()
    }

    @Test("Launch at login is turned on by default only for an installed copy")
    func launchAtLoginDefault() {
        let devBuild = makeViewModel(installed: false)
        devBuild.start()
        #expect(loginItem.setCalls.isEmpty)
        devBuild.stop()

        let installed = makeViewModel(installed: true)
        installed.start()
        #expect(loginItem.setCalls == [true])
        installed.stop()

        // Applied once only, so a user who turns it off is not overridden.
        installed.setLaunchAtLogin(false)
        let relaunch = makeViewModel(installed: true)
        relaunch.start()
        #expect(loginItem.setCalls == [true, false])
        relaunch.stop()
    }

    @Test("Settings persist and are restored")
    func settingsPersist() {
        let settings = AppSettings(defaults: defaults)
        settings.lowThreshold = 30
        settings.resetThreshold = 45
        settings.soundName = "Hero"
        let restored = AppSettings(defaults: defaults)
        #expect(restored.lowThreshold == 30)
        #expect(restored.resetThreshold == 45)
        #expect(restored.soundName == "Hero")
    }

    @Test("Thresholds stay consistent (critical < low < reset)")
    func thresholdInvariants() {
        let settings = AppSettings(defaults: defaults)
        settings.lowThreshold = 50       // reset (40) must move above it
        #expect(settings.resetThreshold > 50)
        settings.lowThreshold = 15       // critical (20) must move below it
        #expect(settings.criticalThreshold < 15)
        settings.resetThreshold = 5      // clamped above low
        #expect(settings.resetThreshold == 16)
        #expect(AppSettings(defaults: defaults).resetThreshold == 16)
    }

    @Test("Corrupt stored thresholds fall back to defaults")
    func corruptDefaults() {
        defaults.set(90, forKey: AppSettings.Key.lowThreshold)
        defaults.set(10, forKey: AppSettings.Key.resetThreshold)
        let settings = AppSettings(defaults: defaults)
        #expect(settings.lowThreshold == 35)
        #expect(settings.resetThreshold == 40)
    }
}
