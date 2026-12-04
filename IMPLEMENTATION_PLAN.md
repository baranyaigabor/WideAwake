# Implementation Plan — WideAwake (macOS Menu Bar Keep-Awake & Closed-Lid Utility)

> **Instructions for the Agent:** This document is the complete technical implementation plan for `SPEC.md`. Read both `SPEC.md` and this file in full before writing any code. Use the **Project Configuration** values below across all files, Bundle IDs, and commands. All UI copy, code comments, logs, and documentation must be in **English**. Follow the **Phases in Section 7** strictly, running verification builds and tests at the end of every phase.

---

## 0. Project Configuration

- **APP_NAME:** `WideAwake`
- **CLI_NAME:** `wideawake`
- **BUNDLE_ID_PREFIX:** `com.local.wideawake`
- **APP_BUNDLE_ID:** `com.local.wideawake.app`
- **HELPER_BUNDLE_ID:** `com.local.wideawake.helper`
- **MACH_SERVICE_NAME:** `com.local.wideawake.helper.xpc`
- **MIN_MACOS:** `13.0`

---

## 1. Tech Stack & Decisions

| Layer | Technology | Rationale |
|---|---|---|
| **Language** | **Swift 5.10** (Xcode 15/16, Swift 5 language mode) | Native macOS APIs (`IOKit`, `CoreWLAN`, `ServiceManagement`, `Security`), minimal RAM usage, zero runtime overhead. Use Swift 5 language mode to avoid unnecessary strict-concurrency build friction. |
| **UI Framework** | **SwiftUI** (`MenuBarExtra` with `.window` style + `Settings` scene) + minimal `AppKit` bridge | Native menu bar popover, minimalist high-contrast dark UI, native Settings window. |
| **Build System** | **XcodeGen (`project.yml`)** + **`Makefile`** + local **Swift Package (`Packages/SharedKit`)** | Deterministic `project.yml` generation via `xcodegen generate` + `xcodebuild` without manual `.pbxproj` editing. |
| **External Dependencies** | Only **`apple/swift-argument-parser`** (for the CLI target) | The main App and Helper Daemon must have **0 external dependencies** (native `URLSession`, `Foundation`, `Security`). |
| **Privileged Operations** | **Privileged Helper Daemon** (`SMAppService.daemon` + `NSXPCConnection`) | `pmset -a disablesleep 1` and `lowpowermode` require root privileges. One-time approval enables passwordless execution with a Crash Watchdog. |
| **CLI <-> App IPC** | **Unix Domain Socket** (`~/Library/Application Support/WideAwake/control.sock`, permissions `0600`) | Simple, fast, local, requires no network ports or root privileges on the CLI side. |

---

## 2. Directory Structure

```text
.
├── SPEC.md
├── IMPLEMENTATION_PLAN.md
├── Makefile
├── project.yml                         # XcodeGen definition (App, HelperDaemon, CLI, Tests)
├── Packages/
│   └── SharedKit/
│       ├── Package.swift
│       └── Sources/SharedKit/
│           ├── Models/
│           │   ├── AppMode.swift       # closedLidOnline, offline, standard
│           │   ├── AppConfig.swift     # Persistent settings (Codable)
│           │   ├── GuardRule.swift     # Battery & Thermal rules + GuardAction (none/lowPower/sleep)
│           │   ├── WebhookConfig.swift # ntfy, Discord, Telegram (excluding secrets)
│           │   ├── SessionState.swift  # Active state, remaining time, triggers, telemetry
│           │   └── IPCProtocol.swift   # CLI <-> App JSON messages & status --json schema
│           ├── XPC/
│           │   └── HelperXPCProtocol.swift # @objc XPC interface between App and Helper
│           └── Logic/
│               ├── SessionStateMachine.swift # Pure, unit-testable state machine
│               └── CooldownTracker.swift     # Anti-spam notification cooldown tracker
├── Sources/
│   ├── App/
│   │   ├── Info.plist
│   │   ├── App.entitlements
│   │   ├── AppMain.swift               # @main SwiftUI App, MenuBarExtra + Settings
│   │   ├── Core/
│   │   │   ├── SessionCoordinator.swift # Main orchestrator (@MainActor ObservableObject)
│   │   │   ├── ConfigStore.swift        # JSON load/save (Application Support/WideAwake)
│   │   │   ├── KeychainStore.swift      # Security.framework wrapper for tokens/webhooks
│   │   │   └── LaunchAtLoginManager.swift # SMAppService.mainApp
│   │   ├── Power/
│   │   │   ├── AssertionManager.swift   # IOKit IOPMAssertion (standard mode)
│   │   │   ├── PrivilegeBackend.swift   # Protocol (live XPC Helper + test Mock)
│   │   │   └── HelperXPCClient.swift    # SMAppService.daemon registration + XPC client + Heartbeat
│   │   ├── Monitors/
│   │   │   ├── BatteryMonitor.swift     # IOKit.ps (percentage + AC/Battery power state)
│   │   │   ├── ThermalMonitor.swift     # ProcessInfo.thermalState + 30s sustain debounce
│   │   │   ├── WiFiMonitor.swift        # CoreWLAN (SSID, Wi-Fi power toggle) + CoreLocation auth
│   │   │   ├── WiFiKeepAlive.swift      # Optional periodic gateway ping
│   │   │   └── ProcessMonitor.swift     # NSWorkspace + libproc (App Bundle ID, process name, PID)
│   │   ├── Notifications/
│   │   │   ├── NotificationDispatcher.swift # Cooldown + offline fallback (UNUserNotificationCenter)
│   │   │   ├── NtfyClient.swift
│   │   │   ├── DiscordClient.swift
│   │   │   └── TelegramClient.swift
│   │   ├── IPC/
│   │   │   └── UnixSocketServer.swift   # Local control.sock server for CLI
│   │   └── UI/
│   │       ├── Theme.swift              # High-contrast dark design tokens (black bg, green/yellow/red)
│   │       ├── MenuBarIconView.swift    # Dynamic status icon + optional countdown text
│   │       ├── PopoverView.swift        # Main menu bar popover
│   │       └── Settings/
│   │           ├── SettingsRootView.swift
│   │           ├── GeneralSettingsView.swift
│   │           ├── GuardsSettingsView.swift        # Battery + Thermal guard rules
│   │           ├── TriggersSettingsView.swift      # SSID Whitelist + App/Process monitoring
│   │           ├── NotificationsSettingsView.swift # ntfy, Discord, Telegram + Test buttons
│   │           └── CLISettingsView.swift           # Helper status + CLI symlink installer
│   ├── HelperDaemon/
│   │   ├── main.swift                   # Boot-reset (disablesleep 0) + RunLoop + XPC Listener
│   │   ├── HelperDaemon.swift           # HelperXPCProtocol implementation
│   │   ├── PmsetController.swift        # Safe /usr/bin/pmset Process invocations
│   │   ├── CrashWatchdog.swift          # 10s heartbeat timeout -> immediate restore
│   │   ├── LaunchDaemon.plist           # Embedded SMAppService plist
│   │   └── Helper.entitlements
│   └── CLI/
│       ├── main.swift                   # ArgumentParser root command (`on`, `off`, `status`, `notify`)
│       └── UnixSocketClient.swift       # Connects to control.sock
└── Tests/
    └── SharedKitTests/
        ├── SessionStateMachineTests.swift
        ├── CooldownTrackerTests.swift
        ├── IPCProtocolTests.swift
        └── WebhookPayloadTests.swift
```

---

## 3. Critical macOS Technical Details & Pitfalls

### 3.1 Privileged Helper & `pmset` Safety
- **Never use `/bin/sh -c`!** `PmsetController` must invoke `/usr/bin/pmset` directly via `Foundation.Process` using strictly enum-backed argument arrays:
  - Disable closed-lid sleep: `["-a", "disablesleep", "1"]`
  - Restore closed-lid sleep: `["-a", "disablesleep", "0"]`
  - Low Power Mode on/off: `["-a", "lowpowermode", "1"]` / `["-a", "lowpowermode", "0"]`
  - Immediate sleep: `["sleepnow"]`
- **State Restoration:** Before enabling `lowpowermode 1`, read the current state from `pmset -g` so it is only turned back off if WideAwake was the one that enabled it.
- **XPC Client Validation:** In `NSXPCListenerDelegate`, validate the connecting client's code signature / audit token (`SecCodeCopyGuestWithAttributes`) to reject unauthorized local processes.
- **Bundle Layout:** `SMAppService.daemon(plistName:)` expects the plist in `Contents/Library/LaunchDaemons/` and the Helper binary in `Contents/Library/HelperTools/` (or `Contents/MacOS/`) referenced via `BundleProgram`. Configure Copy Files build phases in `project.yml`.

### 3.2 Crash Watchdog (Mandatory Safety Guarantee)
1. On startup (`main.swift`), the Helper Daemon **unconditionally runs** `pmset -a disablesleep 0` (clean state after reboot).
2. While the main app is active in `closedLidOnline` or closed-lid `offline` mode, it calls the Helper's `heartbeat()` XPC method **every 3 seconds**.
3. `CrashWatchdog` in the Helper checks the last heartbeat timestamp every 2 seconds.
4. If `disablesleep` is active AND more than **10 seconds** have elapsed without a heartbeat (or the XPC connection's `invalidationHandler` fires), the Helper immediately executes `pmset -a disablesleep 0` and restores `lowpowermode`.

### 3.3 CoreWLAN & macOS 14+ SSID Permissions
- Starting with macOS 14 (Sonoma), `CWWiFiClient.shared().interface()?.ssid()` **always returns `nil`** unless the app has **Location Services** permission.
- Therefore:
  - Include `NSLocationUsageDescription` in `App/Info.plist` explaining it is used solely to identify trusted Wi-Fi SSIDs.
  - `WiFiMonitor` must use `CLLocationManager`, requesting permission only when the user enables SSID Whitelisting, and surfacing missing-permission status in the UI.
- **Offline Mode Wi-Fi Handling:**
  - Record `wasWifiPoweredOnBeforeOffline: Bool` before calling `CWInterface.setPower(false)`.
  - On exit from Offline mode, only call `setPower(true)` if Wi-Fi was originally on.

### 3.4 Battery, Thermal & Process Monitoring
- **Battery (`BatteryMonitor`):** Use `IOKit.ps` (`IOPSCopyPowerSourcesInfo`, `IOPSCopyPowerSourcesList`, `IOPSGetPowerSourceDescription`) to read `currentCapacity` (%) and `powerSourceState` (`AC Power` vs `Battery Power`). Battery Guard must **only trigger on `Battery Power`**.
- **Thermal (`ThermalMonitor`):** Use the public `ProcessInfo.processInfo.thermalState` API (`.nominal`, `.fair`, `.serious`, `.critical`) and `ProcessInfo.thermalStateDidChangeNotification`. Implement a **30-second sustain timer**: Thermal Guard only triggers if the threshold (`serious` or `critical`) persists continuously for at least 30 seconds. *Do not use private Apple IOHID/SMC C APIs.*
- **Process Monitoring (`ProcessMonitor`):**
  - GUI apps: `NSWorkspace.shared.runningApplications` (`bundleIdentifier`, `localizedName`) + `didLaunchApplicationNotification` / `didTerminateApplicationNotification`.
  - Background processes & PIDs: `Darwin` / `libproc` (`proc_listallpids`, `proc_name`, `kill(pid, 0)`) polled every 3 seconds when CLI/PID triggers are configured.
  - Support a configurable **Grace Period** (e.g., 120 seconds after process exit).

---

## 4. Notifications, Webhook Payloads & Keychain

All secrets are stored in `KeychainStore` (`kSecClassGenericPassword`, service: `com.local.wideawake.app`):
- `ntfy_auth_token`
- `discord_webhook_url`
- `telegram_bot_token`

### 4.1 Payload Specifications
1. **ntfy (`NtfyClient`)**
   - `POST {serverURL}/{topic}`
   - Headers: `Title: WideAwake — {eventTitle}`, `Priority: high` (warning) or `urgent` (critical/sleep), `Tags: warning,battery` / `fire,thermometer`, optional `Authorization: Bearer {token}` (or Basic).
   - Body (UTF-8 plain text): Details (host name, event, current value, action taken).
2. **Discord (`DiscordClient`)**
   - `POST {webhookURL}` (`Content-Type: application/json`)
   - JSON Embed:
     ```json
     {
       "embeds": [{
         "title": "WideAwake — Low Battery",
         "description": "Battery: **18%** (threshold: 20%)\nAction: **Low Power Mode enabled**",
         "color": 16776960,
         "timestamp": "2026-12-22T01:00:00Z",
         "footer": { "text": "MacBook Pro" }
       }]
     }
     ```
   - Colors: Green (info/test) `3066993`, Yellow (warning/LPM) `16776960`, Red (critical/sleep) `15158332`.
3. **Telegram (`TelegramClient`)**
   - `POST https://api.telegram.org/bot{token}/sendMessage` (`Content-Type: application/json`)
   - Body: `{ "chat_id": "{chatId}", "text": "<b>WideAwake</b>\n...", "parse_mode": "HTML", "disable_notification": false }`

### 4.2 Cooldown & Offline Fallback
- `CooldownTracker`: Tracks last sent timestamp per event type (`lowBattery`, `overheating`, `ssidLost`, `timerExpired`). Suppresses duplicate alerts within the configured cooldown window (default: 10 minutes). Manual *Send Test* bypasses cooldown.
- When running in **Offline** mode, deliver a native macOS notification (`UNUserNotificationCenter`) instead of making network requests.

---

## 5. CLI (`wideawake`) & Unix Socket IPC Protocol

- **Socket Path:** `~/Library/Application Support/WideAwake/control.sock`
- **Framing:** Newline-delimited JSON (NDJSON): 1 JSON request line -> 1 JSON response line.

### 5.1 Supported CLI Commands
```text
wideawake on [--closed-lid | --offline | --standard] [--forever | --for <duration> | --until <HH:MM>] [--while-running <name>] [--pid <pid>]
wideawake off
wideawake status [--json]
wideawake notify test
```
*Duration parser (`--for`):* support `30m`, `2h`, `1h30m`, `90s`.

### 5.2 `status --json` Output Schema
```json
{
  "active": true,
  "mode": "closedLidOnline",
  "durationType": "countdown",
  "remainingSeconds": 5120,
  "startedAt": "2026-12-22T00:00:00Z",
  "expiresAt": "2026-12-22T02:00:00Z",
  "activeTriggers": ["manual", "process:Docker Desktop"],
  "system": {
    "wifiEnabled": true,
    "ssid": "HomeWiFi",
    "ssidTrusted": true,
    "batteryPercent": 84,
    "onACPower": false,
    "lowPowerMode": false,
    "thermalState": "nominal"
  },
  "helperConnected": true
}
```
*If the main app is not running (socket unavailable), print a clear error to `stderr` and exit with code `1`.*

---

## 6. UI/UX Specification (SwiftUI, English)

- **Visual Style:** Minimalist, high-contrast dark interface (deep black/charcoal background, crisp white typography, monospaced digits for countdowns and telemetry, clean dividers).
- **Semantic Status Colors:**
  - Gray: Inactive
  - Green: Active (`closedLidOnline` or `standard`)
  - Yellow: Active (`offline` mode, `Low Power Mode` engaged, or < 5 minutes remaining)
  - Red: Alert state (low battery / overheating threshold reached, or Helper error)
- **Popover Layout (~320px wide):**
  1. Header: Status dot + `WideAwake` + current status / remaining time + Master Toggle.
  2. Mode Selector: 3 segmented/card options (`Closed-Lid + Wi-Fi`, `Offline`, `Standard`; Offline includes sub-toggle *Keep awake when lid is closed*).
  3. Duration Selector: Quick buttons (`∞`, `15m`, `30m`, `1h`, `2h`, `4h`, `8h`) + `Custom / Until` disclosure.
  4. Live Telemetry Bar: Wi-Fi SSID (with trusted badge), Battery % + charging icon, Thermal state, active monitored process count.
  5. Footer: `Settings (⌘,)` and `Quit (⌘Q)`.
- **Right click / Option+click on menu bar icon:** Instant toggle using the last used mode and duration.
- **Settings Window (TabView):**
  1. *General:* Launch at Login, show countdown in menu bar toggle, Wi-Fi Keep-Alive ping toggle & interval.
  2. *Guards:* Battery Guard (toggle, % threshold slider, action picker: `None / Low Power Mode / Sleep`), Thermal Guard (toggle, level picker: `Serious / Critical`, action picker: `None / Low Power Mode / Sleep`).
  3. *Triggers:* SSID Whitelist (quick-add current SSID button, list, Location permission status), App & Process triggers (running apps picker + custom process name + Grace Period).
  4. *Notifications:* Separate sections for ntfy, Discord, Telegram; event toggles; cooldown minutes; per-channel *Send Test* button.
  5. *System & CLI:* Privileged Helper install/status control, CLI install button (`/usr/local/bin/wideawake` symlink status).

---

## 7. Execution Phases

Complete each phase fully and run its verification commands before proceeding to the next.

### Phase 1: Project Scaffolding & SharedKit
- Create `project.yml`, `Makefile` (`generate`, `build`, `test`, `clean`), and `Packages/SharedKit`.
- Implement all models (`AppMode`, `AppConfig`, `GuardRule`, `WebhookConfig`, `SessionState`, `IPCProtocol`, `HelperXPCProtocol`), `SessionStateMachine`, and `CooldownTracker`.
- Write unit tests for `SessionStateMachine` and `CooldownTracker`.
- **Verify:** `swift test --package-path Packages/SharedKit` passes.

### Phase 2: System Monitors & Standard Assertions
- Implement `ConfigStore`, `KeychainStore`, `AssertionManager` (`IOKit`), `BatteryMonitor` (`IOKit.ps`), `ThermalMonitor` (`ProcessInfo` + 30s sustain), `WiFiMonitor` (`CoreWLAN` + `CoreLocation`), `WiFiKeepAlive`, and `ProcessMonitor` (`NSWorkspace` + `libproc`).
- Define `PrivilegeBackend` protocol + `MockPrivilegeBackend` for testing.

### Phase 3: Privileged Helper Daemon & Crash Watchdog
- Implement `HelperDaemon` target: `PmsetController` (strict enum-based `/usr/bin/pmset` calls), `CrashWatchdog` (10s timeout + boot-reset), `HelperDaemon` (XPC server + client validation), and `LaunchDaemon.plist`.
- Implement `HelperXPCClient` in the main app (`SMAppService.daemon` registration, 3s heartbeat, auto-reconnect).

### Phase 4: Notification Engine (ntfy, Discord, Telegram)
- Implement `NtfyClient`, `DiscordClient`, `TelegramClient`, and `NotificationDispatcher` (Keychain lookup, cooldown, offline fallback via `UNUserNotificationCenter`).
- Write unit tests for HTTP request/payload generation across all three channels using a mocked `URLProtocol`.

### Phase 5: SessionCoordinator, Unix Socket IPC & CLI
- Wire all monitors, `PrivilegeBackend`, and `NotificationDispatcher` into `SessionCoordinator`.
- Implement `UnixSocketServer` (`control.sock`, `0600`) and the `CLI` target (`swift-argument-parser`, `UnixSocketClient`).
- **Verify:** `make generate && make build && make test` passes.

### Phase 6: SwiftUI Menu Bar UI & Settings
- Implement `Theme`, `MenuBarIconView`, `PopoverView`, and the 5-tab `SettingsRootView` (all English copy).
- Wire `LaunchAtLoginManager` and the CLI symlink installer helper.

### Phase 7: Final Verification & Documentation
- Run a clean `xcodebuild` and all unit tests.
- Create `BUILD_AND_SIGN.md` in the repository root documenting local Xcode code signing (Team ID) setup for activating the `SMAppService` Helper Daemon, plus a manual QA checklist:
  1. Closed-lid + continuous `ping` / SSH test.
  2. Offline mode: Wi-Fi turns off and restores to original state.
  3. Crash Watchdog test: `kill -9` main app -> after 15s, `pmset -g | grep SleepDisabled` reports `0`.
  4. SSID Whitelist test: switching to a non-whitelisted network/hotspot automatically stops the session.
  5. CLI test: `wideawake on --closed-lid --for 1m`, `status --json`, `notify test`, `off`.