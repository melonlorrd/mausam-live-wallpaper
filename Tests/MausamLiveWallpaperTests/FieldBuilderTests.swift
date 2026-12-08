import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

@MainActor @Suite struct FieldBuilderTests {
    /// A forecast on a small grid with hours at `start`, `start + 1 h`, `start + 2 h`; u = hour * 10 + point.
    private func forecast(start: Date) -> FieldForecast {
        let region = RegionMath.makeRegion(around: Coordinate(latitude: 40, longitude: 0), width: 8, aspect: 2, spacing: 1)
        let grid = RegionMath.makeGrid(for: region)
        let count = grid.points.count, hours = 3
        let all = (0..<(hours * count)).map { Float($0 / count * 10 + $0 % count) }
        return FieldForecast(grid: grid, times: (0..<hours).map { start.addingTimeInterval(Double($0) * 3600) },
                             windU: all, windV: all.map { -$0 }, cloudLow: all.map { $0 / 1000 }, cloudMid: all.map { $0 / 2000 },
                             cloudHigh: all.map { $0 / 4000 }, precipitation: all.map { $0 / 100 }, fetchedAt: start)
    }

    @Test func hourSliceIsInterleavedInGridOrder() {
        let f = forecast(start: Date(timeIntervalSince1970: 0))
        let count = f.grid.points.count
        let hour = FieldBuilder.hour(1, of: f)
        #expect(hour.wind.count == count * 2 && hour.cloud.count == count * 4)
        #expect(hour.wind[0] == 10 && hour.wind[1] == -10)        // hour 1, point 0
        #expect(hour.wind[2 * 5] == 15 && hour.wind[2 * 5 + 1] == -15)  // point 5
        #expect(hour.cloud[4 * 5 + 3] == f.precipitation[count + 5])
    }

    @Test func forecastDrivesBlendAndSize() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let synthetic = SyntheticField.Grid(width: 24, spacing: 1, aspect: 1.6)
        let source = FieldSource(textures: FieldTextures(device: device), grid: synthetic)
        // Now is 15 minutes into the first forecast hour.
        let f = forecast(start: Date().addingTimeInterval(-15 * 60))
        source.setForecast(f)
        let uniforms = source.frameUniforms(time: 0, frameIndex: 0)
        #expect(abs(uniforms.fieldBlend - 0.25) < 0.01)
        #expect(uniforms.regionSize == SIMD2(Float(f.grid.region.width), Float(f.grid.region.height)))
        #expect(uniforms.gridSize == SIMD2(Float(f.grid.columns), Float(f.grid.rows)))
        #expect(source.textures.columns == f.grid.columns)

        // A Debug Panel mood replaces the forecast with the synthetic field.
        source.setMoodOverride(true)
        #expect(source.frameUniforms(time: 0, frameIndex: 0).regionSize == SIMD2(24, 15))
        #expect(source.textures.columns == synthetic.columns)
        source.setMoodOverride(false)
        #expect(source.textures.columns == f.grid.columns)

        // The dev clock offset moves within the forecast: 30 more minutes gives blend 0.75.
        source.clockOffset = 30 * 60
        #expect(abs(source.frameUniforms(time: 0, frameIndex: 0).fieldBlend - 0.75) < 0.01)
        source.stop()
    }
}
