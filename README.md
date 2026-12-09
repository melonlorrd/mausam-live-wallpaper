# Mausam Live Wallpaper

A native macOS live wallpaper that shows the real atmosphere around a place you choose: wind drawn as slow streams of light, soft clouds drifting above, coastlines and city lights, and a scene that shifts with the time of day and the weather.

It is a single small program with a menu bar icon. It runs on the GPU and stops rendering whenever the wallpaper is hidden.

## Features

- Real wind and cloud forecasts from [Open-Meteo](https://open-meteo.com/), refreshed every couple of hours and blended smoothly between forecast hours.
- Works anywhere on Earth: set a place name or coordinates in a config file. Change it when you travel and the view fades to the new region.
- Day, twilight and night palettes from the sun's position; city lights at night, dimmed under clouds.
- Works offline from cached forecasts.
- Low energy use: lower frame rate on battery, Low quality in Low Power Mode or when the Mac is hot, nothing drawn while the desktop is covered, asleep or locked.
- Optional corner overlay with the place, temperature, wind and cloud cover.
- **No admin password, ever.** Installs into your home folder. No `.app` bundle, no root, no `sudo`, no system daemons, no location tracking, no permission prompts.

## Requirements

- macOS 14 (Sonoma) or later
- Swift 6 toolchain: Xcode 16 or later, or just the Command Line Tools (`xcode-select --install`)
- Apple silicon recommended

## Install

```sh
git clone <repo> mausam-live-wallpaper
cd mausam-live-wallpaper
scripts/install.sh
```

This builds the program (a minute or two the first time), copies it to `~/.local/share/mausam-live-wallpaper/`, links it as `~/.local/bin/mausam-live-wallpaper`, and adds a user LaunchAgent so it starts now and at every login. Nothing outside your home folder is touched. Run it as yourself, never with `sudo`.

A wind icon appears in the menu bar and the wallpaper fades in with a calm sample sky.

## Set your location

1. Click the wind icon in the menu bar and choose **Open Config File**. The file is `~/.config/mausam-live-wallpaper/config.json`; it is created with comments the first time the wallpaper runs.
2. Replace `"location": null` with a place name or coordinates:

   ```jsonc
   "location": "Lisbon",
   // or
   "location": { "latitude": 38.72, "longitude": -9.14, "name": "Home" },
   ```

3. Save. Within a few seconds the menu shows the place and the wallpaper fades to that region with live weather.

Check the setup any time from Terminal:

```console
$ ~/.local/bin/mausam-live-wallpaper check
Config:   /Users/you/.config/mausam-live-wallpaper/config.json (ok)
Location: Lisbon, Lisbon District, Portugal (38.73, -9.15) from "Lisbon"
Region:   centre 39.0, -9.0  width 24°  height 16°  grid 27 x 19 (513 points)
Budget:   6,000 calls/day (limit 6,000)
```

If a place name is not found, `check` and the menu say so; try a larger nearby city or use coordinates. Only the place name is sent to the geocoder, and only coordinates rounded to the weather grid are sent to the weather service.

## Settings

All settings live in `config.json` (comments and trailing commas are fine) and apply when you save:

| Key | Default | What it does |
|---|---|---|
| `location` | `null` | Place name or `{ "latitude", "longitude", "name" }` |
| `quality` | `"balanced"` | `"low"`, `"balanced"` or `"high"`: detail and energy use |
| `regionWidth` | `24` | Degrees of longitude shown (8–60) |
| `refreshHours` | `2` | Hours between weather updates (1–3) |
| `showClouds` | `true` | Clouds over the wind |
| `showCoastlines` | `true` | Softly glowing coastlines |
| `showOverlay` | `false` | Place and current weather in the bottom-left corner |
| `batterySaver` | `true` | Lower frame rate on battery and in Low Power Mode |
| `mirrorSystemWallpaper` | `true` | Use a still of the wallpaper as the macOS wallpaper (see below) |

The menu also has Pause/Resume, Reveal Config in Finder, Reload Config, About and Quit. Settings are never changed from the menu.

### Why the system wallpaper changes

Mission Control, other Spaces and the login screen show the macOS wallpaper, not the live view. So the app sets a still of its own frame as the system wallpaper from time to time, and those places match the live view. Your previous wallpaper is recorded and put back when you uninstall. Turn this off with `"mirrorSystemWallpaper": false`.

macOS keeps a separate wallpaper for each Space and the app can only change the Space you are on, so each Space picks up the latest still when you visit it. A Space you have not visited for a while can show an older still in Mission Control. To refresh every Space at once, pick the newest file in `~/Library/Caches/mausam-live-wallpaper/wallpaper/` in System Settings → Wallpaper.

## Everyday commands

| Task | Command |
|---|---|
| Restart | `scripts/restart.sh` |
| Update after `git pull` | `scripts/install.sh` |
| Uninstall (keeps config and caches, restores your wallpaper) | `scripts/uninstall.sh` |
| Uninstall everything | `scripts/uninstall.sh --purge` |
| Logs | `~/Library/Logs/mausam-live-wallpaper.log`, or `log stream --predicate 'subsystem == "com.example.mausam-live-wallpaper"'` |

## Known limitations

- Tested on a single built-in display. Second displays, clamshell mode and fast user switching are untested.
- Long reliability runs (24 h, repeated sleep/wake, display hot-plug) have not been done.
- Resident memory is about 210 MB and CPU about 4 % of one core at 30 fps on a 14" MacBook Pro (details in [docs/performance.md](docs/performance.md)).

## Development

```sh
swift build
swift test                # with Command Line Tools only, see docs/build.md for the test flag
scripts/run-dev.sh        # foreground, with shader hot reload and the Debug Panel
```

Details in [docs/build.md](docs/build.md). Start with [docs/overview.md](docs/overview.md); tasks are in [docs/roadmap.md](docs/roadmap.md). Coding agents: [AGENTS.md](AGENTS.md).

## Data and attribution

- Weather data by [Open-Meteo](https://open-meteo.com/), licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Map data from [Natural Earth](https://www.naturalearthdata.com/) (public domain).
- Night lights from NASA Earth Observatory (public domain).

## License

Not decided yet.
