import Foundation
import os

enum AppEnvironment {
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.macbatteryguardian.app"

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    /// True when the binary is hosting the unit-test bundle. The app then
    /// starts no monitoring, UI or login-item side effects.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Launch-at-login is only enabled automatically for an installed copy, so
    /// development builds in DerivedData or build/ never register themselves.
    static var isInstalledInApplicationsFolder: Bool {
        let parent = Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path
        return parent == "/Applications" || parent.hasSuffix("/Applications")
    }
}

enum Log {
    static let battery = Logger(subsystem: AppEnvironment.bundleIdentifier, category: "battery")
    static let alerts = Logger(subsystem: AppEnvironment.bundleIdentifier, category: "alerts")
    static let notifications = Logger(subsystem: AppEnvironment.bundleIdentifier, category: "notifications")
    static let sound = Logger(subsystem: AppEnvironment.bundleIdentifier, category: "sound")
    static let app = Logger(subsystem: AppEnvironment.bundleIdentifier, category: "app")
}
