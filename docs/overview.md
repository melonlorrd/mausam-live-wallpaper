# Overview

Vision, settled decisions, v1 scope, open questions and architecture. Read before any task.

## Vision

A calm, native macOS live wallpaper showing the real atmosphere around a place set in the config file: wind as slow streams of light, soft clouds above, palette following the sun. Motion comes from real forecasts; only absolute speed is scaled for visibility. Works anywhere on Earth (oceans, poles, across ±180°). Not a weather app: no forecasts, charts, alerts. No volumetric clouds, no physical fluid simulation, macOS only.

**v1 done when:** wallpaper on every display with icons and Finder working normally; region centred on the config location, moving smoothly when it changes without restart; wind direction verified against earth.nullschool.net; smooth blend between forecast hours; clouds follow cloud cover; works offline from cache and shows staleness; no permissions; [performance.md](performance.md) targets met; `scripts/install.sh` / `uninstall.sh` work without admin; survives sleep/wake and display changes.

## Decisions

| # | Decision | Choice |
|---|---|---|
| D1 | Language | Swift 6, strict concurrency |
| D2 | Minimum OS | macOS 14.0; Apple silicon first, Intel best-effort |
| D3 | Build | SwiftPM only. No Xcode project |
| D4 | View | `MTKView`, `enableSetNeedsDisplay = false`, pause via `isPaused`, `preferredFramesPerSecond` |
| D5 | App form | Bare executable, accessory app (`.accessory`), `NSStatusItem` with SF Symbol `wind`, no Dock icon |
| D6 | Sandbox | None; no entitlements |
| D7/D8 | Weather | Open-Meteo forecast API, 10 m wind only (850 hPa post-v1) |
| D9 | Projection | Local equirectangular with `cos(lat0)` x-scaling |
| D10 | Particle space | Region UV `[0,1]²`, origin top-left (north-west) |
| D11 | Region change | Fade out 1.5 s, swap, fade in 1.5 s, re-seed particles |
| D12 | Multi-display | One shared region; aspect from `NSScreen.screens[0]`; others aspect-fill crop around centre |
| D13 | Dithering | Interleaved gradient noise in shader |
| D14 | Static maps | Global equirectangular textures sampled by lat/lon; repeating sampler handles the antimeridian |
| D15 | Asset tools | Swift CLI in `Tools/AssetBuilder` |
| D16 | Tests | Swift Testing in `MausamLiveWallpaperTests` |
| D17 | Overlay name | Config name or geocoder name; raw coordinates shown as coordinates. No reverse geocoding |
| D18 | Persistence | `Codable` JSON |
| D19 | Logging | `os.Logger`, subsystem `com.example.mausam-live-wallpaper`, category per component; LaunchAgent captures stderr to a log |
| D20 | Privileges | Never root, `sudo` or admin password for anything |
| D21 | Location | Config file only (name or coordinates). No CoreLocation, IP lookup or permissions |
| D22 | Config | `~/.config/mausam-live-wallpaper/config.json`, JSON5 via `allowsJSON5`. App never writes it except to create the default. Reloaded live |
| D23 | Shaders | Compiled at launch with `makeLibrary(source:)`. No `.metallib` |
| D24 | Install | `scripts/install.sh` copies under `~/.local/`, loads user LaunchAgent with `launchctl bootstrap gui/$(id -u)` |
| D25 | Resources | Plain `Resources/` folder found next to the executable; not `Bundle.module` |
| D26 | Fallback source | NOAA GFS (GRIB2, NOMADS grib filter) is plan B; not built in v1 |
| D27 | Toolchain | System Swift toolchain only. No Nix, Rust or other languages |
| D28 | Tests with CLT only | Add `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` to `swift test`. Full Xcode via `DEVELOPER_DIR` needs no flag |
| D29 | Naming | Project and package `mausam-live-wallpaper`; app display name "Mausam Live Wallpaper"; executable `mausam-live-wallpaper`; targets `MausamLiveWallpaper`, `MausamLiveWallpaperTests`; identifier `com.example.mausam-live-wallpaper`; paths use `mausam-live-wallpaper` |
| D30 | Occlusion grace | Occluded only after 1 s continuous occlusion; visible again immediately (Mission Control / Space transitions flip `occlusionState` within 0.3 s) |
| D31 | Wallpaper mirror | The app sets a still of its own frame as the system wallpaper (supersedes "the app does not change it"). Mission Control draws other Spaces' thumbnails from the system wallpaper, never from our window; `setDesktopImageURL` needs no permission but changes only the current Space (the 2026-12-08 check that it reached every Space was wrong, corrected 2026-12-09), so each Space gets the latest still when visited. Quit keeps the last frame; only `uninstall.sh` restores the user's latest own wallpaper (recorded before each set, with scaling and clipping). Config `mirrorSystemWallpaper` (default true). Spec: [desktop-integration.md](desktop-integration.md#system-wallpaper) |
| D32 | Particle look | Sparser, longer streams than first specified: balanced 6,000 particles (low 2,400, high 12,000), `particleAlpha` 0.30, `lineWidth` 1.0 pt, `trailHalfLife` 1.2 s. Chosen by the maintainer on 2026-12-08 from four variants captured on hardware; the original values (20,000, 0.35, 1.25 pt, 0.6 s) read as a dense carpet rather than "thin threads of light". Calm mood mean luminance 0.128 |
| D33 | Asset sources | The agent fetches both asset sources itself with `Tools/AssetBuilder/fetch-sources.sh` (POSIX `sh` + the system `curl`, SHA-256 checked) instead of the maintainer downloading by hand; resolves former Q4 (2026-12-08). Sources and checksums in [assets.md](assets.md) |
| D34 | Performance targets | CPU: "< 1 % at 30 fps" is below what any full-screen Metal layer needs to present 30 fps (bare clear-and-present measured 2.73 % on an M5 MacBook Pro, 1.95 % at 20 fps, 1.48 % at 15 fps). New target: steady CPU within 1.5 percentage points of that floor at the same frame rate; 30 fps on AC kept. Memory: two full-resolution drawables (47 MB) plus the bare layer's driver memory already reach about 100 MB; target revised to < 200 MB. Chosen by the maintainer on 2026-12-09. Spec: [performance.md](performance.md#targets) |
| D35 | Liquid Glass | Build records the real SDK version (SwiftPM links with `--sysroot`, so the binary recorded `sdk 14.0` and AppKit drew the pre-macOS 26 look); `scripts/build.sh` and `run-dev.sh` pass `-isysroot` to the linker driver. On macOS 26+ the About window is a clear window with one `NSGlassEffectView`; macOS 14–15 unchanged. Chosen by the maintainer on 2026-12-09. Spec: [build.md](build.md#developer-commands), [app-and-settings.md](app-and-settings.md#about-window) |

## Out of scope for v1

Automatic location; settings window or menu items that change settings; 850 hPa wind; terrain/hillshade; moon phase (fixed moonlight); precipitation streaks (fetched, not drawn); speed-biased respawn; per-display regions; other weather providers; `.app` bundle, signing beyond ad-hoc, notarization.

## Open questions

| # | Question | Default until answered |
|---|---|---|
| Q2 | License | None; no LICENSE file |

## Components

```text
ConfigStore -> PlaceResolver -> RegionMath -> OpenMeteoProvider -> WeatherCache -> FieldBuilder -> Renderer
                                                                                      DisplayManager + VisibilityMonitor -^
all owned and wired by AppCoordinator (@MainActor)
```

| Component | Type | Spec |
|---|---|---|
| `main.swift`, `CommandLine` | entry, arg parsing, `check` | [build.md](build.md#command-line-interface) |
| `AppCoordinator` | `@MainActor final class`; owns everything, holds config, place, region, forecast, render state, fetch schedule | here |
| `MenuBarController`, `ConfigStore`, `AboutWindow` | `@MainActor` | [app-and-settings.md](app-and-settings.md) |
| `PlaceResolver`, `OpenMeteoGeocoder`, `RegionMath` | `@MainActor` / `struct` / pure `enum` | [location-and-regions.md](location-and-regions.md) |
| `OpenMeteoProvider`, `RequestBudget`, `WeatherCache`, `FieldBuilder` | `struct` / pure `enum` / `actor` / `@MainActor` | [weather-data.md](weather-data.md) |
| `SolarPosition`, `WindMath`, `FieldTiming` | pure `enum` | [data-model.md](data-model.md) |
| `DisplayManager`, `DesktopWindowController`, `VisibilityMonitor` | `@MainActor` | [desktop-integration.md](desktop-integration.md) |
| `Renderer` and passes, `ShaderLibrary`, `ResourceLocator` | `@MainActor` / `enum` | [rendering.md](rendering.md), [build.md](build.md) |
| `OverlayView`, `DebugPanel` (SwiftUI, `--dev` only) | `NSView` | [visual-design.md](visual-design.md) |

## Boundaries

- Render loop never touches network, disk or config and never allocates. Per-frame CPU work: encode command buffers, write one uniforms buffer.
- CPU works only on change: new data, forecast hour, region, config, display.
- Only `OpenMeteoProvider` and `OpenMeteoGeocoder` know Open-Meteo. Only `FieldBuilder` and `WindMath` know weather units.
- Only snapped coordinates go to the weather API; the geocoder gets the config place name.
- UTC in all data handling.

## Startup sequence

1. Parse arguments; `check`, `--version`, `--help` exit without UI.
2. `NSApplication.shared`, `.accessory`, menu bar item.
3. Locate resources (exit 2 if missing). Load config, creating default if absent.
4. `MTLDevice`; compile shaders asynchronously (exit 3 on error unless `--dev`).
5. Windows for all screens showing background colour; when shaders ready, render synthetic field with `sceneFade` rising over 3 s.
6. Start `VisibilityMonitor` and config watcher.
7. Resolve place, build region, load cached forecast; if found, switch from synthetic (region-change fade).
8. Start fetch schedule. 9. `NSApp.run()`.

## Source layout

Folders under `Sources/MausamLiveWallpaper/`: `App/`, `Config/`, `Desktop/`, `Location/`, `Weather/`, `Field/`, `Rendering/`, `UI/`. One file per component above; `Rendering/ShaderTypes.swift` mirrors `Resources/Shaders/Common.h`. Tests in `Tests/MausamLiveWallpaperTests/` (one file per pure component, plus `ShaderTypesLayoutTests`, `ConfigurationTests`, decoding tests) with JSON fixtures in `Fixtures/`. Adjust when code shows a better split.
