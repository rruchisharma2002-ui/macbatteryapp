import Foundation
@testable import MacBatteryGuardian

func onBattery(_ percentage: Int, minutes: Int? = nil) -> BatteryStatus {
    BatteryStatus(percentage: percentage, chargeState: .discharging, minutesToEmpty: minutes, minutesToFull: nil)
}

func charging(_ percentage: Int) -> BatteryStatus {
    BatteryStatus(percentage: percentage, chargeState: .charging, minutesToEmpty: nil, minutesToFull: nil)
}

/// Returns whatever reading the test sets. Never used by the app itself.
final class FakeBatteryReader: BatteryReading {
    var result: BatteryReadResult
    private(set) var readCount = 0

    init(_ result: BatteryReadResult) { self.result = result }

    func read() -> BatteryReadResult {
        readCount += 1
        return result
    }
}

@MainActor
final class FakePowerEventSource: PowerEventSource {
    var shouldStart = true
    private(set) var isStarted = false
    private(set) var isSuspended = false
    private(set) var startCount = 0
    private var handler: (@MainActor () -> Void)?

    func start(handler: @escaping @MainActor () -> Void) -> Bool {
        startCount += 1
        guard shouldStart else { return false }
        self.handler = handler
        isStarted = true
        return true
    }

    func suspend() { isSuspended = true }
    func resume() { isSuspended = false }

    func stop() {
        handler = nil
        isStarted = false
        isSuspended = false
    }

    /// Simulates notifyd delivering a power-source notification. Like the real
    /// notify(3) source, nothing is delivered while suspended.
    func fire() {
        guard isStarted, !isSuspended else { return }
        handler?()
    }
}

@MainActor
final class FakeNotifier: AlertNotifying {
    var authorization: NotificationAuthorization = .authorized
    private(set) var posted: [(alert: BatteryAlert, isTest: Bool)] = []
    private(set) var removeCount = 0
    private(set) var requestCount = 0

    func currentAuthorization() async -> NotificationAuthorization { authorization }

    func requestAuthorizationIfNeeded() async -> NotificationAuthorization {
        requestCount += 1
        if authorization == .notDetermined { authorization = .authorized }
        return authorization
    }

    func post(_ alert: BatteryAlert, isTest: Bool) { posted.append((alert, isTest)) }
    func removeDeliveredAlerts() { removeCount += 1 }
}

@MainActor
final class FakeSound: SoundPlaying {
    private(set) var played: [String] = []
    func play(named name: String) -> Bool {
        played.append(name)
        return true
    }
}

@MainActor
final class FakeLoginItem: LaunchAtLoginControlling {
    var status: LaunchAtLoginStatus = .disabled
    private(set) var setCalls: [Bool] = []
    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        status = enabled ? .enabled : .disabled
    }
}

func makeIsolatedDefaults() -> UserDefaults {
    let suite = "MacBatteryGuardianTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}
