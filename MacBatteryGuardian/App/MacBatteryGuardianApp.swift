import AppKit

/// Entry point.
///
/// A plain AppKit entry point (instead of a SwiftUI `App` with scenes) keeps the
/// process minimal: no hidden windows or scene machinery, just a status item.
/// SwiftUI is loaded only for the popover and settings window, and both are
/// torn down when closed.
@main
@MainActor
enum MacBatteryGuardianApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar only, no Dock icon (LSUIElement)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: BatteryViewModel?
    private var statusBarController: StatusBarController?
    private var settingsWindowController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // When hosting unit tests, do nothing: no monitoring, prompts or login items.
        guard !AppEnvironment.isRunningTests else { return }

        let viewModel = BatteryViewModel(settings: AppSettings())
        let settingsWindowController = SettingsWindowController(viewModel: viewModel)
        statusBarController = StatusBarController(viewModel: viewModel) { [weak settingsWindowController] in
            settingsWindowController?.show()
        }
        self.viewModel = viewModel
        self.settingsWindowController = settingsWindowController

        viewModel.start()
        Log.app.notice("Mac Battery Guardian \(AppEnvironment.version, privacy: .public) started")
    }

    /// Re-opening the app from Finder or Spotlight while it runs shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindowController?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.stop()
        Log.app.notice("Mac Battery Guardian terminated")
    }
}
