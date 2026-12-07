import AppKit
import SwiftUI
import Combine

/// Owns the menu bar item and its popover.
///
/// The popover and its SwiftUI view tree are created when opened and released
/// when closed, so a closed popover costs no memory or rendering work.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let viewModel: BatteryViewModel
    private let openSettings: () -> Void
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()
    private var currentSymbolName: String?

    init(viewModel: BatteryViewModel, openSettings: @escaping () -> Void) {
        self.viewModel = viewModel
        self.openSettings = openSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }

        // Fires only when one of these values changes.
        Publishers.CombineLatest3(
            viewModel.$batteryState,
            viewModel.settings.$showPercentageInMenuBar,
            viewModel.settings.$lowThreshold
        )
        .sink { [weak self] state, showPercentage, lowThreshold in
            self?.updateButton(state: state, showPercentage: showPercentage, lowThreshold: lowThreshold)
        }
        .store(in: &cancellables)
    }

    // MARK: Menu bar button

    private func updateButton(state: BatteryState, showPercentage: Bool, lowThreshold: Int) {
        guard let button = statusItem.button else { return }

        let symbolName: String
        var title = ""
        var isLow = false
        var accessibility = "Mac Battery Guardian"

        switch state {
        case .unknown:
            symbolName = "battery.0"
            title = showPercentage ? " --" : ""
        case .noBattery:
            symbolName = "powerplug"
            accessibility += ", no battery"
        case .available(let status):
            symbolName = Self.symbolName(for: status)
            title = showPercentage ? " \(status.percentage)%" : ""
            isLow = status.isOnBattery && status.percentage <= lowThreshold
            accessibility += ", battery \(status.percentage) percent, \(status.chargeState.label)"
        }

        if symbolName != currentSymbolName {
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            image?.isTemplate = true
            button.image = image
            currentSymbolName = symbolName
        }
        if button.title != title { button.title = title }
        button.contentTintColor = isLow ? .systemRed : nil
        button.setAccessibilityLabel(accessibility)
        button.toolTip = accessibility
    }

    private static func symbolName(for status: BatteryStatus) -> String {
        if status.chargeState == .charging { return "battery.100.bolt" }
        switch status.percentage {
        case 88...: return "battery.100"
        case 63..<88: return "battery.75"
        case 38..<63: return "battery.50"
        case 13..<38: return "battery.25"
        default: return "battery.0"
        }
    }

    // MARK: Popover

    @objc private func togglePopover(_ sender: Any?) {
        if let popover, popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }

        let rootView = MenuBarView(
            viewModel: viewModel,
            settings: viewModel.settings,
            openSettings: { [weak self] in
                self?.popover?.performClose(nil)
                self?.openSettings()
            },
            quit: { NSApp.terminate(nil) }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = hostingController
        popover.delegate = self
        self.popover = popover

        viewModel.refreshForDisplay()
        // Activate so the transient popover receives focus and closes on outside clicks.
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the SwiftUI hierarchy; it is rebuilt on next open.
        popover?.contentViewController = nil
        popover = nil
    }
}
