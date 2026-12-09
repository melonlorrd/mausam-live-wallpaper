# App, Configuration and Lifecycle

## Menu bar

`NSStatusItem`, SF Symbol `wind`. Menu: status line (disabled) | Pause/Resume (not saved) | Open Config File, Reveal Config in Finder, Reload Config | About Mausam Live Wallpaper, Debug Panel... (`--dev` only) | Quit Mausam Live Wallpaper.

- Open Config File: `NSWorkspace.shared.urlForApplication(toOpen: .plainText)` then `open([url], withApplicationAt:configuration:)`; fall back to TextEdit.
- Reload Config re-reads immediately. Quit cleans up and calls `exit(0)`.

| Situation | Status line |
|---|---|
| No location | "Set a location in config.json" |
| Geocoding | "Finding Lisbon…" |
| Not found | "Couldn't find \"Lisbn\". Check the location in config.json" |
| Config error | "Config error: line 4. Using previous settings" |
| Fetching | "Updating weather…" |
| Normal | "Bengaluru · updated 40 min ago" |
| Offline | "Offline · last updated 5 h ago" |

## Config file

Path `~/.config/mausam-live-wallpaper/config.json`, or `$XDG_CONFIG_HOME/mausam-live-wallpaper/config.json`. If missing, create the folder and copy `Resources/default-config.json` (the only write ever). The default file is commented JSON5 with `location: null` and examples for a name (`"Bengaluru"`) and an object (`{ "latitude": 12.97, "longitude": 77.59, "name": "Home" }`), plus every key below except `gridSpacing`, each with a one-line comment.

| Key | Type | Default | Valid |
|---|---|---|---|
| `location` | null, string, `{latitude, longitude, name?}` | null | string 2–100 chars; lat −90…90, lon −180…180 |
| `quality` | string | `"balanced"` | `low`, `balanced`, `high` |
| `regionWidth` | number | 24 | 8–60 (degrees of longitude) |
| `refreshHours` | number | 2 | 1–3 |
| `gridSpacing` | number | 1 | 0.5–2 (advanced) |
| `showClouds`, `showCoastlines` | bool | true | |
| `showOverlay` | bool | false | |
| `batterySaver` | bool | true | lower frame rate on battery / Low Power Mode |
| `mirrorSystemWallpaper` | bool | true | set a still of the frame as the system wallpaper (D31) |

Parsing: `JSONDecoder` with `allowsJSON5 = true`; custom `init(from:)` decoding each key with `try?`. Missing key: default. Unknown key: ignored, warned once. Out of range: clamped, logged. Wrong type: default, warned. Whole file unparsable: keep previous config (defaults on first load), status line shows the error with line number, log it.

Live reload: watch the **folder** with `DispatchSource.makeFileSystemObjectSource` (`.write`, fd from `open(path, O_EVTONLY)`), since editors replace files. Debounce 300 ms, re-read, apply only differences. If the folder disappears, re-create the watcher when it returns (checked on Reload Config and once a minute).

As built (task 3.3, 2026-12-08): `ConfigParser` decodes the file into a generic JSON value first, then checks each key on its own, so one wrong type never loses the other keys. Applied live: `regionWidth`, `gridSpacing`, `mirrorSystemWallpaper`. `quality` and `batterySaver` apply live (task 6.1). `location` resolves in task 3.4; `refreshHours` in Milestone 4; `showClouds`, `showCoastlines`, `showOverlay` once those layers exist (3.6, 5.x). Measured: an editor-style save (new file moved over the old) applied in 0.33 s. If the folder disappears, the watcher re-arms on Reload Config or within a minute.

Location: coordinates used directly (name = `name` or `12.97°N 77.59°E`); strings geocoded ([location-and-regions.md](location-and-regions.md)), cached by exact string; null or unresolvable: synthetic field and status line.

## Files on disk

| Path | Written by |
|---|---|
| `~/.config/mausam-live-wallpaper/config.json` | User (app creates once) |
| `~/Library/Caches/mausam-live-wallpaper/` | App: forecasts, geocoding, `wallpaper/` stills, `original-wallpaper.json` |
| `~/Library/Logs/mausam-live-wallpaper.log` | LaunchAgent stdout/stderr |
| `~/.local/share/mausam-live-wallpaper/`, `~/.local/bin/mausam-live-wallpaper` | `install.sh` |
| `~/Library/LaunchAgents/com.example.mausam-live-wallpaper.plist` | `install.sh` |

## Lifecycle

| Event | Behaviour |
|---|---|
| Config changed | New location: region change. Quality: reallocate textures. Toggles: uniforms only. Refresh: restart schedule |
| Network lost / restored (`NWPathMonitor` `.satisfied`) | Keep animating on cache; offline after next failed fetch / fetch if due |
| System sleep / wake | Pause and cancel in-flight fetches / resume, fetch if due |
| Display change | Rebuild windows and per-display textures |
| Metal device removed | Rebuild renderer |
| Quit / crash | Close windows, cancel tasks, `exit(0)` / LaunchAgent restarts within 10 s |

## About window

Small `NSWindow`: name, version, "Weather data by Open-Meteo.com (CC BY 4.0)" with link, "Map data from Natural Earth (public domain)", "Night lights: NASA Earth Observatory (public domain)", config path.

As built (task 7.1, 2026-12-09): `AboutWindowController`, AppKit only (wind symbol, centred stack); "Open-Meteo.com" links to https://open-meteo.com/; the config path is selectable and truncates in the middle. Menu: "About Mausam Live Wallpaper" in every build. Verified on hardware. macOS 26+ (D35): clear, full-size-content window, hidden title, content in one `NSGlassEffectView` (corner radius 0; the window clips it to the system corner shape), movable by its background.
