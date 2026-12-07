import SwiftUI

/// Current battery level, charge state and a level bar with the alert threshold marked.
struct BatteryStatusView: View {
    let state: BatteryState
    let lowThreshold: Int
    let criticalThreshold: Int?

    var body: some View {
        switch state {
        case .unknown:
            Label("Reading battery…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .noBattery:
            VStack(alignment: .leading, spacing: 4) {
                Label("No internal battery detected", systemImage: "powerplug")
                    .font(.headline)
                Text("Battery alerts are inactive on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .available(let status):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(status.percentage)%")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(levelColor(for: status))
                    Spacer()
                    Label(status.chargeState.label, systemImage: status.chargeState.symbolName)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                BatteryLevelBar(
                    percentage: status.percentage,
                    threshold: lowThreshold,
                    color: levelColor(for: status)
                )
                if let detail = timeDetail(for: status) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Battery \(status.percentage) percent, \(status.chargeState.label)")
        }
    }

    private func levelColor(for status: BatteryStatus) -> Color {
        if status.chargeState.isOnExternalPower { return .green }
        if let criticalThreshold, status.percentage <= criticalThreshold { return .red }
        if status.percentage <= lowThreshold { return .orange }
        return .green
    }

    private func timeDetail(for status: BatteryStatus) -> String? {
        if let minutes = status.minutesToEmpty { return "\(Self.format(minutes)) remaining" }
        if let minutes = status.minutesToFull { return "\(Self.format(minutes)) until full" }
        if status.chargeState == .discharging { return "Estimating time remaining…" }
        return nil
    }

    private static func format(_ minutes: Int) -> String {
        let hours = minutes / 60
        let mins = minutes % 60
        return hours > 0 ? "\(hours) h \(mins) min" : "\(mins) min"
    }
}

/// A capsule level bar with a tick at the alert threshold.
struct BatteryLevelBar: View {
    let percentage: Int
    let threshold: Int
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(color.gradient)
                    .frame(width: max(6, width * CGFloat(percentage) / 100))
                Rectangle()
                    .fill(Color.primary.opacity(0.45))
                    .frame(width: 1.5)
                    .offset(x: width * CGFloat(threshold) / 100)
                    .help("Alert threshold: \(threshold)%")
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
