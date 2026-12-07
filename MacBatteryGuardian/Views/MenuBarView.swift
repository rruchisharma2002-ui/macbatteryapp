import SwiftUI
import AppKit

/// Content of the menu bar popover.
struct MenuBarView: View {
    @ObservedObject var viewModel: BatteryViewModel
    @ObservedObject var settings: AppSettings
    let openSettings: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            BatteryStatusView(
                state: viewModel.batteryState,
                lowThreshold: settings.lowThreshold,
                criticalThreshold: settings.criticalAlertEnabled ? settings.criticalThreshold : nil
            )

            Divider()

            VStack(spacing: 6) {
                InfoRow(title: "Alert threshold", value: "\(settings.lowThreshold)%  ·  resets at \(settings.resetThreshold)%")
                InfoRow(title: "Critical alert", value: settings.criticalAlertEnabled ? "\(settings.criticalThreshold)%" : "Off")
                InfoRow(title: "Notification sound", value: settings.soundEnabled ? settings.soundName : "Off")
                InfoRow(title: "Monitoring", value: viewModel.monitoringMode.shortDescription)
            }

            Toggle(isOn: $settings.alertsEnabled) {
                Text("Low-battery alerts").fontWeight(.medium)
            }
            .toggleStyle(.switch)

            if viewModel.notificationAuthorization == .denied && settings.notificationsEnabled {
                PermissionWarning()
            }

            Divider()

            HStack {
                Button {
                    viewModel.sendTestNotification()
                } label: {
                    Label("Test Notification", systemImage: "bell.badge")
                }
                Spacer()
                Button {
                    openSettings()
                } label: {
                    Label("Settings…", systemImage: "gearshape")
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            Button(role: .destructive) {
                quit()
            } label: {
                Text("Quit Mac Battery Guardian")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(16)
        .frame(width: 310)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Mac Battery Guardian").font(.headline)
                Text(settings.alertsEnabled ? "Watching your battery" : "Alerts paused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

/// Shown when the user has denied notification permission.
struct PermissionWarning: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Notifications are turned off for Mac Battery Guardian. The alert sound will still play.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Notification Settings") {
                NotificationService.openSystemNotificationSettings()
            }
            .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension BatteryMonitor.Mode {
    var shortDescription: String {
        switch self {
        case .stopped: return "Stopped"
        case .eventDriven: return "Event-driven"
        case .polling(let interval): return "Every \(Int(interval)) s"
        }
    }

    var longDescription: String {
        switch self {
        case .stopped: return "Stopped"
        case .eventDriven: return "Event-driven (IOKit power-source notifications)"
        case .polling(let interval): return "Polling every \(Int(interval)) seconds (fallback)"
        }
    }
}
