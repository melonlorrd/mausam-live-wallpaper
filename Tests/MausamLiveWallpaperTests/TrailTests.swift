import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

@Suite struct TrailMathTests {
    @Test func trailFadeHalvesEveryHalfLife() {
        #expect(abs(ParticleMath.trailFade(dt: Float(ParticleMath.trailHalfLife)) - 0.5) < 1e-6)
        #expect(ParticleMath.trailFade(dt: 0) == 1)
        // Frame-rate independent: two 1/60 s frames fade like one 1/30 s frame.
        #expect(abs(pow(ParticleMath.trailFade(dt: 1.0 / 60), 2) - ParticleMath.trailFade(dt: 1.0 / 30)) < 1e-6)
    }

    @Test func lineWidthAndTrailScale() {
        #expect(ParticleMath.trailScale(for: .balanced) == 0.5)
        #expect(ParticleMath.lineWidthPixels(backingScale: 2, trailScale: 0.5) == 1.0)  // D32: 1.0 pt
        #expect(ParticleMath.lineWidthPixels(backingScale: 1, trailScale: 0.75) == 0.75)
    }

    @Test func aspectFillCropsTheLongerSide() {
        // Wider display than region: keep full width, crop top and bottom.
        #expect(ParticleMath.regionUVScale(displayAspect: 2, regionAspect: 1.6) == SIMD2(1, 0.8))
        // Taller display: keep full height, crop left and right.
        #expect(ParticleMath.regionUVScale(displayAspect: 1.2, regionAspect: 1.6) == SIMD2(0.75, 1))
        #expect(ParticleMath.regionUVScale(displayAspect: 1.6, regionAspect: 1.6) == SIMD2(1, 1))
    }
}

/// Palette interpolation as the shaders compute it (docs/visual-design.md, Palette).
@Suite struct PaletteShaderTests {
    private func srgbToLinear(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private func windLow(at elevations: [Float]) async throws -> [SIMD4<Float>]? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let shaders = try #require(ResourceLocator.locate(override: nil, executableURL: nil)).appendingPathComponent("Shaders")
        let common = try String(contentsOf: shaders.appendingPathComponent("Common.h"), encoding: .utf8)
        let probe = """
        #include "Common.h"
        kernel void paletteProbe(device const float *elevation [[buffer(0)]], device float4 *out [[buffer(1)]],
                                 uint i [[thread_position_in_grid]]) {
            out[i] = float4(paletteColour(windLowKeys, elevation[i]), 0.0);
        }
        """
        let library = try await device.makeLibrary(source: ShaderSource.inliningCommon(probe, fileName: "Probe.metal", common: common), options: nil)
        let pipeline = try await device.makeComputePipelineState(function: try #require(library.makeFunction(name: "paletteProbe")))
        let input = try #require(elevations.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        let output = try #require(device.makeBuffer(length: elevations.count * 16))
        let commands = try #require(queue.makeCommandBuffer())
        let encoder = try #require(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(input, offset: 0, index: 0)
        encoder.setBuffer(output, offset: 0, index: 1)
        encoder.dispatchThreads(MTLSize(width: elevations.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        await commands.completed()
        return Array(UnsafeBufferPointer(start: output.contents().assumingMemoryBound(to: SIMD4<Float>.self), count: elevations.count))
    }

    @Test func nightTwilightAndDayKeys() async throws {
        guard let colours = try await windLow(at: [-90, -12, -8, -4, 40]) else { return }
        // windLow: night #0E4A55, twilight #2A4560, day #4C6E85.
        let night = SIMD3<Float>(0x0E, 0x4A, 0x55) / 255
        let twilight = SIMD3<Float>(0x2A, 0x45, 0x60) / 255
        let day = SIMD3<Float>(0x4C, 0x6E, 0x85) / 255
        func linear(_ c: SIMD3<Float>) -> SIMD3<Float> { SIMD3(srgbToLinear(c.x), srgbToLinear(c.y), srgbToLinear(c.z)) }
        func close(_ a: SIMD4<Float>, _ b: SIMD3<Float>) -> Bool { max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z)) < 1e-3 }
        #expect(close(colours[0], linear(night)))       // below night: held
        #expect(close(colours[1], linear(night)))
        #expect(close(colours[2], (linear(night) + linear(twilight)) / 2))  // halfway, in linear RGB
        #expect(close(colours[3], linear(twilight)))
        #expect(close(colours[4], linear(day)))         // above day: held
    }
}
