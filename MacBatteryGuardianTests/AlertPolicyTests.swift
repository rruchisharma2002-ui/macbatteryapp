import Testing
@testable import MacBatteryGuardian

@Suite("Alert policy")
struct AlertPolicyTests {
    let defaults = AlertConfiguration() // 35% alert, 40% reset, critical off

    /// Feeds a sequence of readings and returns the alert produced at each step.
    private func run(_ readings: [BatteryStatus], configuration: AlertConfiguration? = nil,
                     latch: AlertLatch = AlertLatch()) -> [BatteryAlert?] {
        var latch = latch
        return readings.map { status in
            let result = AlertPolicy.evaluate(status: status, latch: latch, configuration: configuration ?? defaults)
            latch = result.latch
            return result.alert
        }
    }

    /// Spec scenarios 1–7, in order.
    @Test("50 → 36 → 35 → 34 → 25 → 40 → 35 alerts exactly twice")
    func specificationSequence() {
        let alerts = run([50, 36, 35, 34, 25, 40, 35].map { onBattery($0) })
        #expect(alerts == [
            nil,                     // 1. 50%: no alert
            nil,                     // 2. 36%: no alert
            .low(percentage: 35),    // 3. 35%: alert
            nil,                     // 4. 34%: no duplicate
            nil,                     // 5. 25%: no duplicate
            nil,                     // 6. 40%: reset (no alert)
            .low(percentage: 35),    // 7. 35% again: new alert
        ])
    }

    @Test("Reset happens at 40%, not 39%")
    func resetBoundary() {
        let alerts = run([35, 39, 35, 40, 35].map { onBattery($0) })
        #expect(alerts == [.low(percentage: 35), nil, nil, nil, .low(percentage: 35)])
    }

    @Test("A drop past the threshold between readings still alerts once")
    func dropBetweenChecksIsNotMissed() {
        let alerts = run([37, 31, 30].map { onBattery($0) })
        #expect(alerts == [nil, .low(percentage: 31), nil])
    }

    @Test("Starting below the threshold alerts once")
    func launchBelowThreshold() {
        let alerts = run([22, 21].map { onBattery($0) })
        #expect(alerts == [.low(percentage: 22), nil])
    }

    @Test("No alert while on external power; alert when unplugged while low")
    func externalPower() {
        let alerts = run([charging(30), charging(31), onBattery(31)])
        #expect(alerts == [nil, nil, .low(percentage: 31)])
    }

    @Test("Charging to the reset level re-arms the alert")
    func resetWhileCharging() {
        let alerts = run([onBattery(35), charging(38), charging(40), onBattery(36), onBattery(35)])
        #expect(alerts == [.low(percentage: 35), nil, nil, nil, .low(percentage: 35)])
    }

    @Test("Unplugging after a partial charge (below reset) does not repeat the alert")
    func partialChargeDoesNotRearm() {
        let alerts = run([onBattery(35), charging(38), onBattery(37), onBattery(35)])
        #expect(alerts == [.low(percentage: 35), nil, nil, nil])
    }

    @Test("Persisted latch prevents a repeat after an app restart")
    func restartKeepsLatch() {
        let alerts = run([onBattery(30)], latch: AlertLatch(lowFired: true, criticalFired: false))
        #expect(alerts == [nil])
    }

    @Test("Critical alert fires once at its threshold after the low alert")
    func criticalAfterLow() {
        var config = defaults
        config.criticalEnabled = true
        let alerts = run([36, 35, 25, 20, 19, 10].map { onBattery($0) }, configuration: config)
        #expect(alerts == [nil, .low(percentage: 35), nil, .critical(percentage: 20), nil, nil])
    }

    @Test("A jump straight to critical sends only the critical alert")
    func jumpToCritical() {
        var config = defaults
        config.criticalEnabled = true
        let alerts = run([41, 18, 30, 34].map { onBattery($0) }, configuration: config)
        #expect(alerts == [nil, .critical(percentage: 18), nil, nil])
    }

    @Test("Critical re-arms 5 points above its threshold")
    func criticalRearm() {
        var config = defaults
        config.criticalEnabled = true
        let alerts = run([onBattery(20), charging(25), onBattery(24), onBattery(20)], configuration: config)
        #expect(alerts == [.critical(percentage: 20), nil, nil, .critical(percentage: 20)])
    }

    @Test("Critical disabled: no critical alert")
    func criticalDisabled() {
        let alerts = run([35, 20, 5].map { onBattery($0) })
        #expect(alerts == [.low(percentage: 35), nil, nil])
    }

    @Test("Custom thresholds are respected")
    func customThresholds() {
        let config = AlertConfiguration(lowThreshold: 50, resetThreshold: 60, criticalEnabled: false, criticalThreshold: 20)
        let alerts = run([51, 50, 59, 60, 50].map { onBattery($0) }, configuration: config)
        #expect(alerts == [nil, .low(percentage: 50), nil, nil, .low(percentage: 50)])
    }

    @Test("Alert text matches the specification")
    func alertText() {
        let alert = BatteryAlert.low(percentage: 35)
        #expect(alert.title == "Mac Battery Guardian – Low Battery Alert")
        #expect(alert.message == "Your MacBook battery is at 35%. Please connect your charger now to avoid running out of power!")
    }
}
