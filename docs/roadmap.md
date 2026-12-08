# Roadmap

Work proceeds milestone by milestone, task by task. **Do not start a milestone until every acceptance check of the previous one passes.** Each task should be a reviewable change that builds, passes tests and adds no warnings (see [build.md](build.md)).

Verification labels: **Unit test** = automated tests required. **Manual** = check on real hardware and report what you checked.

## Milestone 1: Desktop rendering

Goal: a Metal-rendered animated gradient behind the desktop icons on every display, controlled from the menu bar.

| # | Task | Done when |
|---|---|---|
| 1.1-1.3 | Done: scaffolding and CLI, menu bar item, desktop window per screen with gradient, `DisplayManager` rebuild on screen changes | Second-display hot-plug still to verify on hardware |
| 1.4 | `VisibilityMonitor` and `RenderState`; Pause/Resume menu item | Manual: Rendering stops when covered, asleep, locked, paused (verify with a frame counter log) |
| 1.5 | `ResourceLocator` and `ShaderLibrary`: runtime compilation with `Common.h` inlining; hot reload with `--dev` | Manual: with `scripts/run-dev.sh`, editing the gradient shader updates the desktop within 2 s; a syntax error is logged and the old shader keeps running |
| 1.6 | Scripts and LaunchAgent: `build.sh`, `run-dev.sh`, `install.sh`, `uninstall.sh`, `restart.sh`, plist template | Manual: install starts it; it survives logout/login; `kill -9` restarts it; Quit keeps it stopped; uninstall removes everything except config and caches; no step asks for a password |
| 1.7 | `WallpaperMirror` and `restore-wallpaper` command (D31, [desktop-integration.md](desktop-integration.md#system-wallpaper)); `uninstall.sh` calls it | Unit test: original-record round trip, own stills never replace the record, newer user choice does, a/b alternation, change detection. Manual: Mission Control thumbnails of other Spaces match the live wallpaper; Quit keeps the frame; uninstall restores the original; no permission prompt |
| 1.8 | Work through the full checklist in [desktop-integration.md](desktop-integration.md) and fix issues | Manual: Every item ticked or documented as a known limitation |

## Milestone 2: Particles on a synthetic field

Goal: the wind look, driven by synthetic data.

| # | Task | Done when |
|---|---|---|
| 2.1 | `Common.h` structs and Swift mirrors | Unit test: Size/stride tests pass |
| 2.2 | Synthetic wind and cloud textures (see [rendering.md](rendering.md#debug-overrides)) uploaded as `wind0/wind1/cloud0/cloud1` | Textures bound; debug view can show wind as colour |
| 2.3 | Particle buffers, initial state, `advectParticles` kernel | Manual: Particles (drawn as points for now) follow the vortices |
| 2.4 | Trail pass: fade + instanced segments, envelope, speed colour | Manual: Smooth trails, no streaks on respawn, no flicker |
| 2.5 | Composite with background gradient, glow, vignette, dithering | Manual: No visible banding on a dark gradient |
| 2.6 | Debug panel: mood, time-of-day, freeze, FPS/GPU time | Manual: Each control has a visible effect |
| 2.7 | First performance check | Numbers recorded against [performance.md](performance.md) |

## Milestone 3: Location and regions

| # | Task | Done when |
|---|---|---|
| 3.1 | `RegionMath`, `Region`, `RegionGrid` | Unit test: All tests in [location-and-regions.md](location-and-regions.md#unit-tests-required) |
| 3.2 | `SolarPosition` | Unit test: Tests in [sun position](#sun-position-tests) below |
| 3.3 | `AppConfiguration`, `ConfigStore` (default file creation, tolerant JSON5 parsing, folder watching), Open Config / Reveal / Reload menu items | Unit test: defaults, clamping, wrong types, unknown keys, comments and trailing commas, `location` as null/string/object. Manual: saving the file in an editor applies changes within 1 s |
| 3.4 | `OpenMeteoGeocoder`, `PlaceResolver` with geocode cache, status line messages, `check` command | Unit test: geocoder decoding with fixtures (found, not found). Manual: `mausam-live-wallpaper check` with "Lisbon" prints the expected region; changing the config from "Bengaluru" to "Lisbon" moves the view |
| 3.5 | `AssetBuilder`, `fetch-sources.sh` (D33) and the two assets | Assets committed; Manual: visual check in [assets.md](assets.md) |
| 3.6 | Land, coastline and city lights in the composite; palette by sun elevation | Manual: Correct coastlines for all test locations; no seam at Suva |
| 3.7 | Region change sequence (fade out/in, re-seed) | Manual: changing the config location Bengaluru → Lisbon looks smooth |

## Milestone 4: Real wind

| # | Task | Done when |
|---|---|---|
| 4.1 | `WindMath`, `FieldTiming`, `RequestBudget` | Unit test: All tests in [weather-data.md](weather-data.md) |
| 4.2 | `OpenMeteoProvider` (batching, array/object decoding, null filling) | Unit test: Decoding tests with recorded JSON fixtures (single object, array, nulls, error body) |
| 4.3 | `WeatherCache` (memory + disk, 5-region limit) | Unit test: Store/load round trip; eviction |
| 4.4 | Schedule and retry loop in `AppCoordinator` | Manual: Logs show fetch at launch and every interval; retry on network off |
| 4.5 | `FieldBuilder` texture upload and `fieldBlend` | Manual: Real wind visible; no jump at the hour boundary (test by faking the clock) |
| 4.6 | Direction verification | Manual: Matches earth.nullschool.net for Bengaluru, Lisbon, mid-Pacific |
| 4.7 | Offline cold start | Manual: Turn Wi-Fi off, relaunch: cached wind appears immediately |

## Milestone 5: Clouds and overlay

| # | Task | Done when |
|---|---|---|
| 5.1 | Cloud pass: three layers, flow map, lighting | Manual: Clouds drift with the wind without smearing |
| 5.2 | Cloud shadows; city lights dimmed under clouds | Manual: Visible at day and night |
| 5.3 | Overlay view and point forecast | Manual: Matches [visual-design.md](visual-design.md#overlay-optional-off-by-default) layout; stale state shown when offline |
| 5.4 | Brightness check | Done 2026-12-09 (worst 0.244, monsoon at 07:00; [visual-design.md](visual-design.md#brightness-limit)). Mean luminance < 0.25 for all moods at day and night (screenshots). Known before clouds (2026-12-08, D32 look): calm night 0.128, monsoon and clear night ~0.20, **windy night 0.295 (over)**, calm at +15° 0.245. With land (3.6): daylight Mid-Pacific 0.248, Suva 0.252 (over). Fix by darkening the palette (visual-design.md), not the particles. |

## Milestone 6: Performance and reliability

| # | Task | Done when |
|---|---|---|
| 6.1 | Quality presets; battery, Low Power Mode and thermal adaptation | Manual: Behaviour matches the table in [performance.md](performance.md) |
| 6.2 | Profiling pass | Every target in [performance.md](performance.md) met; numbers recorded in the PR |
| 6.3 | Reliability runs | **Not run** (maintainer, 2026-12-09): no 24 h run, sleep/wake cycles, hot-plug (no second display) or hour-long network loss; known limitation. Covered only by earlier spot checks (sleep/wake in 1.x, simulated offline in 4.x). 24 h run without memory growth; 10 sleep/wake cycles; display hot-plug; network loss |

## Milestone 7: Polish

| # | Task | Done when |
|---|---|---|
| 7.1 | About window with attribution and config path | Manual: shows Open-Meteo, Natural Earth and NASA credits |
| 7.2 | Final pass over `default-config.json` comments and README install steps (done 2026-12-09: README rewritten and followed from an empty config folder; default config unchanged) | A new user can install, set a location and see their region using only the README |
| 7.3 | Full re-run of the desktop-integration checklist and the 24 h reliability run on the installed (LaunchAgent) build (done 2026-12-09 except the 24 h run and the hands-on items; see [desktop-integration.md](desktop-integration.md#test-checklist)) | All items pass or are documented as known limitations |

## Sun position tests

Implement the algorithm in [data-model.md](data-model.md#solar-position) and test with a ±1.5° tolerance:

| Case | Expectation |
|---|---|
| Lat 0, lon 0, 2025-03-20 12:07 UTC | elevation > 88° |
| Tromsø (69.65, 18.96), 2025-12-21 11:00 UTC | elevation < 0° (polar night) |
| Tromsø, 2025-06-21 23:00 UTC | elevation > 0° (midnight sun) |
| Bengaluru (12.97, 77.59), 2025-06-21 00:00 UTC (05:30 local, just before sunrise) | elevation between −10° and 0° |
| Bengaluru, 2025-06-21 06:50 UTC (near solar noon) | elevation > 75°; azimuth within 30° of north (sun is north of the zenith in June) |
| Lisbon (38.72, −9.14), 2025-12-21 12:40 UTC (near solar noon) | azimuth within 10° of 180° |
