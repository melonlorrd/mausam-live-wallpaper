# Visual Design

The wallpaper should feel serene: like looking down on your part of the world from very high up, watching the air move. Atmospheric, minimal, immersive. No dashboard elements. How each layer is built is in [rendering.md](rendering.md).

## The scene

At night the background is deep ink-blue. Land is a shade lighter and warmer than the sea, and coastlines are soft glowing edges rather than drawn lines. Thin threads of pale cyan light flow across the screen, following the real wind: curling around pressure systems, bunching up along coasts and spreading out over open sea. Soft clouds drift above. City lights glow faintly amber through gaps in the clouds.

At dawn, the sunrise line slowly crosses the region and cloud edges pick up a peach rim. In the daytime the palette becomes a muted steel blue, still dark enough that desktop icons stay readable.

## Palette

Colours are defined for four key sun elevations and **interpolated linearly in linear RGB** between neighbouring keys by the current sun elevation at the region centre. Below −12° use Night; above +15° use Day.

| Token | Night (≤ −12°) | Twilight (−4°) | Golden (+4°) | Day (≥ +15°) |
|---|---|---|---|---|
| `bgTop` | `#05080F` | `#0B1020` | `#131624` | `#101A26` |
| `bgBottom` | `#0A1324` | `#1A1A33` | `#201C28` | `#16222F` |
| `landTint` (brightness multiplier) | 1.15 | 1.12 | 1.10 | 1.08 |
| `coastGlow` | `#1B3A4A` | `#2A3550` | `#3A3440` | `#243442` |
| `windLow` | `#0E4A55` | `#2A4560` | `#5A4A55` | `#4C6E85` |
| `windMid` | `#367C8C` | `#5A6C88` | `#7A624E` | `#5A6E7E` |
| `windHigh` | `#88AEC0` | `#9490A8` | `#928472` | `#808C98` |
| `cloudLit` | `#26303E` | `#463A44` | `#504440` | `#323A46` |
| `cloudShade` | `#0C1118` | `#16121E` | `#1E1822` | `#181D23` |
| `cityLight` | `#FFB866` | `#FFB866` × 0.6 | 0 | 0 |

Notes:

- Over land, the background is multiplied by `landTint · (1.0, 0.98, 0.94)`: slightly brighter and warmer than the sea.
- City lights additionally use `nightFactor` from [rendering.md](rendering.md#5-composite).
- With clouds at full cover at night, cloud tops use `cloudLit` (a fixed moonlight level). Moon phase is out of scope for v1.

### Brightness limit

After compositing, the mean luminance of the frame must stay below **0.25** (in sRGB, 0–1), so Finder's white icon labels stay readable. Verify with screenshots of each debug mood at day and night. If a combination exceeds it, darken the palette, not the particles.

As tuned (task 5.4, 2026-12-09): background (golden, day), coast glow, `windMid`, `windHigh` and both cloud tokens darkened in four measured passes; `windLow`, `landTint` and `cityLight` unchanged. Measured mean luminance (Bengaluru region, 3024 × 1964, all layers on, sun from the Debug Panel time override at 00:00 / 07:00 / 12:00): Calm 0.128 / 0.157 / 0.164; Windy 0.235 / 0.236 / 0.235; Monsoon 0.200 / 0.244 / 0.233; Clear night 0.161 / 0.177 / 0.183; Live 0.166 / 0.187 / 0.189. Before: up to 0.71 (monsoon noon). Windy and monsoon leave little headroom (worst 0.244).

## Weather moods

The weather sets the mood without any special-case code; these follow from the data and the palette. Use them as visual acceptance targets with the debug-panel moods:

| Mood | What you should see |
|---|---|
| Calm, clear | Few visible particles, slow, long fading trails, lots of empty space |
| Windy | Denser, brighter streams with tight curves |
| Monsoon / overcast | Heavy soft low cloud over most of the screen; particles visible through gaps |
| Clear night | The darkest scene; sharp city lights; faint moonlit cloud tops |

## Wind colour

Speed maps to `windLow → windMid → windHigh` (see `particleColour` in [rendering.md](rendering.md#2-trail-pass)). Never a rainbow scale.

## Rules for calm

- **Slow motion.** A 10 m/s wind crosses the region in about 30 s.
- **Long transitions.** Region changes fade over 3 s total; launch fades in over 3 s; palette follows the sun continuously.
- **Low brightness.** Mean luminance below 0.25.
- **No flicker.** Fade-in/out envelope, staggered lifetimes, steady frame rate.
- **Smooth gradients.** Dithering on every frame.

## Overlay (optional, off by default)

A transparent `NSView` above the Metal view, bottom-left corner of the **primary display only**, 24 pt from the left edge and 72 pt from the bottom (above the Dock area).

```text
Bengaluru, Karnataka
24°  ·  ↗ 3.4 m/s  ·  Clouds 40%
Updated 40 min ago  ·  Weather data by Open-Meteo.com
```

- Font: `NSFont.systemFont(ofSize: 13, weight: .regular)` for line 1–2, size 11 for line 3, `monospacedDigit`.
- Colour: white at 55% opacity (line 3 at 35%), with a 1 px black shadow at 30% opacity.
- The wind arrow points where the wind blows **to**.
- Units follow the system locale (`MeasurementFormatter`, `.providedUnit` off).
- Place name: `ResolvedPlace.displayName` (the geocoded name, the `name` given with coordinates, or formatted coordinates such as `12.97°N 77.59°E`).
- When data is stale, line 3 reads "Offline · last updated 5 h ago".

As built (task 5.3, 2026-12-09): `OverlayView` (AppKit labels in a stack, a subview of the primary display's `MTKView`, re-attached on screen changes); text from `OverlayText` (pure, tested). Line 2 appears once a point forecast exists; line 3 is "Updated 40 min ago", "Offline · last updated 5 h ago" or "Offline · no weather yet", always followed by the attribution (CC BY). Refreshed with the status line (each minute and on weather events); changed lines cross-fade 0.5 s; showing or hiding fades 1.5 s. Not in the mirrored wallpaper still. Temperature uses the short style ("24°C", "76°" in en_US), wind the locale's unit (km/h in en_IN). When the overlay is switched on while the field is still fresh, the scheduler delivers the cached point or fetches the point alone once (one call). Verified on hardware: layout at 24 / 72 pt, arrow agrees with the particles, simulated offline shows "Offline · no weather yet", switching off fades out.
