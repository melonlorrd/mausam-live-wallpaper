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
        func pass(_ pipeline: MTLRenderPipelineState, source: MTLTexture, target: MTLTexture, direction: SIMD2<Float>?) {
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = target
            descriptor.colorAttachments[0].loadAction = .dontCare
            descriptor.colorAttachments[0].storeAction = .store
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(source, index: 0)
            if var direction {
                encoder.setFragmentBytes(&direction, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        pass(downsamplePipeline, source: trail, target: targets.glowA, direction: nil)
        pass(blurPipeline, source: targets.glowA, target: targets.glowB, direction: SIMD2(1, 0))
        pass(blurPipeline, source: targets.glowB, target: targets.glowA, direction: SIMD2(0, 1))
    }

    /// Background, trails, glow, vignette, scene fade and dithering, into the current render pass.
    func encode(into encoder: MTLRenderCommandEncoder, frame: FrameUniforms, trail: MTLTexture, glow: MTLTexture) {
        guard let compositePipeline else { return }
        var frame = frame
        encoder.setRenderPipelineState(compositePipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(trail, index: 0)
        encoder.setFragmentTexture(glow, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
