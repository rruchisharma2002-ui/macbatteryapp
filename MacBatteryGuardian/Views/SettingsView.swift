import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: BatteryViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            alertsSection
            notificationsSection
            soundSection
            generalSection
            monitoringSection
        }
        .formStyle(.grouped)
        // Fixed size fits a 13" display; the grouped form scrolls if needed.
        .frame(width: 460, height: 620)
    }

    // MARK: Sections

    private var alertsSection: some View {
        Section {
            Toggle("Enable low-battery alerts", isOn: $settings.alertsEnabled)

            Stepper(value: $settings.lowThreshold, in: AppSettings.lowThresholdRange) {
                LabeledContent("Alert when battery reaches", value: "\(settings.lowThreshold)%")
            }
            Stepper(value: $settings.resetThreshold,
                    in: (settings.lowThreshold + 1)...AppSettings.resetThresholdMaximum) {
                LabeledContent("Reset alert when battery reaches", value: "\(settings.resetThreshold)%")
            }

            Toggle("Critical battery alert", isOn: $settings.criticalAlertEnabled)
            if settings.criticalAlertEnabled {
                Stepper(value: $settings.criticalThreshold,
                        in: AppSettings.criticalThresholdMinimum...(settings.lowThreshold - 1)) {
                    LabeledContent("Critical alert at", value: "\(settings.criticalThreshold)%")
                }
            }
        } header: {
            Text("Alerts")
        } footer: {
            Text("You get one alert per low-battery event, and only while running on battery. It re-arms once the battery is back at \(settings.resetThreshold)% or higher.")
        }
    }

    private var notificationsSection: some View {
        Section("Notifications") {
            Toggle("Show notifications", isOn: $settings.notificationsEnabled)
            LabeledContent("Permission") {
                switch viewModel.notificationAuthorization {
                case .authorized:
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .denied:
                    HStack {
                        Label("Denied", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                        Button("Open Settings") { NotificationService.openSystemNotificationSettings() }
                    }
                case .notDetermined:
                    Button("Allow Notifications…") { viewModel.requestNotificationPermission() }
                }
            }
            Button {
                viewModel.sendTestNotification()
            } label: {
                Label("Send Test Notification", systemImage: "bell.badge")
            }
        }
    }

    private var soundSection: some View {
        Section("Sound") {
            Toggle("Play alert sound", isOn: $settings.soundEnabled)
            HStack {
                Picker("Sound", selection: $settings.soundName) {
                    ForEach(SoundService.systemSoundNames, id: \.self) { Text($0).tag($0) }
                }
                Button {
                    viewModel.previewSound()
                } label: {
                    Image(systemName: "play.fill")
                }
                .help("Preview sound")
            }
            .disabled(!settings.soundEnabled)
        }
    }

    private var generalSection: some View {
        Section("General") {
            Toggle("Launch at login", isOn: Binding(
                get: { viewModel.launchAtLoginStatus != .disabled },
                set: { viewModel.setLaunchAtLogin($0) }
            ))
            if viewModel.launchAtLoginStatus == .requiresApproval {
                HStack {
                    Text("Allow Mac Battery Guardian in Login Items to finish.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Login Items") { LaunchAtLoginService.openLoginItemsSettings() }
                        .controlSize(.small)
                }
            }
            if let error = viewModel.launchAtLoginError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Toggle("Show percentage in menu bar", isOn: $settings.showPercentageInMenuBar)
        }
    }

    private var monitoringSection: some View {
        Section {
            LabeledContent("Mode", value: viewModel.monitoringMode.longDescription)
            Picker("Fallback check interval", selection: $settings.pollingInterval) {
                ForEach(AppSettings.pollingIntervalOptions, id: \.self) { seconds in
                    Text(seconds < 120 ? "\(Int(seconds)) seconds" : "\(Int(seconds / 60)) minutes").tag(seconds)
                }
            }
            LabeledContent("Version", value: AppEnvironment.version)
        } header: {
            Text("Monitoring")
        } footer: {
            Text("macOS notifies the app whenever the battery level or power source changes, so no polling is needed. The check interval applies only if those notifications are unavailable.")
        }
    }
}
