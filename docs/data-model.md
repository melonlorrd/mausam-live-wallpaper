# Data Model, Coordinates and Interfaces

This is the contract between components. Types and signatures here are normative: implement them as written unless a change is agreed and this file is updated.

## Units

| Quantity | Unit |
|---|---|
| Latitude, longitude | degrees (lat ∈ [-90, 90], lon ∈ [-180, 180)) |
| Wind components `u`, `v` | m/s, `u` positive east, `v` positive north |
| Cloud cover | fraction 0–1 (Open-Meteo returns 0–100; divide by 100) |
| Precipitation | mm per hour |
| Time | `Date` in UTC; Open-Meteo times are Unix seconds |
| Angles in shaders | radians |

Constant: `metersPerDegree = 111_320.0`.

## Coordinate spaces

### 1. Geographic
`(lat, lon)` in degrees.

### 2. Map space (region-local, degrees)
Centred on the region centre `(lat0, lon0)`:

```text
x = wrap180(lon - lon0) · cos(lat0)      // east positive
y = lat - lat0                           // north positive
```

`wrap180(a)` returns `a` normalised to [-180, 180). One map unit is `metersPerDegree` metres in both axes.

Inverse:

```text
lat = lat0 + y
lon = wrap180(lon0 + x / cos(lat0))
```

### 3. Region UV
The visible region spans `x ∈ [-W/2, W/2]`, `y ∈ [-H/2, H/2]`:

```text
uvX = x / W + 0.5          // 0 = west edge, 1 = east edge
uvY = 0.5 - y / H          // 0 = north edge, 1 = south edge
```

Particle positions are stored in region UV.

### 4. Display UV
Each display shows the region aspect-filled. For a display with aspect `a_d = width/height` and region aspect `a_r = W/H`:

```text
if a_d >= a_r:  scale = (1, a_r / a_d)   // display is wider: crop top/bottom
else:           scale = (a_d / a_r, 1)   // display is taller: crop left/right
regionUV = 0.5 + (displayUV - 0.5) * scale
```

### Velocity conversion
Region UV velocity from wind (per second, before visual scaling):

```text
duvX/dt =  u / (metersPerDegree · W)
duvY/dt = -v / (metersPerDegree · H)
```

## Swift types

All value types are `Sendable`; persisted ones are `Codable`.

```swift
struct Coordinate: Codable, Sendable, Hashable {
    var latitude: Double
    var longitude: Double
}

/// A rectangle in map space centred on `center`.
struct Region: Codable, Sendable, Hashable {
    var center: Coordinate        // already snapped to `spacing`
    var width: Double             // W, map-space degrees; multiple of `spacing`
    var height: Double            // H, map-space degrees; multiple of `spacing`
    var spacing: Double           // grid spacing in map-space degrees

    func mapPoint(_ c: Coordinate) -> SIMD2<Double>        // geographic → map
    func coordinate(map p: SIMD2<Double>) -> Coordinate    // map → geographic
    func uv(_ c: Coordinate) -> SIMD2<Double>              // geographic → region UV
    func contains(_ c: Coordinate, margin: Double) -> Bool // margin as a fraction of W/H
}

/// Grid of sample points, row-major, row 0 = north, column 0 = west.
struct RegionGrid: Codable, Sendable, Hashable {
    var region: Region
    var columns: Int              // nx
    var rows: Int                 // ny
    var points: [Coordinate]      // count == columns * rows
    func index(column: Int, row: Int) -> Int { row * columns + column }
}

/// Grid size without a location (W/s + 3 by H/s + 3); shared by makeGrid, the synthetic field and the budget.
struct GridLayout: Equatable, Sendable {
    var width: Double, height: Double, spacing: Double
    var columns: Int, rows: Int, pointCount: Int    // computed
    init(width: Double, spacing: Double, aspect: Double)   // via RegionMath.size
    init(_ region: Region)
    func mapPoint(column: Int, row: Int) -> SIMD2<Double>
}

struct FieldForecast: Codable, Sendable {
    var grid: RegionGrid
    var times: [Date]             // hourly, ascending, UTC
    // Each array has times.count * grid.points.count values,
    // laid out [time][row][column].
    var windU: [Float]
    var windV: [Float]
    var cloudLow: [Float]         // 0–1
    var cloudMid: [Float]         // 0–1
    var cloudHigh: [Float]        // 0–1
    var precipitation: [Float]    // mm/h
    var fetchedAt: Date
}

struct PointForecast: Codable, Sendable {
    var coordinate: Coordinate    // snapped
    var time: Date
    var temperature: Double       // °C
    var relativeHumidity: Double  // %
    var surfacePressure: Double   // hPa
    var windSpeed: Double         // m/s
    var windDirection: Double     // degrees, "from"
    var cloudCover: Double        // 0–1
    var precipitation: Double     // mm/h
    var isDay: Bool
    var fetchedAt: Date
}

/// The `location` value from the config file.
enum LocationSetting: Sendable, Equatable {
    case none
    case name(String)
    case coordinate(Coordinate, name: String?)
}

/// A location ready to use.
struct ResolvedPlace: Codable, Sendable, Equatable {
    var displayName: String       // "Bengaluru, Karnataka" or "12.97°N 77.59°E"; admin1 omitted when equal to name
    var coordinate: Coordinate    // as given or as geocoded; snapped only when used for a region
    var country: String?          // geocoded places only; printed by `check` (added 2026-12-08)
}

struct AppConfiguration: Sendable, Equatable {
    var location: LocationSetting = .none
    var quality: QualityLevel = .balanced
    var regionWidth: Double = 24      // clamped 8...60
    var refreshHours: Double = 2      // clamped 1...3
    var gridSpacing: Double = 1       // clamped 0.5...2
    var showClouds = true
    var showCoastlines = true
    var showOverlay = false
    var batterySaver = true
    var mirrorSystemWallpaper = true  // D31
}
// AppConfiguration: Decodable with a tolerant custom init(from:);
// rules in app-and-settings.md#parsing-rules.

/// Which two forecast hours to show and how far between them we are.
struct FieldFrame: Sendable, Equatable {
    var index0: Int
    var index1: Int
    var blend: Float              // 0 at index0, 1 at index1
    var isStale: Bool
}
```

## Component interfaces

```swift
protocol WeatherProvider: Sendable {
    func fetchField(grid: RegionGrid) async throws -> FieldForecast
    func fetchPoint(_ coordinate: Coordinate) async throws -> PointForecast
}

protocol Geocoding: Sendable {
    func search(_ query: String) async throws -> [GeocodingResult]
}

struct GeocodingResult: Codable, Sendable, Hashable {
    var name: String
    var admin1: String?
    var country: String?
    var coordinate: Coordinate
}

@MainActor
final class ConfigStore {
    var current: AppConfiguration { get }
    /// Called with (new, previous) after each successful reload that changed something.
    var onChange: ((AppConfiguration, AppConfiguration) -> Void)? { get set }
    /// Called when `lastError` changes, including on parse failures (which never reach `onChange`).
    var onStatusChange: (() -> Void)? { get set }
    /// Last parse problem, for the status line; nil when the file is valid.
    var lastError: String? { get }
    func reload()
    // Callbacks instead of the originally specified AsyncStream (2026-12-08): the status line also has to
    // react to parse errors, and both run on the main actor with no suspension needed.
}

@MainActor
final class PlaceResolver {
    func resolve(_ setting: LocationSetting) async -> Result<ResolvedPlace, PlaceError>
}

enum PlaceError: Error, Equatable { case notSet, notFound(String), network }

/// Pure functions; unit-tested.
enum RegionMath {
    static func snap(_ c: Coordinate, spacing: Double) -> Coordinate
    static func makeRegion(around c: Coordinate, width: Double, aspect: Double, spacing: Double) -> Region
    static func needsNewRegion(current: Region, location: Coordinate, threshold: Double = 0.25) -> Bool
    static func makeGrid(for region: Region) -> RegionGrid
}

enum WindMath {
    static func components(speed: Double, fromDirection degrees: Double) -> (u: Double, v: Double)
}

enum FieldTiming {
    static func frame(for date: Date, times: [Date]) -> FieldFrame?
}

enum SolarPosition {
    /// Elevation and azimuth in degrees; azimuth clockwise from north.
    static func compute(date: Date, coordinate: Coordinate) -> (elevation: Double, azimuth: Double)
}

actor WeatherCache {
    func field(for region: Region) -> FieldForecast?
    func store(_ forecast: FieldForecast) throws
    func point() -> PointForecast?
    func store(_ point: PointForecast) throws
}

enum RenderState: Sendable, Equatable {
    case running(framesPerSecond: Int, quality: QualityLevel)
    case paused(PauseReason)
}

enum PauseReason: Sendable, Equatable {
    case userPaused, occluded, displayAsleep, screenLocked, systemSleep, thermalCritical
}

enum QualityLevel: String, Codable, Sendable { case low, balanced, high }
```

### Ownership

- `AppCoordinator` (`@MainActor`) owns every component, wires them together and holds the current `Region`, `FieldForecast` and `RenderState`.
- `Renderer` (`@MainActor`) owns all Metal objects. It receives new `FieldForecast` values and settings from the coordinator and never fetches anything itself.
- `WeatherCache` is an `actor`. `OpenMeteoProvider` is a `struct` using `URLSession.shared`.
- Field-to-texture conversion (`FieldBuilder`) runs on the main actor when uploading, because `MTLTexture` is not `Sendable`. The heavy array work is cheap (under 1 ms for 500 points) so this is acceptable.

## Solar position

Low-precision algorithm (about 0.5° accuracy, enough for palette and lighting). All angles in degrees unless noted; normalise angles to [0, 360) where marked.

```text
jd  = date.timeIntervalSince1970 / 86400 + 2440587.5      // Julian date
n   = jd - 2451545.0                                      // days since J2000
L   = norm360(280.460 + 0.9856474 · n)                    // mean longitude
g   = norm360(357.528 + 0.9856003 · n)                    // mean anomaly
λ   = L + 1.915 · sin(g) + 0.020 · sin(2g)                // ecliptic longitude
ε   = 23.439 - 0.0000004 · n                              // obliquity
RA  = atan2(cos(ε) · sin(λ), cos(λ))                      // right ascension
dec = asin(sin(ε) · sin(λ))                               // declination
GMST = norm360(280.46061837 + 360.98564736629 · n)        // degrees
H   = norm180(GMST + lon - RA)                            // hour angle
φ   = lat
elevation = asin(sin(φ) · sin(dec) + cos(φ) · cos(dec) · cos(H))
azimuth   = norm360(atan2(-sin(H), tan(dec) · cos(φ) - sin(φ) · cos(H)))   // clockwise from north
```

Tests are listed in [roadmap.md](roadmap.md#sun-position-tests).

## Persistence formats

| File | Type | Notes |
|---|---|---|
| `~/.config/mausam-live-wallpaper/config.json` | `AppConfiguration` | Read-only for the app; see [app-and-settings.md](app-and-settings.md#config-file) |
| `~/Library/Caches/mausam-live-wallpaper/field-<key>.json` | `FieldForecast` | `key = "\(lat0)_\(lon0)_\(W)_\(H)_\(spacing)"` with values formatted `%.2f` |
| `~/Library/Caches/mausam-live-wallpaper/point.json` | `PointForecast` | Only the latest |
| `~/Library/Caches/mausam-live-wallpaper/geocode.json` | `[String: ResolvedPlace]` | Keyed by the exact config string |

Encode with `JSONEncoder` using `.secondsSince1970` dates. Keep at most 5 field files; delete the least recently modified beyond that.
