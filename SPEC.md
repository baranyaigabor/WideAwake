# WideAwake — macOS Menu Bar Keep-Awake & Closed-Lid Utility

## 1. Overview & Goal
**WideAwake** is a lightweight, native macOS menu bar application that prevents a Mac from going to sleep — **even when the laptop lid is closed while keeping Wi-Fi and network connections continuously active** — combined with configurable hardware guards, remote webhook alerts, and CLI control for reliable 24/7 background operation.

---

## 2. Core Features

### 2.1 Operating Modes
| Mode | Lid Closed? | Wi-Fi / Internet | Typical Use Case |
|---|---|---|---|
| **Closed-Lid + Online** *(Primary)* | Stays awake (built-in display turns off) | Stays active | SSH, local servers, downloads, remote access |
| **Offline / Isolated** | Configurable (open or closed lid) | Disabled (`CoreWLAN`) | Local rendering, builds, offline processing |
| **Standard** | Normal macOS sleep on lid close | System default | Classic keep-awake while lid is open |

*When Offline mode is deactivated, the app automatically restores the Wi-Fi interface to its previous power state.*

### 2.2 Duration Management
- **Indefinite (`∞`):** Runs until manually turned off (or stopped by an enabled guard rule or SSID rule).
- **Timed (Countdown):** Quick presets (`15m`, `30m`, `1h`, `2h`, `4h`, `8h`), custom duration (`HH:MM`), and an *"Until specific time"* option (e.g., until `07:00`).
- Upon expiration, default macOS power management and network settings are automatically restored.

### 2.3 Trusted Wi-Fi (SSID Whitelist)
- Users can configure one or more trusted Wi-Fi networks (e.g., home or office SSIDs).
- **Behavior:** When enabled, *Closed-Lid + Online* mode only remains active while connected to a whitelisted network. As soon as the Mac disconnects from a trusted Wi-Fi (e.g., placed into a backpack and taken away), WideAwake automatically stops preventing sleep and allows macOS to sleep normally.
- **Wi-Fi Keep-Alive (Optional):** Periodic lightweight gateway ping (e.g., every 30s) to prevent aggressive Wi-Fi power-saving states on the Mac or router.

### 2.4 App & Process Monitoring (Process Triggers)
- Users can select one or more macOS applications (`.app` / Bundle ID) or background processes (process name / PID).
- WideAwake keeps the Mac awake in the selected mode for as long as any monitored process is running.
- **Optional Grace Period:** Remains awake for an additional configurable period (e.g., 2 minutes) after the monitored process exits.

---

## 3. Protection Rules (Battery & Thermal Guards)

Both protection modules are **completely optional** and can be toggled independently. When a threshold is crossed, the user-selected action is executed.

### 3.1 Battery Guard
- **Trigger:** Battery level drops below a configured percentage (e.g., `20%`), active **only on battery power** (ignored while plugged into AC power).
- **Selectable Action:**
  1. **None:** Keep-awake continues uninterrupted (only logs and sends webhook alerts if enabled).
  2. **Low Power Mode:** Enables macOS Low Power Mode (`pmset -a lowpowermode 1`) while keeping the Mac awake and online. Optionally restores normal mode when AC power is reconnected.
  3. **Sleep:** Immediately disables keep-awake (`disablesleep 0`), releases power assertions, and puts the Mac to sleep (`pmset sleepnow`).

### 3.2 Thermal Guard
- **Trigger:** macOS `ProcessInfo.thermalState` reaches the selected threshold (`serious` or `critical`) continuously for a sustained period (e.g., 30 seconds, to filter out brief CPU spikes).
- **Selectable Action:**
  1. **None:** Logging and optional alert only.
  2. **Low Power Mode:** Enables Low Power Mode to throttle performance and reduce heat while maintaining connectivity.
  3. **Sleep:** Immediately stops keep-awake and forces system sleep to protect hardware.

---

## 4. Notifications & Webhooks

Supports **ntfy**, **Discord**, and **Telegram** exclusively (multiple channels can be enabled simultaneously).

### 4.1 Supported Channels
| Channel | Configuration | Notes |
|---|---|---|
| **ntfy** | Server URL (e.g., `https://ntfy.sh` or self-hosted), Topic, optional Bearer Token / Basic Auth | Supports priority (`high` / `urgent`), tags, and custom title |
| **Discord** | Webhook URL | Color-coded Embed cards (green: info, yellow: warning, red: critical) |
| **Telegram** | Bot Token + Chat ID | HTML-formatted messages, optional silent mode |

### 4.2 Notification Rules & Behavior
- **Configurable Events:**
  - Battery dropped below threshold *(includes current % and action taken)*.
  - Overheating detected *(includes thermal state and action taken)*.
  - *(Optional)* Timer expired / Stopped due to leaving trusted Wi-Fi.
- **Anti-Spam Cooldown:** Configurable per-event cooldown (default: 10 minutes) to prevent alert storms around threshold boundaries.
- **Test Button:** Dedicated *"Send Test"* button for each channel in Settings.
- **Security:** Webhook URLs and API tokens are stored exclusively in the **macOS Keychain**, never in plain-text config files.
- **Offline Fallback:** If an alert fires while in *Offline* mode, a native macOS notification is delivered instead of a network request.

---

## 5. CLI Interface (`wideawake`)

A lightweight command-line client (optionally symlinked to `/usr/local/bin/wideawake`) that communicates with the running menu bar app over a local Unix Domain Socket.

### Example Commands
```bash
# Start Closed-Lid + Online mode indefinitely
wideawake on --closed-lid --forever

# Start Offline mode for 2 hours
wideawake on --offline --for 2h

# Keep awake until a specific time
wideawake on --closed-lid --until 07:30

# Keep awake while a specific app or process is running
wideawake on --closed-lid --while-running "Docker Desktop"
wideawake on --closed-lid --pid 48210

# Query current status (human-readable or JSON)
wideawake status
wideawake status --json

# Turn off immediately
wideawake off

# Send test notifications to enabled channels
wideawake notify test
```

---

## 6. Menu Bar UI & Status Indicators
- **Minimalist, high-contrast dark UI** (native SwiftUI `MenuBarExtra` popover), entirely in **English**.
- **Icon:** an eye, open in the menu bar while a session is active and closed otherwise.
- **Status Indicators:**
  - Gray: Inactive (default macOS sleep behavior).
  - Green: Active — Online / Closed-Lid or Standard mode running.
  - Yellow: Active — Offline mode, Low Power Mode engaged, or timer nearing expiration.
  - Red: Alert state (low battery / overheating threshold reached, or Helper disconnected).
- **Quick Controls:**
  - Left click: Open popover (mode selector, timer presets, active Wi-Fi SSID, battery %, thermal state, active monitored processes).
  - Right click / Option + click: Instant toggle using the last used profile.
  - Control Center button (macOS 26+): a `ControlWidget` in the `ControlCenterWidget` extension. Pressing it runs `ShowMenuIntent`, which opens `wideawake://menu` with the containing app so the menu opens.
  - Hidden icon: Settings › General › Menu bar can hide the menu bar icon. A hidden WideAwake is reached through the Control Center button (macOS 26+) or by opening the app again.

---

## 7. Technical Architecture (macOS)

- **Stack:** Swift + SwiftUI (`MenuBarExtra`), macOS 13.0+ (Apple Silicon native & Intel), minimal footprint (< 25 MB RAM).
- **Privileged Helper Daemon (`SMAppService` / `LaunchDaemon`):**
  - One-time user approval on setup (no repeated password prompts).
  - Executes root-level `pmset` operations (`disablesleep`, `lowpowermode`, `sleepnow`).
  - Communicates with the main app via XPC with strict code-signing validation.
- **Crash Watchdog (Critical Safety Layer):**
  - The Helper expects periodic heartbeats from the main app.
  - If the main app crashes or is killed (`kill -9`), the Helper restores `disablesleep 0` and the original Low Power Mode state **within 10 seconds**.
  - On system boot, the Helper always initializes to a clean (`disablesleep 0`) state.
- **Storage:**
  - Settings: Local JSON (`~/Library/Application Support/WideAwake/`).
  - Secrets (Discord webhook, Telegram bot token, ntfy auth): `Security.framework` (macOS Keychain).