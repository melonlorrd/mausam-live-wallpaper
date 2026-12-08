# Weather Data

Types referenced here are defined in [data-model.md](data-model.md).

## Source

Open-Meteo forecast API, accessed with `URLSession.shared` (set `User-Agent: mausam-live-wallpaper/<version>`; no personal details). No API key. Data is CC BY 4.0, free for non-commercial use. Show "Weather data by Open-Meteo.com" in the About window and in the overlay.

## Field request

```text
GET https://api.open-meteo.com/v1/forecast
    ?latitude=<lat1>,<lat2>,...
    &longitude=<lon1>,<lon2>,...
    &hourly=wind_speed_10m,wind_direction_10m,cloud_cover_low,cloud_cover_mid,cloud_cover_high,precipitation
    &wind_speed_unit=ms
    &timeformat=unixtime
    &past_hours=1
    &forecast_hours=48
```

- Format each coordinate with 4 decimal places.
- **Batch** the grid into requests of at most **100 points**, preserving order. Send batches sequentially with 250 ms between them.
- Set a 30 s timeout per request.

### Response shape

- With **2 or more** locations the body is a JSON **array**, one object per location, **in request order**.
- With **1** location the body is a single JSON **object**. The decoder must accept both.

Each object:

```json
{
  "latitude": 12.875, "longitude": 77.625,
  "hourly": {
    "time": [1765180800, 1765184400],
    "wind_speed_10m": [3.2, 3.5],
    "wind_direction_10m": [80, 85],
    "cloud_cover_low": [20, 35],
    "cloud_cover_mid": [0, 5],
    "cloud_cover_high": [60, 40],
    "precipitation": [0.0, 0.1]
  }
}
```

Rules:

- **Match results to grid points by position, never by the returned `latitude`/`longitude`.** Open-Meteo returns the model cell's coordinates, which differ from the request.
- All locations share the same `time` array; take it from the first object and verify the others match.
- Any value may be `null`. Replace a null with the average of non-null neighbours in the same hour (4-neighbourhood); if none, use 0.
- Convert: cloud cover ÷ 100; wind with `WindMath.components`.
- An HTTP error body looks like `{"error": true, "reason": "..."}`. Log `reason`.
- As built (task 4.2, 2026-12-09): ephemeral session (no cookies, no URL cache), User-Agent `mausam-live-wallpaper/<version>`, longitudes normalised to [-180, 180) in requests. Wind is converted to u/v before null filling, so directions are never averaged; null filling reads only original values, so its result does not depend on scan order. Fixtures recorded once from the real API (2026-12-09): `forecast-single`, `forecast-grid` (2 × 2 around 12–13 °N, 77–78 °E), `forecast-grid-nulls` (derived, nulls at known places), `forecast-error`, `forecast-point`.

## Point request

```text
GET https://api.open-meteo.com/v1/forecast
    ?latitude=<lat0>&longitude=<lon0>
    &current=temperature_2m,relative_humidity_2m,surface_pressure,wind_speed_10m,wind_direction_10m,cloud_cover,precipitation,is_day
    &wind_speed_unit=ms
    &timeformat=unixtime
```

The coordinate is the **snapped** location (same snapping as the region centre). Values are under `"current"`. Fetched on the same schedule as the field, only when the overlay is enabled.

## Schedule

| Event | Action |
|---|---|
| Launch | Load cache for the current region; fetch if cache is missing or older than the refresh interval |
| Every refresh interval (default 2 h, allowed 1–3 h) | Fetch field (and point if overlay on) |
| New region | Load cache or fetch immediately |
| Wake / network restored | Fetch if the last successful fetch is older than the refresh interval |
| Fetch fails | Retry after 1, 2, 4, 8, 16 min, then fall back to the normal interval |
| HTTP 429 | Wait for `Retry-After` seconds if present, otherwise 1 h |

Use a single `Task` loop in `AppCoordinator` for scheduling; cancel and restart it on region change. Never fetch from rendering code.

As built (task 4.4, 2026-12-09): `WeatherScheduler` (main actor) owns the loop; `AppCoordinator` restarts it on a new region or when width, spacing, refresh interval or overlay change. The region is built with the budget plan's spacing and the loop uses its interval. System sleep stops the loop (cancelling a fetch in flight), wake restarts it (fetching only if overdue). `NWPathMonitor` reports the current state when it starts, so only a change from unavailable to available counts as "network restored". Status line: "Updating weather…", "<place> · updated 40 min ago" (refreshed every minute), "Offline · last updated 5 h ago" or "Offline · no weather yet". `--dev` Debug Panel "Simulate offline" makes every request fail like a lost network. Verified on hardware: fetch at launch (513 points × 49 h in 3.5 s, next in 2.05 h as budgeted), cache used on restart without a fetch, simulated offline retried after 60 s then 120 s, recovery at once when back online. Not observed live: the full 2 h interval (logged as scheduled) and a real network loss.

## Cache

`WeatherCache` is an `actor` holding the current forecasts in memory and on disk under `~/Library/Caches/mausam-live-wallpaper/` (formats in [data-model.md](data-model.md#persistence-formats)).

- **Field forecasts** are keyed by region (centre, width, height, spacing). Keep at most **5** files; when storing a sixth, delete the least recently modified. Reading a file updates its modification date (`FileManager.setAttributes`), so frequently used regions stay.
- **Point forecast:** only the latest is kept.
- **Geocoding results:** one `geocode.json` dictionary keyed by the exact config string. Successful lookups only.
- Write with `Data.write(to:options: .atomic)`. A file that fails to decode is deleted and treated as missing.
- On launch, the cache for the current region is used immediately if present, whatever its age; a fetch follows if it is older than the refresh interval.
- A forecast is **stale** when `FieldTiming.frame` reports `isStale` (now is past the last forecast hour). Stale data keeps animating on the last hour and the status line and overlay show its age.
- Offline cold start verified (task 4.7, 2026-12-09) with `MAUSAM_SIMULATE_OFFLINE=1` (`--dev` only; starts with every request failing like a lost network) and a cache made 5 h old: the cached wind was drawn 0.13 s after launch, the fetch failed and was retried after 60 s, and the status line read "Offline · last updated 5 h ago". A real Wi-Fi-off test is left to the maintainer (it would also disconnect the agent).

## Request budget

Open-Meteo's free tier allows about 10,000 calls per day, and each location in a request counts as one call. `RequestBudget` enforces:

```text
callsPerDay = points × (24 / refreshHours) + (overlay ? 24 / refreshHours : 0)
callsPerDay must be ≤ 6,000      // 60% of the limit, leaves headroom
```

If over budget, first increase the refresh interval up to 3 h, then increase spacing to 1.5° and then 2°. Default: 486 points × 12 = 5,832 + 12 = 5,844 calls/day.

Unit tests: default settings pass; W=40 with s=1 is adjusted; result never exceeds 6,000.

As built (task 4.1, 2026-12-09): at the configured spacing the interval grows only as far as needed (≤ 3 h); once the grid is coarsened (1.5°, then 2°) the interval is 3 h. Gap found by the exhaustive test: very wide regions on tall displays (e.g. W = 60 at 4:3) exceed 6,000 even at 2° and 3 h; with no coarser spacing allowed, the interval then grows beyond 3 h until it fits. `check` prints the plan and any adjustment.

## Wind conventions

Direction is where the wind comes **from**, clockwise from north:

```swift
static func components(speed: Double, fromDirection degrees: Double) -> (u: Double, v: Double) {
    let r = degrees * .pi / 180
    return (-speed * sin(r), -speed * cos(r))
}
```

Unit tests:

| speed, direction | (u, v) |
|---|---|
| 10, 0 (from north) | (0, -10) |
| 10, 90 (from east) | (-10, 0) |
| 10, 180 (from south) | (0, 10) |
| 10, 270 (from west) | (10, 0) |

Always interpolate `u`/`v`, never angles.

## Time selection

`FieldTiming.frame(for: now, times:)`:

- `index0` = last index with `times[i] <= now`; `index1 = index0 + 1`; `blend = (now - times[index0]) / (times[index1] - times[index0])`.
- If `now < times[0]`: `index0 = index1 = 0`, `blend = 0`.
- If `now >= times.last`: `index0 = index1 = last`, `blend = 0`, `isStale = true`.
- Return `nil` for an empty array.

Unit tests cover all four cases.

## Field builder (textures)

Runs only when the forecast changes or `index0` changes. Creates/updates:

| Texture | Pixel format | Size | Contents |
|---|---|---|---|
| `wind0`, `wind1` | `.rg16Float` | columns × rows | `u`, `v` (m/s) for `index0` / `index1` |
| `cloud0`, `cloud1` | `.rgba16Float` | columns × rows | low, mid, high (0–1), precipitation (mm/h) |

- Row 0 of the texture is grid row 0 (north).
- Convert `Float` to `Float16` on the CPU and upload with `replace(region:mipmapLevel:withBytes:bytesPerRow:)`.
- `blend` is passed to shaders every frame in the uniforms; it is not baked into textures.

Also computed here, for the overlay fallback when no point forecast exists: the wind at the grid point nearest the region centre.

As built (task 4.5, 2026-12-09): `FieldBuilder.hour` slices one forecast hour into the texture layout; `FieldSource` (formerly `SyntheticFieldSource`) shows the forecast when there is one, uploads hours `index0`/`index1`, and a timer uploads the next pair at each forecast hour (once stale, it checks every minute). `fieldBlend` = (now − t0) / (t1 − t0) from the wall clock each frame, held at 1 until the next pair is uploaded. Region size, grid size and spacing in the uniforms come from the forecast's grid. A Debug Panel mood replaces the forecast with the synthetic field ("Live" shows the forecast); `--dev` "Forecast clock" shifts the wall clock (e.g. to 10 s before the next hour). The overlay fallback wind arrives with the overlay (5.3). Verified on hardware: real wind around southern India from the cache, faded in over the synthetic sky; across a forecast-hour boundary the wind view changed by at most 1/255 per frame.

## Alternative sources

Not built in v1 (D26); keep `WeatherProvider` general. Plan B is NOAA GFS 0.25° via the NOMADS grib filter (`UGRD`/`VGRD` 10 m, `LCDC`/`MCDC`/`HCDC`, `PRATE`), which needs a GRIB2 decoder (templates 5.0, 5.2, 5.3) but has no per-point budget.

## Verification (manual, required for Milestone 4)

For Bengaluru, Lisbon and the mid-Pacific point, compare particle flow with earth.nullschool.net (surface wind) at the same time. Directions must agree; a mirrored or rotated field means a sign error.

Done 2026-12-08 ~19:10 UTC (task 4.6). earth.nullschool.net surface-wind readouts (`#current/wind/surface/level/.../loc=<lon>,<lat>`) against the wallpaper's particle motion, measured by matching a patch between two captured frames (direction the pattern moves, converted to "from"):

| Place | Point | earth.nullschool (from) | Wallpaper (from) |
|---|---|---|---|
| Bengaluru region | 13° N 84° E | 60° | 55° |
| | 12° N 70° E | 25° | 45° |
| | 8° N 86° E | 55° | 53° |
| Lisbon region | 39° N 14° W | 60° | 56° |
| | 36° N 12° W | 60° | 53° |
| | 42° N 14° W | 40° | 45° |
| Mid-Pacific | 4° N 145° W | 55° | 61° |
| | 4° S 150° W | 155° | 148° |

All agree within about 20° (different models and forecast hours, a few pixels of motion per measurement); the south-easterly at 4° S rules out a rotated or mirrored field. Two points gave no usable shift (static coastline and city lights dominate one patch; a nearly calm one) and are not counted.
