import Foundation

struct Coordinate: Codable, Sendable, Hashable {
    var latitude: Double
    var longitude: Double
}

/// A rectangle in map space centred on `center` (docs/data-model.md, Coordinate spaces).
struct Region: Codable, Sendable, Hashable {
    var center: Coordinate        // already snapped to `spacing`
    var width: Double             // W, map-space degrees; multiple of `spacing`
    var height: Double            // H, map-space degrees; multiple of `spacing`
    var spacing: Double           // grid spacing in map-space degrees

    private var cosLat0: Double { cos(center.latitude * .pi / 180) }

    /// Geographic to map space: x east, y north, in degrees of latitude; longitude scaled by cos(lat0).
    func mapPoint(_ c: Coordinate) -> SIMD2<Double> {
        SIMD2(RegionMath.wrap180(c.longitude - center.longitude) * cosLat0, c.latitude - center.latitude)
    }

    /// Map space to geographic, longitude normalised to [-180, 180).
    func coordinate(map p: SIMD2<Double>) -> Coordinate {
        Coordinate(latitude: center.latitude + p.y, longitude: RegionMath.wrap180(center.longitude + p.x / cosLat0))
    }

    /// Geographic to region UV: (0, 0) north-west corner, (1, 1) south-east corner.
    func uv(_ c: Coordinate) -> SIMD2<Double> {
        let p = mapPoint(c)
        return SIMD2(p.x / width + 0.5, 0.5 - p.y / height)
    }

    /// Inside the region grown by `margin` (a fraction of W and H) on every side.
    func contains(_ c: Coordinate, margin: Double) -> Bool {
        let p = mapPoint(c)
        return abs(p.x) <= width * (0.5 + margin) && abs(p.y) <= height * (0.5 + margin)
    }
}

/// Grid of sample points, row-major, row 0 = north, column 0 = west.
struct RegionGrid: Codable, Sendable, Hashable {
    var region: Region
    var columns: Int              // nx
    var rows: Int                 // ny
    var points: [Coordinate]      // count == columns * rows
    func index(column: Int, row: Int) -> Int { row * columns + column }
}

/// Size and spacing of a region grid, without a location: one margin cell on every side,
/// `W/s + 3` by `H/s + 3` points, row 0 north, column 0 west.
struct GridLayout: Equatable, Sendable {
    var width: Double     // W, map degrees
    var height: Double    // H, map degrees
    var spacing: Double   // s
    var columns: Int { Int((width / spacing).rounded()) + 3 }
    var rows: Int { Int((height / spacing).rounded()) + 3 }
    var pointCount: Int { columns * rows }

    /// The layout of a region of configured width on a display of the given aspect (`RegionMath.size`).
    init(width: Double, spacing: Double, aspect: Double) {
        self.spacing = spacing
        (self.width, self.height) = RegionMath.size(width: width, spacing: spacing, aspect: aspect)
    }

    init(_ region: Region) {
        (width, height, spacing) = (region.width, region.height, region.spacing)
    }

    /// Map-space position of a grid point, x east and y north, origin at the region centre.
    func mapPoint(column: Int, row: Int) -> SIMD2<Double> {
        SIMD2(-width / 2 + Double(column - 1) * spacing, height / 2 - Double(row - 1) * spacing)
    }
}

/// Region and grid construction (docs/location-and-regions.md). Pure.
enum RegionMath {
    /// Northern and southern limit of a region's edges, in degrees.
    static let latitudeLimit = 85.0

    /// `a` normalised to [-180, 180).
    static func wrap180(_ a: Double) -> Double {
        a - 360 * ((a + 180) / 360).rounded(.down)
    }

    /// Centre snapped to multiples of `spacing`, longitude wrapped.
    static func snap(_ c: Coordinate, spacing s: Double) -> Coordinate {
        Coordinate(latitude: (c.latitude / s).rounded() * s, longitude: wrap180((c.longitude / s).rounded() * s))
    }

    /// `W` rounded to a multiple of `s`; `H = round((W / aspect) / s) · s`, at least `4 s`.
    static func size(width: Double, spacing s: Double, aspect: Double) -> (width: Double, height: Double) {
        let w = max((width / s).rounded(), 1) * s
        return (w, max(((w / aspect) / s).rounded() * s, 4 * s))
    }

    static func makeRegion(around c: Coordinate, width: Double, aspect: Double, spacing s: Double) -> Region {
        var center = snap(c, spacing: s)
        let (w, h) = size(width: width, spacing: s, aspect: aspect)
        // Keep both edges within the latitude limit, then re-snap towards the equator.
        if center.latitude + h / 2 > latitudeLimit {
            center.latitude = ((latitudeLimit - h / 2) / s).rounded(.down) * s
        } else if center.latitude - h / 2 < -latitudeLimit {
            center.latitude = ((-latitudeLimit + h / 2) / s).rounded(.up) * s
        }
        return Region(center: center, width: w, height: h, spacing: s)
    }

    /// The region's `GridLayout` points as coordinates.
    static func makeGrid(for region: Region) -> RegionGrid {
        let layout = GridLayout(region)
        var points: [Coordinate] = []
        points.reserveCapacity(layout.pointCount)
        for row in 0..<layout.rows {
            for column in 0..<layout.columns {
                points.append(region.coordinate(map: layout.mapPoint(column: column, row: row)))
            }
        }
        return RegionGrid(region: region, columns: layout.columns, rows: layout.rows, points: points)
    }

    /// Hysteresis: a new region only once the location is more than `threshold` of W or H from the centre.
    static func needsNewRegion(current region: Region, location: Coordinate, threshold: Double = 0.25) -> Bool {
        let p = region.mapPoint(location)
        return abs(p.x) > threshold * region.width || abs(p.y) > threshold * region.height
    }
}
