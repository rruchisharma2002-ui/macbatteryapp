import AppKit
import SwiftUI

/// Shows the settings window on demand and releases it when closed.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let viewModel: BatteryViewModel
    private var window: NSWindow?

    init(viewModel: BatteryViewModel) {
        self.viewModel = viewModel
    }

    func show() {
        if window == nil {
            let hostingController = NSHostingController(
                rootView: SettingsView(viewModel: viewModel, settings: viewModel.settings)
            )
            hostingController.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: hostingController)
            window.title = "Mac Battery Guardian Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        viewModel.refreshForDisplay() // refresh permission, login item and battery state

        // Accessory apps must activate explicitly to bring a window to the front.
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Release the window and its SwiftUI hierarchy once closing completes.
        DispatchQueue.main.async { [weak self] in
            self?.window?.contentViewController = nil
            self?.window = nil
        }
    }
}
