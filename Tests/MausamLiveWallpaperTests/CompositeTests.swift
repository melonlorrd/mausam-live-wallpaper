import Foundation
import Metal
import Testing
@testable import MausamLiveWallpaper

@Suite struct CompositeTests {
    @Test func launchFadeRisesOverThreeSeconds() {
        let fade = SceneFade(from: 0, to: 1, start: 10, duration: SceneFade.launchSeconds)
        #expect(fade.value(at: 9) == 0)
        #expect(fade.value(at: 11.5) == 0.5)
        #expect(fade.value(at: 20) == 1)
        #expect(!fade.isFinished(at: 12.9) && fade.isFinished(at: 13))
    }

    @Test func interruptedFadeContinuesFromWhereItIs() {
        // Halfway through fading in, a new region change fades out from 0.5, not from 1.
        let fadingIn = SceneFade(from: 0, to: 1, start: 0, duration: 1.5)
        let out = fadingIn.retargeted(to: 0, at: 0.75, duration: 0.75)
        #expect(out.value(at: 0.75) == 0.5)
        #expect(out.value(at: 1.5) == 0)
        #expect(SceneFade.visible.value(at: 123) == 1)
    }

    /// Renders `compositeFragment` with empty trails and glow (just the night background, vignette and
    /// dithering) into an 8-bit target and returns BGRA bytes, row 0 at the top.
    private func renderBackground(width: Int, height: Int) async throws -> [UInt8]? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let shaders = try #require(ResourceLocator.locate(override: nil, executableURL: nil)).appendingPathComponent("Shaders")
        let common = try String(contentsOf: shaders.appendingPathComponent("Common.h"), encoding: .utf8)
        let source = try String(contentsOf: shaders.appendingPathComponent("Composite.metal"), encoding: .utf8)
        let library = try await device.makeLibrary(
            source: ShaderSource.inliningCommon(source, fileName: "Composite.metal", common: common), options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullScreenVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "compositeFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)

        func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, usage: MTLTextureUsage) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            return try #require(device.makeTexture(descriptor: d))
        }
        let empty = try texture(.rgba16Float, 4, 4, usage: .shaderRead)
        let zeros = [UInt16](repeating: 0, count: 4 * 4 * 4)
        zeros.withUnsafeBytes { empty.replace(region: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 4 * 8) }
        let target = try texture(.bgra8Unorm, width, height, usage: .renderTarget)

        var frame = FrameUniforms(time: 0, dt: 0, fieldBlend: 0, sceneFade: 1, velocityScale: .zero, regionSize: [24, 16],
                                  regionCenter: .zero, gridSize: [27, 19], gridSpacing: 1, trailFade: 1, particleAlpha: 0,
                                  lineWidthPixels: 0, sunElevation: -90, sunAzimuth: 0, cloudOpacity: 0, coastlineOpacity: 0,
                                  particleCount: 0, frameIndex: 0)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let commands = try #require(queue.makeCommandBuffer())
        let encoder = try #require(commands.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        for index in 0...4 { encoder.setFragmentTexture(empty, index: index) }  // no trails, glow, land, lights or clouds
        var display = DisplayUniforms(regionUVScale: [1, 1], drawableSize: [Float(width), Float(height)], trailSize: [4, 4])
        encoder.setFragmentBytes(&display, length: MemoryLayout<DisplayUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        let readback = try #require(device.makeBuffer(length: width * height * 4, options: .storageModeShared))
        let blit = try #require(commands.makeBlitCommandEncoder())
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: readback, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
        blit.endEncoding()
        commands.commit()
        await commands.completed()
        return Array(UnsafeBufferPointer(start: readback.contents().assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }

    @Test func nightBackgroundIsDitheredWithoutBanding() async throws {
        let width = 1512, height = 982
        guard let pixels = try await renderBackground(width: width, height: height) else { return }
        func blue(_ x: Int, _ y: Int) -> Int { Int(pixels[(y * width + x) * 4]) }  // BGRA: blue first

        // Centre column ends match bgTop #05080F and bgBottom #0A1324 within the vignette and dither.
        let centre = width / 2
        #expect(abs(blue(centre, 0) - 0x0F) <= 2)
        #expect(abs(blue(centre, height - 1) - 0x24) <= 3)

        // Dithering: along a row the value varies by one step rather than being flat.
        let row = (0..<64).map { blue(centre - 32 + $0, height / 2) }
        #expect(Set(row).count >= 2)
        #expect((row.max() ?? 0) - (row.min() ?? 0) <= 2)

        // No bands: the average of each row (centre 256 px, away from the vignette's sides) changes
        // smoothly from top to bottom, never by more than a fraction of a step between neighbours.
        let averages = (0..<height).map { y in Double((centre - 128..<centre + 128).map { blue($0, y) }.reduce(0, +)) / 256 }
        let largestStep = zip(averages, averages.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(largestStep < 0.35)
    }
}
