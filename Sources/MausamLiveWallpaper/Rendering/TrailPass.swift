import Metal
import os

/// Per-display trail textures A/B (`.rgba16Float`, drawable x trailScale), swapped every frame.
/// Allocated only when the drawable size changes, never inside a frame (docs/rendering.md, Resource lifetime).
@MainActor
final class TrailTargets {
    private(set) var previous: MTLTexture
    private(set) var next: MTLTexture
    /// True until both textures have been cleared to zero (on creation and on region change).
    var needsClear = true

    init?(device: MTLDevice, width: Int, height: Int) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: TrailPass.pixelFormat, width: max(width, 1), height: max(height, 1), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let a = device.makeTexture(descriptor: descriptor), let b = device.makeTexture(descriptor: descriptor) else { return nil }
        (previous, next) = (a, b)
    }

    var width: Int { next.width }
    var height: Int { next.height }

    func swap() { (previous, next) = (next, previous) }
}

/// Shared pipelines of the trail pass (docs/rendering.md, 2. Trail pass) and the temporary overlay that
/// adds trails onto the drawable until the composite pass (task 2.5).
@MainActor
final class TrailPass {
    static let pixelFormat = MTLPixelFormat.rgba16Float

    private let device: MTLDevice
    private var fadePipeline: MTLRenderPipelineState?
    private var segmentPipeline: MTLRenderPipelineState?
    private var overlayPipeline: MTLRenderPipelineState?

    init(device: MTLDevice) {
        self.device = device
    }

    var isReady: Bool { fadePipeline != nil && segmentPipeline != nil && overlayPipeline != nil }

    func rebuild(from library: ShaderLibrary, drawableFormat: MTLPixelFormat) throws {
        func function(_ name: String) throws -> MTLFunction {
            guard let function = library.makeFunction(name) else {
                throw ShaderLibrary.CompileError(file: "Trails.metal", message: "\(name) missing")
            }
            return function
        }
        func pipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat, additive: Bool) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = try function(vertex)
            descriptor.fragmentFunction = try function(fragment)
            guard let attachment = descriptor.colorAttachments[0] else {
                throw ShaderLibrary.CompileError(file: "Trails.metal", message: "no colour attachment")
            }
            attachment.pixelFormat = format
            if additive {
                // Premultiplied colour added to what is there; alpha unchanged.
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .zero
                attachment.destinationAlphaBlendFactor = .one
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        let fade = try pipeline("gradientVertex", "trailFadeFragment", format: Self.pixelFormat, additive: false)
        let segment = try pipeline("trailSegmentVertex", "trailSegmentFragment", format: Self.pixelFormat, additive: true)
        let overlay = try pipeline("gradientVertex", "trailOverlayFragment", format: drawableFormat, additive: true)
        (fadePipeline, segmentPipeline, overlayPipeline) = (fade, segment, overlay)
    }

    /// Clears both textures (one pass each); used when they are new or the region changed.
    func encodeClear(_ targets: TrailTargets, into commandBuffer: MTLCommandBuffer) {
        for texture in [targets.previous, targets.next] {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            commandBuffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        }
        targets.needsClear = false
    }

    /// `previous x trailFade -> next`, then every particle's segment added into `next`.
    func encode(_ targets: TrailTargets, into commandBuffer: MTLCommandBuffer, frame: FrameUniforms,
                display: DisplayUniforms, particles: ParticleSystem, field: FieldTextures) {
        guard let fadePipeline, let segmentPipeline, let wind0 = field.wind0, let wind1 = field.wind1 else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.next
        pass.colorAttachments[0].loadAction = .dontCare  // every pixel is written by the fade
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var frame = frame
        var display = display

        encoder.setRenderPipelineState(fadePipeline)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(targets.previous, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encoder.setRenderPipelineState(segmentPipeline)
        encoder.setVertexBuffer(particles.currentBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setVertexBytes(&display, length: MemoryLayout<DisplayUniforms>.stride, index: 2)
        encoder.setVertexTexture(wind0, index: 0)
        encoder.setVertexTexture(wind1, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: particles.count)
        encoder.endEncoding()
    }

    /// Adds a trail texture onto whatever the encoder has drawn (until the composite pass).
    func encodeOverlay(_ trail: MTLTexture, into encoder: MTLRenderCommandEncoder) {
        guard let overlayPipeline else { return }
        encoder.setRenderPipelineState(overlayPipeline)
        encoder.setFragmentTexture(trail, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
