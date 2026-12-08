import Foundation
import Testing
@testable import MausamLiveWallpaper

/// The required tests from docs/location-and-regions.md (Unit tests), plus edge cases.
@Suite struct RegionMathTests {
    private func coord(_ lat: Double, _ lon: Double) -> Coordinate { Coordinate(latitude: lat, longitude: lon) }

    @Test func snapBengaluru() {
        #expect(RegionMath.snap(coord(12.97, 77.59), spacing: 1) == coord(13, 78))
    }

    @Test func snapSydney() {
        #expect(RegionMath.snap(coord(-33.87, 151.21), spacing: 1) == coord(-34, 151))
    }

    @Test func regionAtTromso() {
        let region = RegionMath.makeRegion(around: coord(69.65, 18.96), width: 24, aspect: 1.6, spacing: 1)
        #expect(region.height == 15)
        #expect(region.center == coord(70, 19))
        #expect(region.center.latitude + region.height / 2 <= RegionMath.latitudeLimit)
    }

    @Test func regionNearPoleIsLowered() {
        let region = RegionMath.makeRegion(around: coord(80, 0), width: 24, aspect: 1.6, spacing: 1)
        #expect(region.center.latitude < 80)
        #expect(region.center.latitude + region.height / 2 <= RegionMath.latitudeLimit)
        #expect(region.center.latitude == region.center.latitude.rounded())  // still on the spacing
    }

    @Test func regionNearSouthPoleIsRaised() {
        let region = RegionMath.makeRegion(around: coord(-82, 30), width: 24, aspect: 1.6, spacing: 0.5)
        #expect(region.center.latitude - region.height / 2 >= -RegionMath.latitudeLimit)
        #expect((region.center.latitude / 0.5).rounded() * 0.5 == region.center.latitude)
    }

    @Test func defaultGrid() {
        let region = RegionMath.makeRegion(around: coord(12.97, 77.59), width: 24, aspect: 1.6, spacing: 1)
        let grid = RegionMath.makeGrid(for: region)
        #expect(grid.columns == 27 && grid.rows == 18 && grid.points.count == 486)
        // (col 1, row 1) is the region's north-west corner: map (-W/2, +H/2).
        let corner = region.mapPoint(grid.points[grid.index(column: 1, row: 1)])
        #expect(abs(corner.x - -12) < 1e-9 && abs(corner.y - 7.5) < 1e-9)
    }

    @Test(arguments: [179.0, -179.0])
    func gridAroundAntimeridian(longitude: Double) {
        let region = RegionMath.makeRegion(around: coord(-18.14, longitude), width: 24, aspect: 1.6, spacing: 1)
        let grid = RegionMath.makeGrid(for: region)
        #expect(grid.points.allSatisfy { $0.longitude >= -180 && $0.longitude < 180 })
        // East of 180° the longitudes are negative; west of it positive.
        let east = grid.points[grid.index(column: grid.columns - 1, row: 5)]
        let west = grid.points[grid.index(column: 0, row: 5)]
        if longitude > 0 { #expect(east.longitude < 0) } else { #expect(west.longitude > 0) }
        // Neighbouring points stay one spacing apart in map space across the seam.
        for column in 1..<grid.columns {
            let a = region.mapPoint(grid.points[grid.index(column: column - 1, row: 5)])
            let b = region.mapPoint(grid.points[grid.index(column: column, row: 5)])
            #expect(abs(b.x - a.x - 1) < 1e-9)
        }
    }

    @Test func hysteresis() {
        let region = RegionMath.makeRegion(around: coord(0, 0), width: 24, aspect: 1.6, spacing: 1)
        // Moving east by a fraction of W in map space: at the equator 1 map degree = 1 degree of longitude.
        #expect(!RegionMath.needsNewRegion(current: region, location: region.coordinate(map: SIMD2(0.2 * 24, 0))))
        #expect(RegionMath.needsNewRegion(current: region, location: region.coordinate(map: SIMD2(0.3 * 24, 0))))
        #expect(RegionMath.needsNewRegion(current: region, location: region.coordinate(map: SIMD2(0, 0.3 * region.height))))
    }

    @Test(arguments: [(12.97, 77.59), (38.72, -9.14), (0.0, -150.0), (69.65, 18.96), (-18.14, 178.44)])
    func mapPointRoundTrip(lat: Double, lon: Double) {
        let region = RegionMath.makeRegion(around: coord(lat, lon), width: 24, aspect: 1.6, spacing: 1)
        for p in [SIMD2(-13.0, 8.5), SIMD2(0.0, 0.0), SIMD2(11.3, -6.2)] {
            let back = region.mapPoint(region.coordinate(map: p))
            #expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
        }
    }

    @Test func uvCornersAndContains() {
        let region = RegionMath.makeRegion(around: coord(38.72, -9.14), width: 24, aspect: 1.6, spacing: 1)
        let northWest = region.coordinate(map: SIMD2(-12, region.height / 2))
        let uv = region.uv(northWest)
        #expect(abs(uv.x) < 1e-9 && abs(uv.y) < 1e-9)
        #expect(region.contains(region.center, margin: 0))
        #expect(!region.contains(region.coordinate(map: SIMD2(13, 0)), margin: 0))
        #expect(region.contains(region.coordinate(map: SIMD2(13, 0)), margin: 0.1))
    }

    @Test func wrap180Range() {
        #expect(RegionMath.wrap180(180) == -180)
        #expect(RegionMath.wrap180(-180) == -180)
        #expect(RegionMath.wrap180(190) == -170)
        #expect(RegionMath.wrap180(-190) == 170)
        #expect(RegionMath.wrap180(540) == -180)
    }
}
