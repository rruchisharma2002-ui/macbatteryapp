import Testing
import AppKit
@testable import MacBatteryGuardian

@MainActor
@Suite("Battery monitor")
struct BatteryMonitorTests {
    let reader = FakeBatteryReader(.available(onBattery(80)))
    let events = FakePowerEventSource()
    let workspace = NotificationCenter()

    private func makeMonitor() -> (BatteryMonitor, Recorder) {
        let monitor = BatteryMonitor(reader: reader, eventSource: events, workspaceCenter: workspace)
        let recorder = Recorder()
        monitor.onStateChange = { recorder.states.append($0) }
        return (monitor, recorder)
    }

    final class Recorder { var states: [BatteryState] = [] }

    @Test("Starts event-driven with zero timers and publishes the initial reading")
    func startsEventDriven() {
        let (monitor, recorder) = makeMonitor()
        monitor.start()
        #expect(monitor.mode == .eventDriven)
        #expect(monitor.activeTimerCount == 0)
        #expect(recorder.states == [.available(onBattery(80))])
        monitor.stop()
    }

    @Test("Publishes only when percentage or charge state changes")
    func publishesOnlyRelevantChanges() {
        let (monitor, recorder) = makeMonitor()
        monitor.start()

        events.fire()                                        // same value
        reader.result = .available(onBattery(80, minutes: 200))
        events.fire()                                        // only time remaining changed
        reader.result = .available(onBattery(79))
        events.fire()                                        // relevant
        reader.result = .available(charging(79))
        events.fire()                                        // relevant

        #expect(recorder.states == [.available(onBattery(80)), .available(onBattery(79)), .available(charging(79))])
        monitor.stop()
    }

    @Test("Falls back to exactly one 60 s timer when events are unavailable")
    func pollingFallback() {
        events.shouldStart = false
        let (monitor, _) = makeMonitor()
        monitor.start()
        monitor.start() // a second start must not add a timer
        #expect(monitor.mode == .polling(interval: 60))
        #expect(monitor.activeTimerCount == 1)

        monitor.pollingInterval = 120
        #expect(monitor.mode == .polling(interval: 120))
        #expect(monitor.activeTimerCount == 1)

        monitor.stop()
        #expect(monitor.activeTimerCount == 0)
    }

    @Test("Sleep suspends monitoring; wake resumes and refreshes immediately")
    func sleepAndWake() {
        let (monitor, recorder) = makeMonitor()
        monitor.start()

        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(monitor.isSuspended)
        #expect(events.isSuspended)

        // The battery drains while asleep; no events get through.
        reader.result = .available(onBattery(33))
        events.fire()
        #expect(recorder.states.count == 1)

        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(!monitor.isSuspended)
        #expect(!events.isSuspended)
        #expect(recorder.states.last == .available(onBattery(33)))
        monitor.stop()
    }

    @Test("Sleep cancels the fallback timer and wake recreates a single one")
    func sleepCancelsTimer() {
        events.shouldStart = false
        let (monitor, _) = makeMonitor()
        monitor.start()
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(monitor.activeTimerCount == 0)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(monitor.activeTimerCount == 1)
        monitor.stop()
    }

    @Test("A transient read failure keeps the last known state")
    func transientFailure() {
        let (monitor, recorder) = makeMonitor()
        monitor.start()
        reader.result = .unavailable
        events.fire()
        #expect(monitor.state == .available(onBattery(80)))
        #expect(recorder.states.count == 1)
        monitor.stop()
    }

    @Test("A Mac without a battery reports noBattery")
    func noBattery() {
        reader.result = .noBattery
        let (monitor, recorder) = makeMonitor()
        monitor.start()
        #expect(recorder.states == [.noBattery])
        monitor.stop()
    }

    @Test("Forced refresh publishes even when unchanged")
    func forcedRefresh() {
        let (monitor, recorder) = makeMonitor()
        monitor.start()
        monitor.refresh(forcePublish: true)
        #expect(recorder.states.count == 2)
        monitor.stop()
    }

    @Test("Stop removes all observers and event registrations")
    func stopCleansUp() {
        let (monitor, recorder) = makeMonitor()
        monitor.start()
        monitor.stop()
        #expect(monitor.mode == .stopped)
        #expect(!events.isStarted)

        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        reader.result = .available(onBattery(10))
        events.fire()
        #expect(recorder.states.count == 1)
    }

    @Test("Monitor is released when no longer referenced (no retain cycle)")
    func noRetainCycle() {
        weak var weakMonitor: BatteryMonitor?
        do {
            let monitor = BatteryMonitor(reader: reader, eventSource: events, workspaceCenter: workspace)
            monitor.onStateChange = { _ in }
            monitor.start()
            monitor.stop()
            weakMonitor = monitor
        }
        #expect(weakMonitor == nil)
    }
}
