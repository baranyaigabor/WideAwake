# Building, Signing and Testing WideAwake

This guide covers how to build WideAwake from source, run the test suites, sign the app so the privileged helper daemon can be activated, install the `wideawake` command line tool, and verify the result manually.

## 1. Prerequisites

| Requirement | Notes |
| --- | --- |
| macOS 13.0 (Ventura) or newer | Deployment target of the app and its helper. The Control Center extension requires macOS 26. |
| Xcode 26 or newer | Provides `xcodebuild`, the Swift toolchain and the macOS 26 SDK, which the Control Center extension is built with. |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | `brew install xcodegen`. Generates `WideAwake.xcodeproj` from `project.yml`. |
| Apple ID added to Xcode | Only required for the signed build in section 4. A free personal team is sufficient for local use. |

The generated Xcode project is not committed. Run `make generate` whenever `project.yml` changes.

External dependencies: the `WideAwake`, `HelperDaemon` and `SharedKit` targets use Apple frameworks only. The `WideAwakeCLI` target is the single consumer of `apple/swift-argument-parser`, resolved by Swift Package Manager on the first build.

## 2. Local development build and tests

```bash
make clean
make generate
make build
make test
```

| Target | What it does |
| --- | --- |
| `make generate` | Runs `xcodegen generate --spec project.yml`. |
| `make build` | Generates the project, then builds the `WideAwake` scheme (app, helper and CLI). |
| `make test` | Runs `make test-package` (`swift test --package-path Packages/SharedKit`) followed by `make test-app` (`xcodebuild test` for `SharedKitTests` and `WideAwakeTests`). |
| `make clean` | Removes the generated project, the derived data directory and the SharedKit build products. |

Useful variables: `CONFIGURATION` (default `Debug`), `DERIVED_DATA` (default `build`), `CODE_SIGNING_ALLOWED` (default `NO`), `SIGNING_IDENTITY` (default `-`) and `DEVELOPMENT_TEAM`.

### Repository inside `~/Desktop`, `~/Documents` or `~/Downloads`

macOS protects these folders with TCC. When the repository lives there, test hosts that `xcodebuild test` launches from the in-repo `build` directory can hang while dyld tries to open the products. Place the derived data outside the protected folders:

```bash
DERIVED_DATA=/tmp/wideawake-build make build
DERIVED_DATA=/tmp/wideawake-build make test
```

The built app is then located at `/tmp/wideawake-build/Build/Products/Debug/WideAwake.app`.

### Expected bundle layout

After `make build`, `WideAwake.app` contains:

```
WideAwake.app/Contents/
  MacOS/WideAwake
  PlugIns/ControlCenterWidget.appex
  Helpers/wideawake
  Library/HelperTools/com.local.wideawake.helper
  Library/LaunchDaemons/com.local.wideawake.helper.plist
  Info.plist
```

Check the daemon registration plist with `plutil -p WideAwake.app/Contents/Library/LaunchDaemons/com.local.wideawake.helper.plist`. It must declare the label `com.local.wideawake.helper`, the `BundleProgram` `Contents/Library/HelperTools/com.local.wideawake.helper`, the Mach service `com.local.wideawake.helper.xpc` and `AssociatedBundleIdentifiers` containing `com.local.wideawake.app`.

## 3. Identifiers

| Item | Value |
| --- | --- |
| App bundle identifier | `com.local.wideawake.app` |
| Control Center extension bundle identifier | `com.local.wideawake.app.controls` |
| Helper bundle identifier and launchd label | `com.local.wideawake.helper` |
| XPC Mach service | `com.local.wideawake.helper.xpc` |
| CLI name | `wideawake` |
| Settings and control socket directory | `~/Library/Application Support/WideAwake/` |

## 4. Code signing and activating the privileged helper

Closed-lid mode and the low power mode toggle need `pmset` with root rights. WideAwake delegates them to a helper daemon registered through `SMAppService.daemon`. macOS only accepts that registration for a properly signed app, and the helper validates every XPC client against the app's code signature. The default `make build` produces ad-hoc, unsigned products, which is enough for the unit tests and for standard (idle-sleep) mode, but not for the helper.

### 4.1 Find your Team ID

1. Open Xcode, then Settings > Accounts, and add your Apple ID.
2. Select the account and choose Manage Certificates. Create an Apple Development certificate when none exists.
3. Note the 10 character Team ID shown next to your team name. You can also run:

   ```bash
   security find-identity -v -p codesigning
   ```

   The Team ID is the value in parentheses inside the certificate's common name, for example `Apple Development: Jane Doe (ABCDE12345)`.

### 4.2 Build with signing enabled

```bash
DEVELOPMENT_TEAM=ABCDE12345 \
CODE_SIGNING_ALLOWED=YES \
SIGNING_IDENTITY="Apple Development" \
DERIVED_DATA=/tmp/wideawake-build \
make build
```

Hardened Runtime is already enabled for all targets through `ENABLE_HARDENED_RUNTIME` in `project.yml`. The app target is not sandboxed because it must talk to the helper, create a Unix socket and control Wi-Fi.

To make the setting permanent for Xcode builds, edit `DEVELOPMENT_TEAM` and `CODE_SIGNING_ALLOWED` in the `common` setting group of `project.yml`, then run `make generate`. Alternatively open `WideAwake.xcodeproj`, select each of the `WideAwake`, `HelperDaemon` and `WideAwakeCLI` targets, and choose your team under Signing & Capabilities.

Verify the signature and the shared Team ID:

```bash
APP=/tmp/wideawake-build/Build/Products/Debug/WideAwake.app
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv "$APP/Contents/Library/HelperTools/com.local.wideawake.helper" 2>&1 | grep -E "Identifier|TeamIdentifier|flags"
```

Both the app and the helper must report the same `TeamIdentifier`. When the helper is signed with a Team ID, the helper only accepts XPC clients that carry the same Team ID and the signing identifier `com.local.wideawake.app`.

### 4.3 Approve the helper in System Settings

1. Copy `WideAwake.app` to `/Applications`. Registration from a transient build directory can be rejected.
2. Launch the app, open Settings > System & CLI and click Register Helper.
3. macOS shows a notification stating that a background item was added. Open System Settings > General > Login Items and enable `WideAwake` under "Allow in the Background".
4. Return to WideAwake. The helper status changes to Connected.

When registration fails, run `sfltool dumpbtm | grep -i wideawake` to inspect the background task state, and `log show --last 5m --predicate 'subsystem == "com.local.wideawake.helper"'` for the helper's log output. The helper can be removed again from the app's Settings, or with `sudo launchctl bootout system/com.local.wideawake.helper`.

Launch at login is a separate setting, handled by `SMAppService.mainApp` and also listed in Login Items.

### 4.4 Control Center button (macOS 26+)

The Control Center control is the `ControlCenterWidget.appex` extension in `Contents/PlugIns`. It opens the `wideawake://menu` URL with the containing app, so the control only appears for a signed build installed in `/Applications`. Add it under Control Center > Edit Controls > search "WideAwake".

## 5. Installing the `wideawake` CLI

The CLI is embedded in the app bundle at `WideAwake.app/Contents/Helpers/wideawake`. Install the symlink from Settings > System & CLI > Install, or manually:

```bash
sudo mkdir -p /usr/local/bin
sudo ln -sf /Applications/WideAwake.app/Contents/Helpers/wideawake /usr/local/bin/wideawake
```

Remove it with `sudo rm /usr/local/bin/wideawake`. The CLI talks to the running app through `~/Library/Application Support/WideAwake/control.sock`, so the app must be running. Run `wideawake --help` to list the commands (`on`, `off`, `status`, `notify test`).

### Installing the CLI with Homebrew

The repository doubles as a Homebrew tap (`Formula/wideawake.rb`):

```bash
brew tap baranyaigabor/wideawake https://github.com/baranyaigabor/WideAwake.git
brew trust --formula baranyaigabor/wideawake/wideawake
brew install wideawake
```

This builds the CLI from the root `Package.swift`; it does not install the app. If `/usr/local/bin/wideawake` already links to the copy inside the app, that link may take precedence on your `PATH`.

To release a new CLI version, update `revision` and `version` in the formula.

## 6. Manual QA checklist

Run these checks on a signed build, installed in `/Applications`, with the helper approved. Use a Mac on AC power and keep a second machine or phone nearby for the network tests.

### 6.1 Closed-lid with continuous ping or SSH

1. Start a session with `wideawake on --closed-lid --for 10m` (or use the popover).
2. From a second machine on the same network, run `ping <mac-ip-address>` or open an SSH session and run `while true; do date; sleep 5; done`.
3. Close the lid and wait at least 3 minutes.
4. Expected: ping replies and the SSH session continue without interruption, and `pmset -g | grep SleepDisabled` prints `SleepDisabled 1`.
5. After the session ends, expected: `SleepDisabled 0` and the Mac sleeps normally on the next lid close.

### 6.2 Offline mode restores Wi-Fi

1. Make sure Wi-Fi is on and note the connected network.
2. Start Offline mode from the popover or with `wideawake on --offline --for 5m`.
3. Expected: Wi-Fi turns off while the session runs and the Mac stays awake.
4. Stop the session with `wideawake off`.
5. Expected: Wi-Fi is switched back on and rejoins the original network. Repeat with Wi-Fi initially off and expect it to stay off afterwards.

### 6.3 Crash watchdog

1. Start a closed-lid session and confirm `pmset -g | grep SleepDisabled` prints `SleepDisabled 1`.
2. Kill the app abruptly: `kill -9 $(pgrep -x WideAwake)`.
3. Wait 15 seconds, then run `pmset -g | grep SleepDisabled`.
4. Expected: `SleepDisabled 0`. The helper stops receiving the 3 second heartbeat, its 10 second watchdog fires and it restores the defaults. The helper also resets `disablesleep` unconditionally every time it starts.

### 6.4 SSID whitelist

1. In Settings > Triggers enable the SSID whitelist and add your home network. Grant Location access when asked, because macOS only reveals the SSID to apps with that permission.
2. Start a session while connected to the whitelisted network. Expected: the session runs.
3. Switch to a network that is not on the list, for example a phone hotspot.
4. Expected: the session stops automatically, sleep behavior is restored and (when configured) a notification is sent.

### 6.5 CLI

```bash
wideawake on --closed-lid --for 1m
wideawake status --json
wideawake notify test
wideawake off
```

Expected: `on` confirms the closed-lid session, `status --json` prints a JSON document with the active mode and the remaining time, `notify test` reports the result for every enabled channel (or that none is enabled), and `off` ends the session. After one minute without calling `off`, the session ends by itself.

## 7. Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `xcodebuild test` hangs inside `~/Desktop` | TCC protection. Use `DERIVED_DATA=/tmp/wideawake-build`. |
| Helper status stays "Not registered" or "Requires approval" | Build was not signed, or the Login Items approval is missing. Follow sections 4.2 and 4.3. |
| Helper rejects the app | App and helper were signed with different teams. Rebuild both with the same `DEVELOPMENT_TEAM`. |
| `wideawake` reports it cannot reach the app | The app is not running, or `control.sock` is stale. Launch WideAwake and retry. |
| SSID is never detected | Location permission is missing. Grant it in System Settings > Privacy & Security > Location Services. |
