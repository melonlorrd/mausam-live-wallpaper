# Location and Regions

The app is location-generic. It shows the region around a place the user sets in the config file, anywhere on Earth. No location, region or time zone is hard-coded in app code. Coordinate spaces and types are defined in [data-model.md](data-model.md).

## Where the location comes from

Only from the `location` key in the config file ([app-and-settings.md](app-and-settings.md#config-file)): a place name or coordinates. There is no automatic location: no CoreLocation, no IP lookup, no permission prompt (D21). When the user travels, they edit the config and the view moves.

Resolution order at launch and on every config change:

1. `location` is coordinates: use them.
2. `location` is a string: use the cached geocoding result for that exact string if present, otherwise call the Geocoding API below.
3. `location` is `null`, or the lookup fails or returns nothing: render the synthetic field and show the matching status line. If a previous valid location exists in this session, keep showing it instead.

Only the region centre and grid points (snapped to the grid) are sent to the weather API. The geocoding request necessarily sends the place name the user typed.

## Geocoding API

```text
GET https://geocoding-api.open-meteo.com/v1/search?name=<percent-encoded string>&count=1&language=en&format=json
```

Response (relevant fields):

```json
{ "results": [ { "name": "Bengaluru", "latitude": 12.97194, "longitude": 77.59369,
                 "country": "India", "admin1": "Karnataka" } ] }
```

- `results` is absent when nothing matches; treat that as "not found".
- Display name: `name`, plus `admin1` if present (for example "Bengaluru, Karnataka"). Shown in the status line and overlay; `check` also prints the country.
- On a network error, retry with the same backoff as weather fetches; do not cache failures.
- As built (task 3.4, 2026-12-08): `OpenMeteoGeocoder` uses an ephemeral `URLSession` (no cookies, no URL cache) with User-Agent `mausam-live-wallpaper`; the system log never contains the place (only `--dev` stderr does). HTTP 429 waits for `Retry-After` (else 1 h). The display name drops `admin1` when it equals `name` ("Lisbon", not "Lisbon, Lisbon"). Status line: "Finding Lisbon…" during an uncached lookup, "Couldn't find "Lisbn". Check the location in config.json" when nothing matches, the display name once resolved; with no location or a failed lookup the last place from this session stays. Verified on hardware: Bengaluru → Lisbon → Ushuaia → "Lisbn" → null; network-failure retries are covered by unit tests only (turning the network off would also cut the agent).

## Region construction

Inputs: location `c`, configured width `W` (default 24), spacing `s` (default 1), primary display aspect `a`.

1. **Snap the centre:** `lat0 = round(c.lat / s) · s`, `lon0 = wrap180(round(c.lon / s) · s)`.
2. **Size:** `W` rounded to a multiple of `s`; `H = round((W / a) / s) · s`, minimum `4·s`.
3. **Clamp latitude:** if `lat0 + H/2 > 85`, set `lat0 = 85 - H/2`; if `lat0 - H/2 < -85`, set `lat0 = -85 + H/2` (then re-snap down/up to a multiple of `s` inside the limit).

Default example at 16:10: `W = 24`, `H = 15`.

## Grid construction

The grid covers the region plus **one extra cell on every side** so interpolation at the edges has neighbours.

```text
columns = W / s + 3          // W/s + 1 points across, plus 2 margin
rows    = H / s + 3
for row in 0..<rows, col in 0..<columns:
    x = -W/2 + (col - 1) · s
    y =  H/2 - (row - 1) · s
    point = region.coordinate(map: (x, y))
```

Default: 27 × 18 = 486 points.

Note that in longitude the spacing is `s / cos(lat0)` degrees, so cells are square in map space.

### Sampling the grid from region UV

Texel centres sit on grid points. For region UV `(u, v)`:

```text
texX = (u · W / s + 1 + 0.5) / columns
texY = (v · H / s + 1 + 0.5) / rows
```

Use a `clampToEdge`, `linear` sampler.

## Hysteresis

```text
p = region.mapPoint(location)
newRegion = |p.x| > 0.25 · W  ||  |p.y| > 0.25 · H
```

Also create a new region when width, spacing or primary display aspect changes.

## Region change sequence

1. Start fetching the new field (or load it from cache).
2. When data is ready: fade the scene to the background colour over 1.5 s.
3. Swap field textures, reset trail textures to clear, re-seed all particles.
4. Fade in over 1.5 s.

If no data is available for the new region (offline, no cache), keep the old region and retry on the normal schedule.

With real data (task 4.5): a new region becomes the target while its field loads or fetches; the fade starts only when that field arrives, and without one the old region stays. The first real field for the region on screen also fades in over the synthetic sky (rule 12); later refreshes of the same region are applied directly.

As built (task 3.7, 2026-12-09): `SceneFade` drives `sceneFade` (launch 0→1 over 3 s; region change to 0 then back to 1, 1.5 s each). A change during a transition fades out from the current value (proportionally shorter), so nothing jumps; hysteresis compares with the region being faded to. The first region of a session appears with the launch fade, without a transition. At the bottom: apply the region (centre, sun), re-seed the particles (a one-off upload, rule 4) and clear every display's trails; the wallpaper still is refreshed 2 s after the fade-in. Step 1 (fetch the new field first) joins with real data (task 4.5). Measured Bengaluru → Lisbon: mean luminance 0.150 → 0.054 (background) → back to 0.147, largest frame-to-frame step 0.010.

## Antimeridian

`wrap180` in the map-space formulas handles it. Grid points are normalised to [-180, 180) before requests. Unit tests must cover a region centred at lon 179 and at lon -179.

## Unit tests (required)

| Test | Expectation |
|---|---|
| Snap (12.97, 77.59), s=1 | (13, 78) |
| Snap (-33.87, 151.21), s=1 | (-34, 151) |
| makeRegion at (69.65, 18.96), W=24, a=1.6 | H=15, centre (70, 19), north edge ≤ 85 |
| makeRegion at (80, 0), W=24, a=1.6 | centre latitude lowered so north edge ≤ 85 |
| makeGrid default | 27 × 18 points; point (col 1, row 1) is the north-west corner of the region |
| Grid around lon 179 | all longitudes in [-180, 180); east-side points are negative |
| needsNewRegion: move 0.2·W east | false |
| needsNewRegion: move 0.3·W east | true |
| mapPoint ↔ coordinate round trip | within 1e-9 |

## Test locations (manual: set them in the config file, or use the debug panel override)

| Location | Coordinate | Why |
|---|---|---|
| Bengaluru | 12.97, 77.59 | Developer's home; inland, tropical |
| Lisbon | 38.72, -9.14 | Coast, Atlantic |
| Mid-Pacific | 0.0, -150.0 | No land, no city lights |
| Tromsø | 69.65, 18.96 | High latitude, polar night / midnight sun |
| Suva, Fiji | -18.14, 178.44 | Antimeridian |
| "Trip" | Change `location` from "Bengaluru" to "Lisbon" and save | Region change sequence |
