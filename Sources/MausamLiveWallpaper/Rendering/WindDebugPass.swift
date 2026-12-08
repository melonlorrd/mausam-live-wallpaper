import Metal

/// `--dev` view of the bound wind textures (task 2.2): replaces the scene while enabled.
@MainActor
final class WindDebugPass {
    private let device: MTLDevice
    private let pixelFormat: MTLPixelFormat
    private let field: SyntheticFieldSource
    private(set) var pipeline: MTLRenderPipelineState?
    var isEnabled = false

    init(device: MTLDevice, pixelFormat: MTLPixelFormat, field: SyntheticFieldSource) {
        self.device = device
        self.pixelFormat = pixelFormat
        self.field = field
    }

    func rebuild(from library: ShaderLibrary) throws {
        guard let vertex = library.makeFunction("fullScreenVertex"),
              let fragment = library.makeFunction("windDebugFragment") else {
            throw ShaderLibrary.CompileError(file: "Debug.metal", message: "fullScreenVertex or windDebugFragment missing")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Returns false when it drew nothing, so the caller draws the normal scene.
    func encode(into encoder: MTLRenderCommandEncoder, frameIndex: UInt32) -> Bool {
        guard isEnabled, let pipeline, let wind0 = field.textures.wind0, let wind1 = field.textures.wind1 else { return false }
        var uniforms = field.frameUniforms(time: AppClock.now, frameIndex: frameIndex)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(wind0, index: 0)
        encoder.setFragmentTexture(wind1, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return true
    }
}
