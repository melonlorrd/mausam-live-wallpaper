# Mausam Live Wallpaper: agent instructions

Native macOS live wallpaper rendering real wind and clouds around a configured place with Metal. Single SwiftPM executable (no `.app`), started by a user LaunchAgent, configured by `~/.config/mausam-live-wallpaper/config.json`.

**State:** Milestones 1-4 done (2026-12-09). M1: second display, clamshell, fast user switching are known limitations. M2: D32 particle look. M3: regions, sun, config, geocoder + `check`, assets (D33), land/coast/lights, region fade. M4: real Open-Meteo wind with budget, cache, schedule and retries; directions verified against earth.nullschool.net; offline cold start. Targets revised (D34): CPU met (3.87%), footprint 209 MB vs < 200 MB open. M5 done: clouds, shadows, overlay, brightness (worst 0.244). M6: 6.1-6.2 done (power adaptation, profiling). 6.3 not run (known limitation). M7: 7.1 done (About). 7.2-7.3 done (README, checklist re-run on the installed build). All milestones done; open: footprint 209 MB vs < 200 MB, 6.3 not run, second display untested.

## Workflow

1. One roadmap task per change; finish a milestone's checks before starting the next.
2. Read [docs/overview.md](docs/overview.md) plus only the area doc you need. Types, constants, formulas and names in `docs/` are normative.
3. Spec missing or wrong: stop and ask; record it under "Open questions" in `docs/overview.md`. Don't invent behaviour or APIs (small helpers are fine).
4. `swift build` and `swift test` with zero new warnings (CLT-only test flag: [docs/build.md](docs/build.md)).
5. Report files changed, tests, build/test result, and exactly which **Manual** checks you did or could not do on hardware.
6. Update the matching doc in the same change when behaviour or decisions change. Keep docs terse.

Area docs: `data-model` (types, coordinates, solar math), `build` (package, scripts, CLI, shaders), `desktop-integration`, `location-and-regions`, `weather-data`, `rendering`, `visual-design`, `assets`, `performance`, `app-and-settings`, `roadmap`.

## Hard rules

Changing one needs the maintainer's decision recorded in `docs/overview.md`.

1. No admin rights ever: no `sudo`/root for anything; install only under `~/.local/` and `~/Library/LaunchAgents/`.
2. Native only: Swift, AppKit, SwiftUI (Debug Panel only), Metal, Apple frameworks, SwiftPM. No bundle, Xcode project, web views, Python, Homebrew or third-party packages. Scripts are POSIX `sh`.
3. Milestone order: no weather code before Milestone 1 is reliable.
4. GPU owns particles: Metal compute only, no per-frame CPU-GPU particle transfers.
5. Render loop: no network, disk, location access or allocation.
6. Location only from the config file. No hard-coded city, coordinates or time zone in app code (tests and Debug Panel only).
7. Privacy: only grid-snapped coordinates to the weather API; geocoder gets only the config place name. No telemetry, no permissions.
8. The app never writes the config, except creating the default when missing. No settings changes from the menu.
9. Wind is "from", clockwise from north: `u = -speed*sin(dir)`, `v = -speed*cos(dir)`. Interpolate u/v, never angles. `wind_speed_unit=ms`, `timeformat=unixtime`, UTC. Match Open-Meteo results by position.
10. Stay within the request budget; back off on errors and HTTP 429.
11. Rendering stops completely when no display shows the wallpaper.
12. Every visible change fades; mean frame luminance < 0.25.
13. Nothing from "Out of scope for v1".

## Code conventions

- Swift 6 strict concurrency. UI, windows, Metal objects, `AppCoordinator`: `@MainActor`. `WeatherCache`: `actor`. Value types `Sendable`.
- Pure logic in `enum` namespaces or plain structs, unit-testable without Metal or networking.
- `async`/`await`, no Combine or completion handlers where async exists.
- `os.Logger`, subsystem `com.example.mausam-live-wallpaper`, category per component. `print` only for `check`, `--help`, `--version`.
- `Resources/Shaders/Common.h` and `Rendering/ShaderTypes.swift` change together; layout tests must pass.
- Comment only the non-obvious (maths, signs, platform workarounds). No force unwraps outside tests. No emojis.
- Swift Testing (`@Test`, `#expect`). Network tests use fixtures in `Tests/MausamLiveWallpaperTests/Fixtures/`, never the real API. No performance claims without numbers per `docs/performance.md`.

## Git

Commit only when asked; never push. No `Co-Authored-By` lines. Never commit `.build/` or `.swiftpm/`; commit generated `Resources/` assets with the tool that made them.
