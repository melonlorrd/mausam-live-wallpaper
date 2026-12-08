import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

@Suite struct MapLookupTests {
    @Test func solarHourTwelveIsLocalNoon() {
        let day = ISO8601DateFormatter().date(from: "2025-06-21T00:00:00Z")!
        for (lat, lon) in [(12.97, 77.59), (38.72, -9.14), (-18.14, 178.44)] {
            let coordinate = Coordinate(latitude: lat, longitude: lon)
            let noon = SolarPosition.angles(at: DebugSettings.date(solarHour: 12, longitude: lon, day: day), coordinate: coordinate)
            let morning = SolarPosition.angles(at: DebugSettings.date(solarHour: 9, longitude: lon, day: day), coordinate: coordinate)
            #expect(noon.elevation > morning.elevation)
            // Within the equation of time (a few minutes), solar noon has the sun due north or south.
            let fromMeridian = min(abs(noon.azimuth - 180), abs(noon.azimuth), abs(noon.azimuth - 360))
            #expect(fromMeridian < 10)
        }
    }

    /// The composite's regionUVToLatLon must agree with Region.coordinate(map:) (the Swift model).
    @Test(arguments: [(12.97, 77.59), (69.65, 18.96), (-18.14, 178.44)])
    func shaderLookupMatchesRegionModel(lat: Double, lon: Double) async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return }
        let shaders = try #require(ResourceLocator.locate(override: nil, executableURL: nil)).appendingPathComponent("Shaders")
        let common = try String(contentsOf: shaders.appendingPathComponent("Common.h"), encoding: .utf8)
        let probe = """
        #include "Common.h"
        kernel void latLonProbe(device const float2 *uv [[buffer(0)]], device float2 *out [[buffer(1)]],
                                constant FrameUniforms &frame [[buffer(2)]], uint i [[thread_position_in_grid]]) {
            out[i] = regionUVToLatLon(uv[i], frame);
        }
        """
        let library = try await device.makeLibrary(source: ShaderSource.inliningCommon(probe, fileName: "Probe.metal", common: common), options: nil)
        let pipeline = try await device.makeComputePipelineState(function: try #require(library.makeFunction(name: "latLonProbe")))

        let region = RegionMath.makeRegion(around: Coordinate(latitude: lat, longitude: lon), width: 24, aspect: 1.6, spacing: 1)
        let uvs: [SIMD2<Float>] = [[0, 0], [1, 0], [0.5, 0.5], [0, 1], [1, 1], [0.9, 0.3]]
        var frame = FrameUniforms(time: 0, dt: 0, fieldBlend: 0, sceneFade: 1, velocityScale: .zero,
                                  regionSize: SIMD2(Float(region.width), Float(region.height)),
                                  regionCenter: SIMD2(Float(region.center.latitude), Float(region.center.longitude)),
                                  gridSize: .zero, gridSpacing: 1, trailFade: 1, particleAlpha: 0, lineWidthPixels: 0,
                                  sunElevation: 0, sunAzimuth: 0, cloudOpacity: 0, coastlineOpacity: 0, particleCount: 0, frameIndex: 0)
        let input = try #require(uvs.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        let output = try #require(device.makeBuffer(length: uvs.count * 8))
        let commands = try #require(queue.makeCommandBuffer())
        let encoder = try #require(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(input, offset: 0, index: 0)
        encoder.setBuffer(output, offset: 0, index: 1)
        encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 2)
        encoder.dispatchThreads(MTLSize(width: uvs.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        await commands.completed()
        let results = Array(UnsafeBufferPointer(start: output.contents().assumingMemoryBound(to: SIMD2<Float>.self), count: uvs.count))

        for (uv, shader) in zip(uvs, results) {
            let map = SIMD2((Double(uv.x) - 0.5) * region.width, (0.5 - Double(uv.y)) * region.height)
            let expected = region.coordinate(map: map)
            #expect(abs(Double(shader.x) - expected.latitude) < 1e-3)
            // The shader leaves longitude unwrapped (the sampler repeats); compare modulo 360.
            let difference = RegionMath.wrap180(Double(shader.y) - expected.longitude)
            #expect(abs(difference) < 1e-3)
        }
    }
}
