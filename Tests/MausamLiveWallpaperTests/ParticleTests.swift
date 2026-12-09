import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

@Suite struct ParticleMathTests {
    @Test(arguments: [(QualityLevel.low, 2_400), (.balanced, 6_000), (.high, 12_000)])
    func countsByQuality(quality: QualityLevel, expected: Int) {
        #expect(ParticleMath.particleCount(for: quality) == expected)
    }

    @Test func velocityScaleCrossesRegionInThirtySeconds() {
        // docs/rendering.md: visualTimeScale ≈ 8,900 at W = 24; a 10 m/s wind crosses the width in 30 s.
        #expect(abs(ParticleMath.visualTimeScale(regionWidth: 24) - 8_905.6) < 0.1)
        let scale = ParticleMath.velocityScale(regionWidth: 24, regionHeight: 15)
        #expect(abs(scale.x * 10 * 30 - 1) < 1e-5)
        #expect(scale.y < 0)  // v north moves towards smaller UV y
        #expect(abs(scale.y - (-24.0 / (300 * 15))) < 1e-6)
    }

    @Test func frameTimeIsClamped() {
        #expect(ParticleMath.clampedFrameTime(-1) == 0)
        #expect(ParticleMath.clampedFrameTime(0.033) == Float(0.033))
        #expect(ParticleMath.clampedFrameTime(5) == 0.1)
    }

    @Test func initialStateIsStaggeredAndInside() {
        let particles = ParticleMath.initialParticles(count: 5_000, base: 42)
        #expect(particles.count == 5_000)
        for p in particles {
            #expect(p.position.x >= 0 && p.position.x <= 1 && p.position.y >= 0 && p.position.y <= 1)
            #expect(p.previous == p.position)
            #expect(p.lifetime >= 4 && p.lifetime <= 10)
            #expect(p.age >= 0 && p.age < p.lifetime)
        }
        // Ages are spread, not all zero: roughly half the particles are past half their life.
        let pastHalf = particles.filter { $0.age > $0.lifetime / 2 }.count
        #expect(pastHalf > 2_000 && pastHalf < 3_000)
        #expect(ParticleMath.initialParticles(count: 10, base: 42).map(\.seed) == particles.prefix(10).map(\.seed))
    }
}

/// Runs the real shaders from Resources/Shaders on the GPU.
@Suite struct AdvectionKernelTests {
    struct GPU {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let library: MTLLibrary

        init?() async throws {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
            let shaders = try #require(ResourceLocator.locate(override: nil, executableURL: nil)).appendingPathComponent("Shaders")
            let common = try String(contentsOf: shaders.appendingPathComponent("Common.h"), encoding: .utf8)
            var source = try String(contentsOf: shaders.appendingPathComponent("Particles.metal"), encoding: .utf8)
            source += """

                kernel void hashProbe(device uint *io [[buffer(0)]], uint i [[thread_position_in_grid]]) {
                    io[i] = pcgHash(io[i]);
                }

                """
            library = try await device.makeLibrary(
                source: ShaderSource.inliningCommon(source, fileName: "Particles.metal", common: common), options: nil)
            (self.device, self.queue) = (device, queue)
        }

        func run(_ name: String, buffers: [MTLBuffer], bytes: Data? = nil, textures: [MTLTexture] = [], count: Int) async throws {
            let pipeline = try await device.makeComputePipelineState(function: try #require(library.makeFunction(name: name)))
            let commands = try #require(queue.makeCommandBuffer())
            let encoder = try #require(commands.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            for (index, buffer) in buffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
            if let bytes {
                bytes.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: bytes.count, index: buffers.count) }
            }
            for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
            encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            encoder.endEncoding()
            commands.commit()
            await commands.completed()
        }

        /// A 5x5 wind texture with the same (u, v) everywhere.
        func uniformWind(_ wind: SIMD2<Float>) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: 5, height: 5, mipmapped: false)
            let texture = try #require(device.makeTexture(descriptor: descriptor))
            let values = [SIMD2<Float>](repeating: wind, count: 25)
            values.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, 5, 5), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 5 * 8)
            }
            return texture
        }
    }

    private func uniforms(dt: Float, count: Int) -> FrameUniforms {
        FrameUniforms(time: 0, dt: dt, fieldBlend: 0, sceneFade: 1,
                      velocityScale: ParticleMath.velocityScale(regionWidth: 2, regionHeight: 2),
                      regionSize: [2, 2], regionCenter: .zero, gridSize: [5, 5], gridSpacing: 1,
                      trailFade: 1, particleAlpha: 0, lineWidthPixels: 0, sunElevation: 0, sunAzimuth: 0,
                      cloudOpacity: 0, coastlineOpacity: 0, particleCount: UInt32(count), frameIndex: 0)
    }

    @Test func swiftAndMetalHashAgree() async throws {
        guard let gpu = try await GPU() else { return }
        let inputs: [UInt32] = [0, 1, 42, 0x9E37_79B9, 123_456_789, .max]
        let buffer = try #require(inputs.withUnsafeBytes { gpu.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        try await gpu.run("hashProbe", buffers: [buffer], count: inputs.count)
        let out = Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt32.self), count: inputs.count))
        #expect(out == inputs.map(ParticleMath.pcgHash))
    }

    @Test func advectsWithTheWindAndRespawns() async throws {
        guard let gpu = try await GPU() else { return }
        let particles = [
            Particle(position: [0.5, 0.5], previous: [0.5, 0.5], age: 1, lifetime: 8, seed: 7),     // moves
            Particle(position: [0.999, 0.5], previous: [0.999, 0.5], age: 1, lifetime: 8, seed: 8), // leaves east edge
            Particle(position: [0.3, 0.3], previous: [0.3, 0.3], age: 7.99, lifetime: 8, seed: 9),  // too old
        ]
        let length = particles.count * MemoryLayout<Particle>.stride
        let input = try #require(particles.withUnsafeBytes { gpu.device.makeBuffer(bytes: $0.baseAddress!, length: length) })
        let output = try #require(gpu.device.makeBuffer(length: length))
        let wind = try gpu.uniformWind([10, 5])  // 10 m/s east, 5 m/s north
        var frame = uniforms(dt: 0.1, count: particles.count)
        try await gpu.run("advectParticles", buffers: [input, output], bytes: Data(bytes: &frame, count: MemoryLayout<FrameUniforms>.stride),
                          textures: [wind, wind], count: particles.count)
        let out = Array(UnsafeBufferPointer(start: output.contents().assumingMemoryBound(to: Particle.self), count: particles.count))

        let expected = SIMD2<Float>(0.5, 0.5) + SIMD2(10, 5) * frame.velocityScale * 0.1
        #expect(abs(out[0].position.x - expected.x) < 1e-4 && abs(out[0].position.y - expected.y) < 1e-4)
        #expect(out[0].position.x > 0.5 && out[0].position.y < 0.5)  // east and north
        #expect(out[0].previous == SIMD2(0.5, 0.5))
        #expect(abs(out[0].age - 1.1) < 1e-5)

        for respawned in out[1...] {
            #expect(respawned.age == 0)
            #expect(respawned.previous == respawned.position)  // no streak
            #expect(respawned.lifetime >= 4 && respawned.lifetime <= 10)
            #expect(respawned.position.x >= 0 && respawned.position.x <= 1)
        }
        #expect(out[1].seed == ParticleMath.pcgHash(8))
    }
}
