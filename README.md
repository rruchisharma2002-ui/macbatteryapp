# Mac Battery Guardian

A small native macOS menu bar app (Swift 6, SwiftUI + AppKit, no third-party
dependencies). It shows a notification and plays a sound when your MacBook
battery drops to **35%** (configurable), once per low-battery event.

```
Title:   Mac Battery Guardian – Low Battery Alert
Message: Your MacBook battery is at 35%. Please connect your charger now to avoid running out of power!
```

## Requirements

| | |
|---|---|
| Runs on | macOS 13 Ventura or later (Apple Silicon and Intel) |
| Built with | Xcode 26.3, macOS SDK 26.2, Swift 6.2 (Swift 6 language mode, strict concurrency) |
| Deployment target | macOS 13.0, the minimum for `SMAppService` (launch at login) |

## How it works

```
 IOKit / notifyd ──notify(3) event──▶ BatteryMonitor ──onStateChange──▶ BatteryViewModel ──▶ AlertPolicy (pure)
 NSWorkspace sleep/wake ───────────▶   (suspend/resume)                       │                     │
                                                                              │              alert? │
                                      StatusBarController ◀── @Published ─────┤                     ▼
                                      MenuBarView / SettingsView               └──▶ NotificationService + SoundService
```

### Battery monitoring API

`BatteryMonitor` reads the battery with `IOPSCopyPowerSourcesInfo` and
`IOPSGetPowerSourceDescription`, Apple's public power-source API, the same data
as the system battery menu. To learn about changes it subscribes to two
documented notify(3) keys with `notify_register_dispatch`:

* `kIOPSNotifyTimeRemaining`: posted when the percentage or time-remaining estimate changes.
* `kIOPSNotifyPowerSource`: posted when switching between AC and battery.

There is no polling loop, extra thread or timer. The process stays blocked in
the run loop until notifyd delivers an event. Each event costs one small IPC
read. The monitor passes a change on only when the **percentage or charge state**
changes, so time-remaining updates alone cause no UI or alert work.

**Fallback.** If event registration fails, the monitor switches to one
`DispatchSourceTimer` (60 s by default, with 10% leeway so the kernel can batch
it with other wake-ups). It always replaces the existing timer and never adds a
second one, which a unit test checks.

**Sleep and wake.** On `NSWorkspace.willSleepNotification`, notify delivery is
suspended (`notify_suspend`) and any timer is cancelled. On `didWakeNotification`
delivery resumes and the battery is read immediately, so a threshold crossed
while asleep is caught on wake.

### Alert rules (`AlertPolicy`, pure and unit tested)

* Alert when the level is **≤ threshold**. Using `≤` rather than `== 35` means
  a jump past the threshold (for example 37% → 33% across sleep) is never missed.
* Alert only while running **on battery**.
* Alert **once** per low-battery event. The state re-arms when the level is
  **≥ 40%**, whether charging or not, and the stale notification is removed.
* The "already alerted" state is saved in UserDefaults, so restarting the app at
  30% does not alert again.
* Optional **critical alert** (off by default, 20%). It takes precedence over the
  low alert and re-arms 5 points above its threshold.

### Sound and notifications

Notifications are posted **silently** through `UNUserNotificationCenter`.
`SoundService` plays the sound (a built-in system sound, "Glass" by default)
with `NSSound`, so you still hear the alert if notification permission is denied
or banners are switched off. The sound is loaded only when an alert fires and is
released when playback ends. A fixed notification identifier means a repeat
replaces the old banner instead of stacking.

### Resource-saving design choices

* AppKit entry point (`NSApplication` + `NSStatusItem`) instead of a SwiftUI
  `App` with scenes, so there are no hidden windows or scene machinery.
* The popover's and settings window's SwiftUI views are **created on open and
  released on close**, so a closed UI uses no memory or CPU.
* The menu bar icon is updated only when the shown value changes, and the
  `NSImage` is replaced only when the symbol changes.
* No Dock icon (`LSUIElement`), and the app is sandboxed with no extra
  entitlements (no network, no file access).
* All closures capture `[weak self]`. A unit test checks that `BatteryMonitor`
  is freed.

## Project layout

```
MacBatteryGuardian/
├── App/            MacBatteryGuardianApp.swift (entry + AppDelegate), StatusBarController, SettingsWindowController
├── Models/         BatteryStatus.swift (+ IOKit parsing), AlertPolicy.swift
├── Services/       BatteryMonitor, NotificationService, SoundService, LaunchAtLoginService
├── ViewModels/     BatteryViewModel.swift
├── Views/          MenuBarView, SettingsView, BatteryStatusView
├── Utilities/      AppSettings (UserDefaults), AppEnvironment + logging
└── Resources/      Assets.xcassets (app icon)
MacBatteryGuardianTests/   42 Swift Testing tests
scripts/            package.sh, measure-performance.sh
```

The Xcode project uses folder-synchronized groups, so new files dropped into
these folders are picked up automatically.

## Build and run

**Xcode:** open `MacBatteryGuardian.xcodeproj` and press **⌘R**. The app appears
in the menu bar only.

**Command line:**

```bash
xcodebuild -project MacBatteryGuardian.xcodeproj -scheme MacBatteryGuardian \
  -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/MacBatteryGuardian.app
```

On first launch macOS asks for notification permission. Click **Allow**.

## Test

```bash
xcodebuild test -project MacBatteryGuardian.xcodeproj -scheme MacBatteryGuardian \
  -derivedDataPath build/DerivedData -destination 'platform=macOS'
```

When it hosts tests, the app starts no monitoring, prompts or login items.

| Spec scenario | Covered by |
|---|---|
| 1–7: 50 → 36 → 35 → 34 → 25 → 40 → 35 | `AlertPolicyTests.specificationSequence`, and end to end in `BatteryViewModelTests.specificationScenarios` (monitor → view model → notification + sound) |
| Drop past the threshold between checks | `dropBetweenChecksIsNotMissed`, `crossedDuringSleep` |
| 8: sleep suspends monitoring | `BatteryMonitorTests.sleepAndWake`, `sleepCancelsTimer` |
| 9: wake refreshes status | `sleepAndWake`, `specificationScenarios` |
| No duplicate after app restart | `restartKeepsLatch`, `restartDoesNotDuplicate` |
| Single timer only in fallback | `pollingFallback` |
| Battery info unavailable or malformed | `transientFailure`, `malformed`, `noBattery` |
| 10: launch at login after restart | Manual, see below |

Manual checks on a real Mac:

1. **Real alert:** Settings → set "Alert when battery reaches" to 1–2% below
   the current level, unplug, and wait for the next 1% drop. The notification and
   sound should arrive once. Plug in until above the reset level and the
   notification is cleared.
2. **Test Notification** button in the popover or Settings.
3. **Sleep/wake:** `log stream --level info --predicate 'subsystem == "com.macbatteryguardian.app"'`,
   close the lid, then open it. You will see "Monitoring suspended for sleep",
   then "resumed after wake" and a fresh battery reading.
4. **Launch at login (scenario 10):** install into `/Applications`, open once
   (this turns on the default *Launch at login: ON* setting), confirm it in
   System Settings → General → Login Items, restart, and the menu bar icon is back.
   Launch at login is turned on automatically only for a copy in /Applications,
   so development builds never register themselves.

## Package as a standalone .app

```bash
scripts/package.sh
# → dist/MacBatteryGuardian.app, dist/MacBatteryGuardian-1.0.0.zip, dist/MacBatteryGuardian-1.0.0.dmg
```

The default build is **ad-hoc signed**. It runs on this Mac; copy it to
`/Applications`. To give it to other people, sign with a Developer ID and notarize:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/package.sh
xcrun notarytool submit dist/MacBatteryGuardian-1.0.0.dmg --keychain-profile <profile> --wait
xcrun stapler staple dist/MacBatteryGuardian-1.0.0.dmg
```

(Release builds already use the hardened runtime, which notarization requires.)
Without notarization, recipients must right-click the app and choose **Open**
the first time.

## Performance validation

PERFORMANCE_RESULTS

Measure it yourself with the app running and the popover closed:

```bash
scripts/measure-performance.sh 600     # 10-minute idle window
```

The script reports Activity Monitor's *Memory* (physical footprint), average CPU
from accumulated CPU time, idle wake-ups and the energy-impact score from `top`.
For Instruments, choose **Product → Profile (⌘I)** in Xcode, then:

* **Time Profiler**: CPU is near zero between events.
* **Allocations / Leaks**: open and close the popover and Settings several
  times. Memory returns to baseline and no leaks are reported.
* **Energy Log** or Activity Monitor's *Energy* tab: Energy Impact ≈ 0.

## Troubleshooting

| Symptom | Fix |
|---|---|
| No banner, but the sound plays | Notifications are denied. Use the popover's **Open Notification Settings** button. |
| "Launch at login" shows *requires approval* | Allow it under System Settings → General → Login Items. |
| Icon shows a plug, "No internal battery" | Desktop Mac. Alerts are inactive by design. |
| Want to see what it's doing | `log stream --level info --predicate 'subsystem == "com.macbatteryguardian.app"'` |
