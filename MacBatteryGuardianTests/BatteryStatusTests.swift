import Testing
import IOKit.ps
@testable import MacBatteryGuardian

@Suite("IOKit power-source parsing")
struct BatteryStatusTests {
    private func description(current: Int = 91, max: Int = 100, source: String = kIOPSBatteryPowerValue,
                             charging: Bool = false, charged: Bool? = nil,
                             toEmpty: Int = 311, toFull: Int = 0) -> [String: Any] {
        var d: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: current,
            kIOPSMaxCapacityKey: max,
            kIOPSPowerSourceStateKey: source,
            kIOPSIsChargingKey: charging,
            kIOPSTimeToEmptyKey: toEmpty,
            kIOPSTimeToFullChargeKey: toFull,
        ]
        if let charged { d[kIOPSIsChargedKey] = charged }
        return d
    }

    @Test func discharging() throws {
        let status = try #require(BatteryStatus(powerSourceDescription: description()))
        #expect(status.percentage == 91)
        #expect(status.chargeState == .discharging)
        #expect(status.minutesToEmpty == 311)
        #expect(status.minutesToFull == nil)
    }

    @Test func chargingState() throws {
        let status = try #require(BatteryStatus(powerSourceDescription:
            description(current: 50, source: kIOPSACPowerValue, charging: true, toEmpty: -1, toFull: 75)))
        #expect(status.chargeState == .charging)
        #expect(status.minutesToFull == 75)
        #expect(status.minutesToEmpty == nil)
    }

    @Test func chargedState() throws {
        let status = try #require(BatteryStatus(powerSourceDescription:
            description(current: 100, source: kIOPSACPowerValue, charged: true)))
        #expect(status.chargeState == .charged)
    }

    @Test("Plugged in but held (Optimized Battery Charging)")
    func notChargingState() throws {
        let status = try #require(BatteryStatus(powerSourceDescription:
            description(current: 80, source: kIOPSACPowerValue)))
        #expect(status.chargeState == .notCharging)
    }

    @Test("Capacity in mAh is converted to percent")
    func mAhCapacity() throws {
        let status = try #require(BatteryStatus(powerSourceDescription: description(current: 1749, max: 5000)))
        #expect(status.percentage == 35)
    }

    @Test("-1 (still calculating) time estimate becomes nil")
    func calculatingEstimate() throws {
        let status = try #require(BatteryStatus(powerSourceDescription: description(toEmpty: -1)))
        #expect(status.minutesToEmpty == nil)
    }

    @Test("Malformed dictionaries are rejected instead of crashing")
    func malformed() {
        #expect(BatteryStatus(powerSourceDescription: [:]) == nil)
        #expect(BatteryStatus(powerSourceDescription: description(max: 0)) == nil)
        #expect(BatteryStatus(powerSourceDescription: [kIOPSCurrentCapacityKey: "x", kIOPSMaxCapacityKey: 100]) == nil)
    }

    @Test("Only percentage and charge state count as relevant changes")
    func relevance() {
        #expect(!onBattery(50, minutes: 100).hasRelevantChanges(comparedTo: onBattery(50, minutes: 90)))
        #expect(onBattery(50).hasRelevantChanges(comparedTo: onBattery(49)))
        #expect(onBattery(50).hasRelevantChanges(comparedTo: charging(50)))
    }

    @Test("The real IOKit reader returns a sane value on this machine")
    func liveReader() {
        switch IOKitBatteryReader().read() {
        case .available(let status):
            #expect((0...100).contains(status.percentage))
        case .noBattery, .unavailable:
            break // valid on desktop Macs; must simply not crash
        }
    }
}
