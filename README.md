# Mausam Live Wallpaper

A native macOS live wallpaper that shows the real atmosphere around a place you choose: wind drawn as slow streams of light, soft clouds drifting above, and a scene that shifts with the time of day and the weather.

It is a single small program with a menu bar icon. It runs quietly on the GPU and stops rendering whenever the wallpaper is hidden.

> **Status:** early development (Milestone 1: desktop integration). The specification lives in [`docs/`](docs/).

## Planned features

- Real wind and cloud forecasts from [Open-Meteo](https://open-meteo.com/), refreshed every couple of hours and blended smoothly between forecast hours.
- Works anywhere on Earth: set a city name or coordinates in a config file. Change it when you travel and the view glides to the new region.
- Day and night palettes based on the sun's position, with city lights at night.
- Works offline using cached forecasts.
- Low energy use: Metal compute and render pipelines, adaptive frame rate, pauses when covered or on low battery.
- **No admin password, ever.** Installs into your home folder. No `.app` bundle, no root, no `sudo`, no system daemons, no location tracking, no permission prompts.

## Requirements

- macOS 14 (Sonoma) or later
- Swift 6 toolchain (Xcode 16 Command Line Tools or Xcode 16)
- Apple silicon recommended

## Install (once available)

```bash
git clone <repo> mausam-live-wallpaper && cd mausam-live-wallpaper
scripts/install.sh
```

This builds the program, copies it to `~/.local/share/mausam-live-wallpaper/`, links it as `~/.local/bin/mausam-live-wallpaper`, and adds a user LaunchAgent so it starts at login. Nothing outside your home folder is touched.

Then set your location in `~/.config/mausam-live-wallpaper/config.json` (the menu bar item has "Open Config File"):

```jsonc
{
  "location": "Bengaluru",
  // or: "location": { "latitude": 12.97, "longitude": 77.59 },
}
```

Save the file and the wallpaper updates. Check the setup any time with `mausam-live-wallpaper check`.

The app sets a still of its own frame as your system wallpaper so Mission Control and login look the same as the live view. Uninstalling puts your previous wallpaper back. Turn this off with `"mirrorSystemWallpaper": false`.

| Task | Command |
|---|---|
| Restart | `scripts/restart.sh` |
| Uninstall (keeps config and caches) | `scripts/uninstall.sh` |
| Uninstall everything | `scripts/uninstall.sh --purge` |
| Logs | `~/Library/Logs/mausam-live-wallpaper.log`, or `log stream --predicate 'subsystem == "com.example.mausam-live-wallpaper"'` |

## Development

```bash
swift build
swift test
scripts/run-dev.sh        # runs in the foreground with shader hot reload and the Debug Panel
```

Details in [docs/build.md](docs/build.md).

## Documentation

Start with [docs/overview.md](docs/overview.md); tasks are in [docs/roadmap.md](docs/roadmap.md). Coding agents: [AGENTS.md](AGENTS.md).

## Data and attribution

- Weather data by [Open-Meteo](https://open-meteo.com/), licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Map data from [Natural Earth](https://www.naturalearthdata.com/) (public domain).
- Night lights from NASA Earth Observatory (public domain).

## License

Not decided yet.
