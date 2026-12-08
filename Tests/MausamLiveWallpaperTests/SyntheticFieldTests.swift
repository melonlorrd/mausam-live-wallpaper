import Foundation
import Testing
@testable import MausamLiveWallpaper

@Suite struct SyntheticFieldTests {
    let grid = SyntheticField.Grid(width: 24, spacing: 1, aspect: 16.0 / 10.0)

    @Test func gridMatchesSpecDefault() {
        // docs/location-and-regions.md: W = 24, H = 15 at 16:10, 27 x 18 points.
        #expect(grid.height == 15)
        #expect(grid.columns == 27)
        #expect(grid.rows == 18)
        #expect(SyntheticField.Grid(width: 24, spacing: 1, aspect: 10).height == 4)  // minimum 4 s
    }

    @Test func gridPointsRunNorthToSouthAndWestToEast() {
        // One margin cell: point (1, 1) is the region's north-west corner.
        #expect(grid.mapPoint(column: 1, row: 1) == SIMD2(-12, 7.5))
        #expect(grid.mapPoint(column: 0, row: 0) == SIMD2(-13, 8.5))
        #expect(grid.mapPoint(column: 25, row: 16) == SIMD2(12, -7.5))
    }

    @Test func rankineProfile() {
        #expect(SyntheticField.rankineSpeed(distance: 1, coreRadius: 2, maxSpeed: 6) == 3)   // linear inside
        #expect(SyntheticField.rankineSpeed(distance: 2, coreRadius: 2, maxSpeed: 6) == 6)   // peak at the core edge
        #expect(SyntheticField.rankineSpeed(distance: 4, coreRadius: 2, maxSpeed: 6) == 3)   // 1/r outside
    }

    @Test func farFieldIsTheWesterly() {
        // Far from every vortex, wind blows towards the east: u > 0, v ~ 0 (rule 9: from 270°).
        let wind = SyntheticField.wind(at: SIMD2(1e6, 1e6), time: 0, grid: grid, mood: .monsoon)
        #expect(abs(wind.x - SyntheticField.westerly) < 0.01)
        #expect(abs(wind.y) < 0.01)
    }

    @Test func vortexTurnsAnticlockwise() {
        // Just east of the first vortex centre, anticlockwise rotation adds a northward (+v) component.
        let vortex = SyntheticField.vortices[0]
        let size = SIMD2(grid.width, grid.height)
        let centre = vortex.anchor * size + vortex.orbitRadius * grid.width * SIMD2(cos(vortex.phase), sin(vortex.phase))
        let east = SyntheticField.wind(at: centre + SIMD2(0.5, 0), time: 0, grid: grid, mood: .monsoon)
        let west = SyntheticField.wind(at: centre - SIMD2(0.5, 0), time: 0, grid: grid, mood: .monsoon)
        #expect(east.y > 0)
        #expect(west.y < 0)
    }

    @Test func moodScalesWind() {
        let point = SIMD2(1.0, 2.0)
        let base = SyntheticField.wind(at: point, time: 30, grid: grid, mood: .monsoon)
        let calm = SyntheticField.wind(at: point, time: 30, grid: grid, mood: .calm)
        let windy = SyntheticField.wind(at: point, time: 30, grid: grid, mood: .windy)
        #expect(abs(calm.x - base.x * 0.4) < 1e-4 && abs(calm.y - base.y * 0.4) < 1e-4)
        #expect(abs(windy.x - base.x * 2) < 1e-4 && abs(windy.y - base.y * 2) < 1e-4)
    }

    @Test func cloudMoods() {
        #expect(SyntheticField.Mood.calm.cloud == SIMD4(0.1, 0.1, 0.1, 0))
        #expect(SyntheticField.Mood.clearNight.cloud == SIMD4(0.1, 0.1, 0.1, 0))
        #expect(SyntheticField.Mood.monsoon.cloud == SIMD4(0.9, 0.7, 0.5, 0))
        #expect(SyntheticField.Mood.windy.cloud == SIMD4(0.4, 0.4, 0.4, 0))
    }

    @Test func gridArraysHaveTextureLayout() {
        let wind = SyntheticField.windGrid(grid, time: 0, mood: .calm)
        #expect(wind.count == grid.columns * grid.rows * 2)
        // Element (row 3, column 5) is the wind at that grid point.
        let expected = SyntheticField.wind(at: grid.mapPoint(column: 5, row: 3), time: 0, grid: grid, mood: .calm)
        let index = (3 * grid.columns + 5) * 2
        #expect(wind[index] == expected.x && wind[index + 1] == expected.y)
        #expect(SyntheticField.cloudGrid(grid, mood: .windy).count == grid.columns * grid.rows * 4)
    }

    @Test func hourTimeline() {
        let hour = SyntheticField.hour(at: 150)
        #expect(hour.start == 120)
        #expect(abs(hour.blend - 0.5) < 1e-6)
        #expect(SyntheticField.hour(at: 0).blend == 0)
    }

    @Test func driftIsSlow() {
        // One synthetic hour later the field changes, but only a little anywhere on the grid.
        let a = SyntheticField.windGrid(grid, time: 0, mood: .monsoon)
        let b = SyntheticField.windGrid(grid, time: SyntheticField.step, mood: .monsoon)
        let largest = zip(a, b).map { abs($0 - $1) }.max() ?? 0
        #expect(largest > 0)
        #expect(largest < 2)  // m/s
    }
}
