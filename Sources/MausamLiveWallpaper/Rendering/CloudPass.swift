import Metal

/// Cloud pass (docs/rendering.md, 3. Cloud pass) into each display's half-resolution cloud texture.
@MainActor
final class CloudPass {
    private let device: MTLDevice
    private var pipeline: MTLRenderPipelineState?

    init(device: MTLDevice) {
        self.device = device
    }

    var isReady: Bool { pipeline != nil }

    func rebuild(from library: ShaderLibrary) throws {
        pipeline = try RenderPipelines.make(device, library, "fullScreenVertex", "cloudFragment",
                                            format: DisplayTargets.cloudFormat, blend: .none)
    }

    func encode(_ targets: DisplayTargets, into commandBuffer: MTLCommandBuffer, frame: FrameUniforms,
                display: DisplayUniforms, field: FieldTextures) {
        guard let pipeline, let wind0 = field.wind0, let wind1 = field.wind1, let cloud0 = field.cloud0, let cloud1 = field.cloud1,
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: targets.cloudPass) else { return }
        var frame = frame
        var display = display
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&display, length: MemoryLayout<DisplayUniforms>.stride, index: 1)
        encoder.setFragmentTexture(wind0, index: 0)
        encoder.setFragmentTexture(wind1, index: 1)
        encoder.setFragmentTexture(cloud0, index: 2)
        encoder.setFragmentTexture(cloud1, index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
