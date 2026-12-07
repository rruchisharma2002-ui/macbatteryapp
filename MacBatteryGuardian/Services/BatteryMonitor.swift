import AppKit
import IOKit.ps
import notify
import os

// MARK: - Reading

/// Reads the current battery information.
protocol BatteryReading {
    func read() -> BatteryReadResult
}

/// Reads the internal battery through IOKit's power-source API.
/// A read is a single IPC round trip to `powerd` plus a small dictionary lookup.
struct IOKitBatteryReader: BatteryReading {
    func read() -> BatteryReadResult {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return .unavailable }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any],
                (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            else { continue }

            if let isPresent = description[kIOPSIsPresentKey] as? Bool, !isPresent {
                return .noBattery
            }
            guard let status = BatteryStatus(powerSourceDescription: description) else {
                return .unavailable
            }
            return .available(status)
        }
        return .noBattery
    }
}

// MARK: - Change events

/// Delivers a callback when the power-source information changes.
@MainActor
protocol PowerEventSource: AnyObject {
    /// Starts delivering events. Returns `false` if event delivery is unavailable.
    func start(handler: @escaping @MainActor () -> Void) -> Bool
    func suspend()
    func resume()
    func stop()
}

/// Event-driven power-source notifications via notify(3), the mechanism
/// IOKit documents for these keys. The process sleeps until notifyd wakes it:
/// no polling, no threads, no timers.
@MainActor
final class NotifyPowerEventSource: PowerEventSource {
    /// - `kIOPSNotifyTimeRemaining`: posted when percent or time remaining changes
    ///   (what `IOPSNotificationCreateRunLoopSource` uses internally).
    /// - `kIOPSNotifyPowerSource`: posted when switching between AC and battery.
    private static let keys = [kIOPSNotifyTimeRemaining, kIOPSNotifyPowerSource]

    private var tokens: [Int32] = []
    private var isSuspended = false

    func start(handler: @escaping @MainActor () -> Void) -> Bool {
        stop()
        for key in Self.keys {
            var token: Int32 = -1
            let status = notify_register_dispatch(key, &token, DispatchQueue.main) { _ in
                MainActor.assumeIsolated { handler() }
            }
            guard status == NOTIFY_STATUS_OK else {
                Log.battery.error("notify_register_dispatch(\(key, privacy: .public)) failed: \(status)")
                stop()
                return false
            }
            tokens.append(token)
        }
        return true
    }

    /// Holds delivery while asleep; notifyd coalesces anything posted meanwhile.
    func suspend() {
        guard !isSuspended else { return }
        tokens.forEach { notify_suspend($0) }
        isSuspended = true
    }

    func resume() {
        guard isSuspended else { return }
        tokens.forEach { notify_resume($0) }
        isSuspended = false
    }

    func stop() {
        tokens.forEach { notify_cancel($0) }
        tokens.removeAll()
        isSuspended = false
    }
}

// MARK: - Monitor

/// Tracks the internal battery and publishes only relevant changes.
///
/// Normal operation is fully event-driven. If event registration fails, it falls
/// back to a single cancellable, coalescing timer (default 60 s). While the Mac
/// sleeps, events are suspended and the timer is cancelled; on wake, it re-reads
/// immediately so a threshold crossed during sleep is caught.
@MainActor
final class BatteryMonitor {
    enum Mode: Equatable {
        case stopped
        case eventDriven
        case polling(interval: TimeInterval)
    }

    /// Last known battery state. Kept across transient read failures.
    private(set) var state: BatteryState = .unknown
    private(set) var mode: Mode = .stopped
    private(set) var isSuspended = false
    /// 0 in event-driven mode, 1 in polling mode, 0 while asleep.
    var activeTimerCount: Int { pollTimer == nil ? 0 : 1 }

    /// Called on the main actor only when percentage, charge state or
    /// availability changes (or when a refresh is forced).
    var onStateChange: ((BatteryState) -> Void)?

    /// Used only in polling fallback mode.
    var pollingInterval: TimeInterval {
        didSet {
            guard pollingInterval != oldValue, case .polling = mode else { return }
            mode = .polling(interval: pollingInterval)
            if !isSuspended { startPollTimer() }
        }
    }

    private let reader: BatteryReading
    private let eventSource: PowerEventSource
    private let workspaceCenter: NotificationCenter
    private var pollTimer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    init(
        reader: BatteryReading = IOKitBatteryReader(),
        eventSource: PowerEventSource = NotifyPowerEventSource(),
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        pollingInterval: TimeInterval = 60
    ) {
        self.reader = reader
        self.eventSource = eventSource
        self.workspaceCenter = workspaceCenter
        self.pollingInterval = pollingInterval
    }

    func start() {
        guard mode == .stopped else { return }
        observeSleepAndWake()
        beginMonitoring()
        refresh()
    }

    func stop() {
        eventSource.stop()
        cancelPollTimer()
        observers.forEach(workspaceCenter.removeObserver)
        observers.removeAll()
        mode = .stopped
        isSuspended = false
    }

    /// Reads the battery once. Publishes only on relevant change unless `forcePublish`.
    func refresh(forcePublish: Bool = false) {
        switch reader.read() {
        case .available(let status):
            apply(.available(status), forcePublish: forcePublish)
        case .noBattery:
            apply(.noBattery, forcePublish: forcePublish)
        case .unavailable:
            // Keep the last known state; the next event or poll will retry.
            Log.battery.notice("Battery information temporarily unavailable; keeping last known state")
            if forcePublish { onStateChange?(state) }
        }
    }

    // MARK: Sleep / wake

    func suspend() {
        guard mode != .stopped, !isSuspended else { return }
        isSuspended = true
        eventSource.suspend()
        cancelPollTimer()
        Log.battery.info("Monitoring suspended for sleep")
    }

    func resume() {
        guard mode != .stopped, isSuspended else { return }
        isSuspended = false
        switch mode {
        case .eventDriven: eventSource.resume()
        case .polling: startPollTimer()
        case .stopped: break
        }
        Log.battery.info("Monitoring resumed after wake")
        refresh()
    }

    // MARK: Private

    private func apply(_ newState: BatteryState, forcePublish: Bool) {
        let isRelevant = Self.isRelevantChange(from: state, to: newState)
        state = newState // always keep the freshest numbers, e.g. time remaining
        if isRelevant || forcePublish {
            onStateChange?(newState)
        }
    }

    static func isRelevantChange(from old: BatteryState, to new: BatteryState) -> Bool {
        if case .available(let a) = old, case .available(let b) = new {
            return a.hasRelevantChanges(comparedTo: b)
        }
        return old != new
    }

    private func beginMonitoring() {
        let started = eventSource.start { [weak self] in
            guard let self, !self.isSuspended else { return }
            self.refresh()
        }
        if started {
            mode = .eventDriven
            Log.battery.notice("Monitoring mode: event-driven (IOKit power-source notifications)")
        } else {
            mode = .polling(interval: pollingInterval)
            startPollTimer()
            Log.battery.notice("Event registration failed; polling every \(Int(self.pollingInterval)) s")
        }
    }

    /// The only timer in the app, and only in fallback mode. Always replaces,
    /// never adds, so there can never be more than one.
    private func startPollTimer() {
        cancelPollTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // Generous leeway lets the kernel coalesce this wake-up with others.
        let leeway = DispatchTimeInterval.seconds(max(1, Int(pollingInterval / 10)))
        timer.schedule(deadline: .now() + pollingInterval, repeating: pollingInterval, leeway: leeway)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.resume()
        pollTimer = timer
    }

    private func cancelPollTimer() {
        pollTimer?.cancel()
        pollTimer = nil
    }

    private func observeSleepAndWake() {
        observers = [
            observe(NSWorkspace.willSleepNotification) { $0.suspend() },
            observe(NSWorkspace.didWakeNotification) { $0.resume() },
        ]
    }

    private func observe(
        _ name: Notification.Name,
        perform action: @escaping @MainActor @Sendable (BatteryMonitor) -> Void
    ) -> NSObjectProtocol {
        workspaceCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            guard let monitor = self else { return }
            // NSWorkspace posts these on the main thread; hop there defensively otherwise.
            if Thread.isMainThread {
                MainActor.assumeIsolated { action(monitor) }
            } else {
                Task { @MainActor in action(monitor) }
            }
        }
    }
}
