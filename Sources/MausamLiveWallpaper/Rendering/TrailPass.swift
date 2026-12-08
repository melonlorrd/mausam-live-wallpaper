import CoreGraphics
import Metal
import os

/// Per-display textures (docs/rendering.md, Objects): trail A/B at drawable x trailScale (`.rgba16Float`: the
/// per-frame fade needs the precision), glow A/B at drawable x 0.25 and clouds at x 0.5 in 4-byte formats
/// (rebuilt every frame, no feedback; task 6.2). Allocated only when the drawable size changes, never in a frame.
@MainActor
final class DisplayTargets {
    static let pixelFormat = MTLPixelFormat.rgba16Float
    /// Glow is RGB only.
    static let glowFormat = MTLPixelFormat.rg11b10Float
    /// Premultiplied linear RGBA stored sRGB-encoded, so dark cloud tones keep 8-bit precision.
    static let cloudFormat = MTLPixelFormat.rgba8Unorm_srgb
    static let glowScale = 0.25
    static let cloudScale = 0.25

    private(set) var previous: MTLTexture
    private(set) var next: MTLTexture
    let glowA: MTLTexture
    let glowB: MTLTexture
    let cloud: MTLTexture

    // Render-pass descriptors made once with the textures, so frames allocate no Objective-C objects
    // beyond the command buffer and encoders (rule 5). They swap together with the trail textures.
    private(set) var previousClearPass: MTLRenderPassDescriptor
    private(set) var nextClearPass: MTLRenderPassDescriptor
    private(set) var nextDrawPass: MTLRenderPassDescriptor
    private var previousDrawPass: MTLRenderPassDescriptor
    let glowAPass: MTLRenderPassDescriptor
    let glowBPass: MTLRenderPassDescriptor
    let cloudPass: MTLRenderPassDescriptor
    /// True until both trail textures have been cleared to zero (on creation and on region change).
    var needsClear = true

    init?(device: MTLDevice, drawableWidth: Int, drawableHeight: Int, trailScale: Double) {
        func make(_ scale: Double, _ format: MTLPixelFormat = Self.pixelFormat) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format,
                width: max(Int((Double(drawableWidth) * scale).rounded()), 1),
                height: max(Int((Double(drawableHeight) * scale).rounded()), 1),
                mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        guard let a = make(trailScale), let b = make(trailScale),
              let glowA = make(Self.glowScale, Self.glowFormat), let glowB = make(Self.glowScale, Self.glowFormat),
              let cloud = make(Self.cloudScale, Self.cloudFormat) else { return nil }
        (previous, next, self.glowA, self.glowB, self.cloud) = (a, b, glowA, glowB, cloud)
        // Clouds are drawn completely each frame; clearing keeps transparent where no layer covers.
        cloudPass = Self.pass(cloud, clear: true)
        (previousClearPass, nextClearPass) = (Self.pass(a, clear: true), Self.pass(b, clear: true))
        (previousDrawPass, nextDrawPass) = (Self.pass(a, clear: false), Self.pass(b, clear: false))
        (glowAPass, glowBPass) = (Self.pass(glowA, clear: false), Self.pass(glowB, clear: false))
    }

    /// `clear` zeroes the texture; otherwise every pixel is overwritten, so nothing is loaded.
    private static func pass(_ texture: MTLTexture, clear: Bool) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = clear ? .clear : .dontCare
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }

    var trailSize: CGSize { CGSize(width: next.width, height: next.height) }

    /// After a frame `previous` holds the newest trail.
    func swap() {
        (previous, next) = (next, previous)
        (previousClearPass, nextClearPass) = (nextClearPass, previousClearPass)
        (previousDrawPass, nextDrawPass) = (nextDrawPass, previousDrawPass)
    }
}

/// Shared pipelines of the trail pass (docs/rendering.md, 2. Trail pass).
@MainActor
final class TrailPass {
    private let device: MTLDevice
    private var fadePipeline: MTLRenderPipelineState?
    private var segmentPipeline: MTLRenderPipelineState?

    init(device: MTLDevice) {
        self.device = device
    }

    var isReady: Bool { fadePipeline != nil && segmentPipeline != nil }

    func rebuild(from library: ShaderLibrary) throws {
        let fade = try RenderPipelines.make(device, library, "fullScreenVertex", "trailFadeFragment",
                                            format: DisplayTargets.pixelFormat, blend: .none)
        let segment = try RenderPipelines.make(device, library, "trailSegmentVertex", "trailSegmentFragment",
                                               format: DisplayTargets.pixelFormat, blend: .additive)
        (fadePipeline, segmentPipeline) = (fade, segment)
    }

    /// Clears both trail textures (one pass each); used when they are new or the region changed.
    func encodeClear(_ targets: DisplayTargets, into commandBuffer: MTLCommandBuffer) {
        commandBuffer.makeRenderCommandEncoder(descriptor: targets.previousClearPass)?.endEncoding()
        commandBuffer.makeRenderCommandEncoder(descriptor: targets.nextClearPass)?.endEncoding()
        targets.needsClear = false
    }

    /// `previous x trailFade -> next`, then every particle's segment added into `next`.
    func encode(_ targets: DisplayTargets, into commandBuffer: MTLCommandBuffer, frame: FrameUniforms,
                display: DisplayUniforms, particles: ParticleSystem, field: FieldTextures) {
        guard let fadePipeline, let segmentPipeline, let wind0 = field.wind0, let wind1 = field.wind1 else { return }
        // Every pixel of `next` is written by the fade, so the pass loads nothing.
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: targets.nextDrawPass) else { return }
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
}

/// Builds render pipelines from the shader library.
enum RenderPipelines {
    enum Blend { case none, additive }

    @MainActor
    static func make(_ device: MTLDevice, _ library: ShaderLibrary, _ vertex: String, _ fragment: String,
                     format: MTLPixelFormat, blend: Blend) throws -> MTLRenderPipelineState {
        guard let vertexFunction = library.makeFunction(vertex), let fragmentFunction = library.makeFunction(fragment) else {
            throw ShaderLibrary.CompileError(file: "shaders", message: "\(vertex) or \(fragment) missing")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        guard let attachment = descriptor.colorAttachments[0] else {
            throw ShaderLibrary.CompileError(file: "shaders", message: "no colour attachment")
        }
        attachment.pixelFormat = format
        if blend == .additive {
            // Premultiplied colour added to what is there; alpha unchanged.
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .zero
            attachment.destinationAlphaBlendFactor = .one
        }
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }
}
