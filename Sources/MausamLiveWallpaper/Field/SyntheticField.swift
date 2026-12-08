import Foundation

/// Synthetic wind and cloud fields (docs/rendering.md, Debug overrides): shown before any real data
/// exists and for the Debug Panel moods. Pure, so it is unit-tested without Metal.
enum SyntheticField {
    enum Mood: String, CaseIterable, Sendable {
        case calm, windy, monsoon, clearNight

        var windScale: Float {
            switch self {
            case .calm: 0.4
            case .windy: 2.0
            case .monsoon, .clearNight: 1.0
            }
        }

        /// Low, mid, high cover (0–1) and precipitation (mm/h).
        var cloud: SIMD4<Float> {
            switch self {
            case .calm, .clearNight: SIMD4(0.1, 0.1, 0.1, 0)
            case .monsoon: SIMD4(0.9, 0.7, 0.5, 0)
            case .windy: SIMD4(0.4, 0.4, 0.4, 0)
            }
        }
    }

    /// Mood used until real data exists.
    static let defaultMood = Mood.calm

    /// A new synthetic "forecast hour" every `step`; shaders blend neighbours with `fieldBlend`,
    /// the same path real forecast hours take.
    static let step: TimeInterval = 60

    /// Wind from the west is positive u (rule 9: from 270° gives u = +speed).
    static let westerly: Float = 3

    /// Grid layout for a region (docs/location-and-regions.md, Region and Grid construction):
    /// one margin cell on every side, row 0 north, column 0 west.
    struct Grid: Equatable, Sendable {
        var width: Double     // W, map degrees
        var height: Double    // H, map degrees
        var spacing: Double   // s
        var columns: Int { Int((width / spacing).rounded()) + 3 }
        var rows: Int { Int((height / spacing).rounded()) + 3 }

        /// `H = round((W / aspect) / s) · s`, at least `4 s`; `W` rounded to a multiple of `s`.
        init(width: Double, spacing: Double, aspect: Double) {
            self.spacing = spacing
            self.width = (width / spacing).rounded() * spacing
            self.height = max(((self.width / aspect) / spacing).rounded() * spacing, 4 * spacing)
        }

        /// Map-space position of a grid point, x east and y north, origin at the region centre.
        func mapPoint(column: Int, row: Int) -> SIMD2<Double> {
            SIMD2(-width / 2 + Double(column - 1) * spacing, height / 2 - Double(row - 1) * spacing)
        }
    }

    /// One Rankine-like vortex. Positions and sizes are fractions of the region width or height,
    /// so the pattern looks the same at any region size. Positive `turn` is anticlockwise.
    struct Vortex: Sendable {
        var anchor: SIMD2<Double>       // fraction of (W, H) from the centre
        var orbitRadius: Double         // fraction of W
        var orbitPeriod: TimeInterval   // seconds per drift circle
        var phase: Double               // radians
        var coreRadius: Double          // fraction of W
        var maxSpeed: Double            // m/s at the core edge
        var turn: Double                // +1 anticlockwise, -1 clockwise
    }

    static let vortices: [Vortex] = [
        Vortex(anchor: [-0.25, 0.10], orbitRadius: 0.05, orbitPeriod: 1200, phase: 0, coreRadius: 0.12, maxSpeed: 6, turn: 1),
        Vortex(anchor: [0.25, -0.15], orbitRadius: 0.05, orbitPeriod: 1500, phase: 2.1, coreRadius: 0.10, maxSpeed: 5, turn: -1),
        Vortex(anchor: [0.05, 0.30], orbitRadius: 0.04, orbitPeriod: 1800, phase: 4.2, coreRadius: 0.08, maxSpeed: 4, turn: 1),
    ]

    /// Tangential speed of a Rankine vortex: solid rotation inside the core, `1/r` outside.
    static func rankineSpeed(distance r: Double, coreRadius: Double, maxSpeed: Double) -> Double {
        guard coreRadius > 0 else { return 0 }
        return r < coreRadius ? maxSpeed * r / coreRadius : maxSpeed * coreRadius / r
    }

    /// Wind (u east, v north, m/s) at a map-space point and time.
    static func wind(at point: SIMD2<Double>, time: TimeInterval, grid: Grid, mood: Mood) -> SIMD2<Float> {
        var velocity = SIMD2<Double>(Double(westerly), 0)
        let size = SIMD2(grid.width, grid.height)
        for vortex in vortices {
            let angle = vortex.phase + 2 * .pi * time / vortex.orbitPeriod
            let centre = vortex.anchor * size + vortex.orbitRadius * grid.width * SIMD2(cos(angle), sin(angle))
            let offset = point - centre
            let r = (offset * offset).sum().squareRoot()
            guard r > 0 else { continue }
            let speed = rankineSpeed(distance: r, coreRadius: vortex.coreRadius * grid.width, maxSpeed: vortex.maxSpeed)
            // Anticlockwise tangent of (dx, dy) is (-dy, dx).
            velocity += vortex.turn * speed / r * SIMD2(-offset.y, offset.x)
        }
        return SIMD2<Float>(velocity) * mood.windScale
    }

    /// Wind for every grid point as interleaved (u, v), laid out [row][column] like `wind0`.
    static func windGrid(_ grid: Grid, time: TimeInterval, mood: Mood) -> [Float] {
        var values: [Float] = []
        values.reserveCapacity(grid.columns * grid.rows * 2)
        for row in 0..<grid.rows {
            for column in 0..<grid.columns {
                let wind = wind(at: grid.mapPoint(column: column, row: row), time: time, grid: grid, mood: mood)
                values.append(wind.x)
                values.append(wind.y)
            }
        }
        return values
    }

    /// Cloud cover for every grid point as interleaved (low, mid, high, precipitation).
    static func cloudGrid(_ grid: Grid, mood: Mood) -> [Float] {
        let cloud = mood.cloud
        return Array((0..<(grid.columns * grid.rows)).map { _ in [cloud.x, cloud.y, cloud.z, cloud.w] }.joined())
    }

    /// The synthetic hour containing `time`, and how far through it `time` is (0..<1).
    static func hour(at time: TimeInterval) -> (start: TimeInterval, blend: Float) {
        let start = (time / step).rounded(.down) * step
        return (start, Float((time - start) / step))
    }
}
