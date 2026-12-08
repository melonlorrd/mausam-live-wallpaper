import Metal

/// Glow (docs/rendering.md, 4. Glow pass) and the composite into the drawable (5. Composite).
@MainActor
final class CompositePass {
    private let device: MTLDevice
    private let drawableFormat: MTLPixelFormat
    private var blurPipeline: MTLRenderPipelineState?
    private var compositePipeline: MTLRenderPipelineState?

    init(device: MTLDevice, drawableFormat: MTLPixelFormat) {
        self.device = device
        self.drawableFormat = drawableFormat
    }

    var isReady: Bool { blurPipeline != nil && compositePipeline != nil }

    func rebuild(from library: ShaderLibrary) throws {
        let blur = try RenderPipelines.make(device, library, "fullScreenVertex", "glowBlurFragment",
                                            format: DisplayTargets.glowFormat, blend: .none)
        let composite = try RenderPipelines.make(device, library, "fullScreenVertex", "compositeFragment",
                                                 format: drawableFormat, blend: .none)
        (blurPipeline, compositePipeline) = (blur, composite)
    }

    /// Blur the trail horizontally into glowB (quarter size, downsampling as it reads), then vertically into
    /// glowA. Two passes; the separate downsample pass was folded in (task 6.2).
    func encodeGlow(from trail: MTLTexture, into targets: DisplayTargets, commandBuffer: MTLCommandBuffer) {
        guard let blurPipeline else { return }
        // One glow texel in UV; the same for both passes, whatever the source's resolution.
        let glowSize = SIMD2<Float>(Float(targets.glowA.width), Float(targets.glowA.height))
        func pass(source: MTLTexture, descriptor: MTLRenderPassDescriptor, direction: SIMD2<Float>) {
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
            encoder.setRenderPipelineState(blurPipeline)
            encoder.setFragmentTexture(source, index: 0)
            var texel = direction / glowSize
            encoder.setFragmentBytes(&texel, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        pass(source: trail, descriptor: targets.glowBPass, direction: SIMD2(1, 0))
        pass(source: targets.glowB, descriptor: targets.glowAPass, direction: SIMD2(0, 1))
    }

    /// Background, trails, glow, vignette, scene fade and dithering, into the current render pass.
    func encode(into encoder: MTLRenderCommandEncoder, frame: FrameUniforms, display: DisplayUniforms,
                trail: MTLTexture, glow: MTLTexture, cloud: MTLTexture, statics: StaticTextures) {
        guard let compositePipeline else { return }
        var frame = frame
        var display = display
        encoder.setRenderPipelineState(compositePipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&display, length: MemoryLayout<DisplayUniforms>.stride, index: 1)
        encoder.setFragmentTexture(trail, index: 0)
        encoder.setFragmentTexture(glow, index: 1)
        encoder.setFragmentTexture(statics.landSDF, index: 2)
        encoder.setFragmentTexture(statics.nightLights, index: 3)
        encoder.setFragmentTexture(cloud, index: 4)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
