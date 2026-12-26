<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/banner-light.svg" />
    <img alt="WideAwake — Closed-lid keep-awake and power guard for macOS" src=".github/assets/banner-dark.svg" width="100%" />
  </picture>

  <br /><br />

  <p>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-0A0A0D?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 13.0+" />
    <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 5.10+" />
    <img src="https://img.shields.io/badge/Apple_Silicon_%26_Intel-Universal-17171A?style=for-the-badge" alt="Apple Silicon & Intel" />
    <img src="https://img.shields.io/badge/CLI-Homebrew_Ready-30D158?style=for-the-badge&logo=homebrew&logoColor=white" alt="Homebrew CLI" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=for-the-badge" alt="MIT License" /></a>
  </p>

  <p>
    <strong>Keep your Mac awake with the lid closed and Wi-Fi online</strong> — backed by battery &amp; thermal guards, trusted SSID rules, webhook alerts, a 10-second crash watchdog, and a native CLI.
  </p>

  <p>
    <a href="#operating-modes">Modes</a> &nbsp;&middot;&nbsp;
    <a href="#features">Features</a> &nbsp;&middot;&nbsp;
    <a href="#architecture">Architecture</a> &nbsp;&middot;&nbsp;
    <a href="#installation">Installation</a> &nbsp;&middot;&nbsp;
    <a href="#cli-reference">CLI</a> &nbsp;&middot;&nbsp;
    <a href="BUILD_AND_SIGN.md">Build &amp; Sign Guide</a>
  </p>
</div>

---

## Operating Modes

WideAwake lives in your macOS menu bar with a high-contrast dark SwiftUI interface and three purpose-built power profiles:

| Mode | Lid Closed | Wi-Fi / Network | Best For |
| :--- | :--- | :--- | :--- |
| **Closed-Lid + Online** *(Default)* | Stays awake (display off) | Stays active | SSH, local servers, long downloads, remote access |
| **Offline / Isolated** | Configurable | Disabled via `CoreWLAN` | Local builds, rendering, offline batch jobs |
| **Standard** | Normal macOS sleep | System default | Classic keep-awake while the lid stays open |

> [!NOTE]
> When **Offline** mode ends, WideAwake automatically restores Wi-Fi to its previous power state.

---

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Duration &amp; Smart Triggers</h3>
      <ul>
        <li><strong>Flexible timers:</strong> Indefinite (<code>&infin;</code>), quick presets (<code>15m</code>–<code>8h</code>), custom <code>HH:MM</code>, or <em>until a specific time</em>.</li>
        <li><strong>Trusted Wi-Fi (SSID whitelist):</strong> Automatically stops closed-lid keep-awake the moment you leave a trusted network (e.g. putting your Mac in a backpack).</li>
        <li><strong>Wi-Fi Keep-Alive:</strong> Optional periodic gateway ping to prevent aggressive router or NIC power-saving drops.</li>
        <li><strong>Process triggers:</strong> Stay awake while specific apps (<code>.app</code> / Bundle ID) or PIDs are running, with an optional grace period after exit.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>Hardware Guards &amp; Safety</h3>
      <ul>
        <li><strong>Battery Guard:</strong> Triggers below a configurable % on battery power only — choose <em>Log/Alert</em>, <em>Low Power Mode</em>, or <em>Force Sleep</em>.</li>
        <li><strong>Thermal Guard:</strong> Monitors sustained <code>serious</code> or <code>critical</code> thermal states to throttle or sleep before overheating.</li>
        <li><strong>10s Crash Watchdog:</strong> The privileged helper expects a 3s heartbeat from the app. If the app crashes or is <code>kill -9</code>'d, <code>disablesleep 0</code> is restored within 10 seconds.</li>
        <li><strong>Clean Boot Reset:</strong> The helper unconditionally resets sleep state on every startup.</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Webhooks &amp; Alerts</h3>
      <ul>
        <li>Native support for <strong>ntfy</strong>, <strong>Discord</strong> (color-coded embeds), and <strong>Telegram</strong> (HTML messages).</li>
        <li>Per-event anti-spam cooldowns and built-in <em>Send Test</em> checks.</li>
        <li>Tokens &amp; webhook URLs are stored exclusively in the <strong>macOS Keychain</strong>.</li>
        <li>Automatic native macOS notification fallback while in Offline mode.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>Menu Bar UI &amp; Status</h3>
      <ul>
        <li>Minimalist dark <code>MenuBarExtra</code> popover with live battery, thermal, and SSID telemetry.</li>
        <li><strong>Left click:</strong> Open popover &nbsp;&middot;&nbsp; <strong>Right / Option-click:</strong> Instant toggle.</li>
        <li><strong>Control Center button:</strong> Opens the menu from Control Center (macOS 26+).</li>
        <li>Settings &rsaquo; General &rsaquo; Menu bar can hide the icon. A hidden WideAwake opens from the Control Center button (macOS 26+) or by opening the app again.</li>
        <li>
          Status dot legend:<br />
          &#9898; <strong>Gray</strong> Inactive &nbsp;&middot;&nbsp;
          &#128994; <strong>Green</strong> Active<br />
          &#128993; <strong>Yellow</strong> Offline / LPM / Expiring &nbsp;&middot;&nbsp;
          &#128308; <strong>Red</strong> Alert / Helper disconnected
        </li>
      </ul>
    </td>
  </tr>
</table>

---

## Architecture

WideAwake splits UI, pure session state logic, CLI IPC, and root-level power control into isolated targets with zero external dependencies in the app or helper:

```mermaid
flowchart LR
  CLI["wideawake CLI"] -->|"Unix Domain Socket"| App["WideAwake.app\n(SwiftUI MenuBarExtra)"]
  App -->|"XPC + Code-Sign Validation\n3s Heartbeat"| Helper["Privileged Helper\n(SMAppService LaunchDaemon)"]
  Helper -->|"disablesleep / lowpowermode / sleepnow"| PM["macOS pmset"]
  Helper -.->|"10s Crash Watchdog"| PM
  App --> Monitors["Battery · Thermal · Wi-Fi · Process Monitors"]
  App --> Hooks["ntfy · Discord · Telegram\n(Keychain Secrets)"]
```

---

## Installation

### 1. Build & Install the App (from source)

Closed-lid mode requires a signed build so macOS accepts the `SMAppService` privileged helper daemon (a free personal Apple ID in Xcode is sufficient for local use).

**Prerequisites:** macOS 13.0+, Xcode 26+ (the Control Center button is built with the macOS 26 SDK), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/baranyaigabor/WideAwake.git
cd WideAwake

# Unsigned local build & test (Standard mode + unit tests)
make build
make test
```

For signed builds, registering the privileged helper in **System Settings → Login Items**, and TCC tips when cloning into `~/Desktop`, see the full **[Build & Sign Guide](BUILD_AND_SIGN.md)**.

### 2. Install the `wideawake` CLI

The CLI communicates with the running menu bar app over `~/Library/Application Support/WideAwake/control.sock`.

**Option A — From inside the app:**
Open **Settings → System & CLI → Install** to symlink `/usr/local/bin/wideawake`.

**Option B — Via Homebrew** *(CLI only, built with SwiftPM)*:

```bash
brew tap baranyaigabor/wideawake https://github.com/baranyaigabor/WideAwake.git
brew trust --formula baranyaigabor/wideawake/wideawake
brew install wideawake
```

### 3. Add the Control Center button *(macOS 26+)*

The button is installed with the app, so run a signed build from `/Applications` first (see the [Build & Sign Guide](BUILD_AND_SIGN.md)). Then open **Control Center**, choose **Edit Controls**, search for **WideAwake**, and drag it into the list. Clicking it opens the WideAwake menu.

---

## CLI Reference

```bash
# Start Closed-Lid + Online mode indefinitely
wideawake on --closed-lid --forever

# Start Offline mode for 2 hours (Wi-Fi turns off, restores automatically after)
wideawake on --offline --for 2h

# Stay awake until a specific 24-hour clock time
wideawake on --closed-lid --until 07:30

# Stay awake while an app, bundle ID, or PID is running
wideawake on --closed-lid --while-running "Docker Desktop"
wideawake on --closed-lid --pid 48210

# Inspect live session & hardware telemetry (human-readable or JSON)
wideawake status
wideawake status --json

# Send a test alert to all enabled webhook channels
wideawake notify test

# Stop the session and restore normal sleep behavior
wideawake off
```

---

## Project Layout

```text
WideAwake/
├── Sources/
│   ├── App/                 # SwiftUI MenuBarExtra app, monitors, IPC server, webhooks
│   ├── ControlCenterWidget/ # Control Center button (macOS 26+) that opens the menu
│   ├── HelperDaemon/        # Root LaunchDaemon (SMAppService), XPC validator, crash watchdog
│   └── CLI/                 # `wideawake` ArgumentParser CLI client
├── Packages/
│   └── SharedKit/           # Pure Swift state machine, guard rules, IPC & XPC models
├── Tests/                   # SharedKitTests & WideAwakeTests
├── Formula/wideawake.rb     # Homebrew formula for the CLI
├── Package.swift            # Root SwiftPM manifest for standalone CLI builds
├── project.yml              # XcodeGen project specification
├── BUILD_AND_SIGN.md        # Building, code signing, helper setup & QA checklist
└── SPEC.md                  # Full functional and technical specification
```

---

## Documentation

- **[BUILD_AND_SIGN.md](BUILD_AND_SIGN.md)** — Prerequisites, code signing, helper registration, CLI setup, and manual QA checklist.
- **[SPEC.md](SPEC.md)** — Complete product specification, guard rules, and architecture notes.

---

## License

Released under the [MIT License](LICENSE).
