# Build, Install and CLI

Prerequisites: macOS 14+, Swift 6 toolchain (Xcode 16+ or its Command Line Tools). Pick a toolchain with `DEVELOPER_DIR`, never `sudo xcode-select`. No Homebrew or Metal toolchain (D23).

## Repository layout

```text
Package.swift   Sources/MausamLiveWallpaper/   Tests/MausamLiveWallpaperTests/(Fixtures/)
Resources/      Shaders/{Common.h, Particles, Trails, Clouds, Composite (with glow), Debug}.metal,
                default-config.json, land_sdf.png, night_lights.png
packaging/launchagent.plist.template
scripts/        build.sh run-dev.sh install.sh uninstall.sh restart.sh
Tools/AssetBuilder/   separate Swift package (assets.md)
docs/
```

`@testable import MausamLiveWallpaper` tests the executable target. If the toolchain refuses, split into library `MausamLiveWallpaperCore` plus thin executable and update docs.

## Developer commands

```bash
swift build
swift test      # CLT only: add -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing (D28)
scripts/run-dev.sh
log stream --predicate 'subsystem == "com.example.mausam-live-wallpaper"' --level debug   # if refused, --dev mirrors key diagnostics to stderr
```

Plain `swift build` links with `--sysroot`, so the binary records `sdk` = deployment target and AppKit uses the pre-macOS 26 look (no Liquid Glass). `scripts/build.sh` and `run-dev.sh` add `-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --show-sdk-path)"`; check with `otool -l <binary> | grep -A4 LC_BUILD_VERSION` (D35).

A change is done only when build and test pass with zero new warnings.

## Resource lookup

`ResourceLocator` order: (1) `--resources <path>`; (2) `Resources/` next to `Bundle.main.executableURL` with symlinks resolved; (3) dev runs: walk up from `#filePath` to the folder with `Package.swift`, use its `Resources/`. None found: log, exit 2.

## Command-line interface

```text
mausam-live-wallpaper              run the wallpaper (LaunchAgent)
mausam-live-wallpaper --dev        shader hot reload + Debug Panel menu item + FPS/GPU time in overlay
mausam-live-wallpaper check        validate config, resolve location, print region, exit
mausam-live-wallpaper restore-wallpaper   put back the system wallpaper recorded before the first mirror (D31), exit
mausam-live-wallpaper --version | --help
```

Parse `CommandLine.arguments` by hand. Exit codes: 0 ok, 1 invalid config (`check`) or restore failed (`restore-wallpaper`), 2 missing resources, 3 shader compile error, 64 bad usage.

```text
Config:   /Users/me/.config/mausam-live-wallpaper/config.json (ok)
Location: Bengaluru, Karnataka, India (12.97, 77.59) from "Bengaluru"
Region:   centre 13.0, 78.0  width 24°  height 15°  grid 27 x 18 (486 points)
Budget:   5,844 calls/day (limit 6,000)
```

As built (task 3.4): `check` never creates or changes the config; exit 0 when resolved or when no location is set, 1 when the config is unparsable or the place cannot be found or reached. Until `RequestBudget` (task 4.1) the Budget line says it is computed later. `install.sh` runs `check` after installing and ignores its exit code.

## Scripts

POSIX `sh`, `set -eu`, macOS tools only, never `sudo`.

| Script | Does |
|---|---|
| `build.sh` | `swift build -c release`; prints binary path |
| `run-dev.sh` | Boots out the installed LaunchAgent if running (says so), then `swift run mausam-live-wallpaper --dev` in the foreground |
| `install.sh` | Steps below; re-running upgrades in place |
| `uninstall.sh` | Boot out the LaunchAgent, run `mausam-live-wallpaper restore-wallpaper`, remove LaunchAgent and installed files; keeps config and caches unless `--purge` |
| `restart.sh` | `launchctl kickstart -k gui/$(id -u)/com.example.mausam-live-wallpaper` |

`install.sh`: refuses to run as root; build release; `launchctl bootout ... || true` (before replacing files); `INSTALL_DIR=$HOME/.local/share/mausam-live-wallpaper`, recreate it, copy binary and `Resources/`; symlink `$HOME/.local/bin/mausam-live-wallpaper`; fill the template (`@EXECUTABLE@`, `@LOG@` = `$HOME/Library/Logs/mausam-live-wallpaper.log`) into `~/Library/LaunchAgents/com.example.mausam-live-wallpaper.plist`; `plutil -lint`; `launchctl bootstrap gui/$(id -u) <plist>`; run `mausam-live-wallpaper check` (from task 3.4) and print the config and log paths. `restart.sh` bootstraps the plist first if `run-dev.sh` unloaded it. Verified 2026-12-08: no password prompt; `kill -9` restarted within 1 s; Quit stays stopped; uninstall keeps config/caches/log, `--purge` removes them.

LaunchAgent plist keys: `Label` `com.example.mausam-live-wallpaper`; `ProgramArguments` [`@EXECUTABLE@`]; `RunAtLoad` true; `KeepAlive` {`SuccessfulExit`: false}; `ThrottleInterval` 10; `LimitLoadToSessionType` Aqua; `ProcessType` Interactive; `StandardOutPath` and `StandardErrorPath` `@LOG@`. Effect: starts at login, restarts after a crash (at most every 10 s), Quit (`exit(0)`) stays stopped.

## Shaders and hot reload

- `Resources/Shaders/Common.h` holds shared structs, constants and `static inline` helpers (`pcgHash`, noise, sampling). Each `.metal` starts with `#include "Common.h"`.
- `makeLibrary(source:)` cannot resolve includes: `ShaderLibrary` replaces that line with `Common.h` contents (with `#line` directives so errors name the right file and line) and compiles each file into its own `MTLLibrary`; functions are looked up by name across them.
- Compile asynchronously at launch; draw once all pipelines are ready.
- `--dev`: a `DispatchSourceTimer` checks modification dates once per second; recompile the changed file and rebuild its pipelines; on error log the full message and keep the old pipelines. Without `--dev` a launch compile error exits 3.
