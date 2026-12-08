import Metal

/// Glow (docs/rendering.md, 4. Glow pass) and the composite into the drawable (5. Composite).
@MainActor
final class CompositePass {
    private let device: MTLDevice
    private let drawableFormat: MTLPixelFormat
    private var downsamplePipeline: MTLRenderPipelineState?
    private var blurPipeline: MTLRenderPipelineState?
    private var compositePipeline: MTLRenderPipelineState?

    init(device: MTLDevice, drawableFormat: MTLPixelFormat) {
        self.device = device
        self.drawableFormat = drawableFormat
    }

    var isReady: Bool { downsamplePipeline != nil && blurPipeline != nil && compositePipeline != nil }

    func rebuild(from library: ShaderLibrary) throws {
        let downsample = try RenderPipelines.make(device, library, "fullScreenVertex", "glowDownsampleFragment",
                                                  format: DisplayTargets.pixelFormat, blend: .none)
        let blur = try RenderPipelines.make(device, library, "fullScreenVertex", "glowBlurFragment",
                                            format: DisplayTargets.pixelFormat, blend: .none)
        let composite = try RenderPipelines.make(device, library, "fullScreenVertex", "compositeFragment",
                                                 format: drawableFormat, blend: .none)
        (downsamplePipeline, blurPipeline, compositePipeline) = (downsample, blur, composite)
    }

    /// trail -> glowA (quarter size), blur horizontally into glowB, vertically back into glowA.
    func encodeGlow(from trail: MTLTexture, into targets: DisplayTargets, commandBuffer: MTLCommandBuffer) {
        guard let downsamplePipeline, let blurPipeline else { return }
        func pass(_ pipeline: MTLRenderPipelineState, source: MTLTexture, descriptor: MTLRenderPassDescriptor,
                  direction: SIMD2<Float>?) {
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(source, index: 0)
            if var direction {
                encoder.setFragmentBytes(&direction, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        pass(downsamplePipeline, source: trail, descriptor: targets.glowAPass, direction: nil)
        pass(blurPipeline, source: targets.glowA, descriptor: targets.glowBPass, direction: SIMD2(1, 0))
        pass(blurPipeline, source: targets.glowB, descriptor: targets.glowAPass, direction: SIMD2(0, 1))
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
