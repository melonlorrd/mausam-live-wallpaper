import Metal
import os

/// GPU-owned particles (rule 4): two private buffers advected A -> B by `advectParticles`, once per
/// frame however many displays draw (docs/rendering.md, Per-frame order). All displays share one
/// command queue, so a display drawing later in the frame sees the step already encoded.
@MainActor
final class ParticleSystem {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "particles")
    private let device: MTLDevice
    private let field: SyntheticFieldSource
    let count: Int
    private let buffers: [MTLBuffer]
    private var current = 0
    private var advectPipeline: MTLComputePipelineState?
    private var pointPipeline: MTLRenderPipelineState?
    private var lastStep: Double?
    private var frameIndex: UInt32 = 0
    /// Uniforms of the latest step, reused by every display's draw in the same frame.
    private(set) var uniforms: FrameUniforms

    init?(device: MTLDevice, queue: MTLCommandQueue, field: SyntheticFieldSource, quality: QualityLevel) {
        let count = ParticleMath.particleCount(for: quality)
        let length = count * MemoryLayout<Particle>.stride
        let initial = ParticleMath.initialParticles(count: count, base: UInt32(truncatingIfNeeded: Int(AppClock.start * 1000)))
        guard let a = device.makeBuffer(length: length, options: .storageModePrivate),
              let b = device.makeBuffer(length: length, options: .storageModePrivate),
              let staging = initial.withUnsafeBytes({ bytes in
                  bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: length, options: .storageModeShared) }
              }),
              let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder() else { return nil }
        // The only CPU-to-GPU particle transfer: the initial state, once.
        blit.copy(from: staging, sourceOffset: 0, to: a, destinationOffset: 0, size: length)
        blit.copy(from: staging, sourceOffset: 0, to: b, destinationOffset: 0, size: length)
        blit.endEncoding()
        commands.commit()

        self.device = device
        self.field = field
        self.count = count
        buffers = [a, b]
        uniforms = field.frameUniforms(time: AppClock.now, frameIndex: 0)
        uniforms.particleCount = UInt32(count)
        logger.info("\(count) particles")
    }

    func rebuild(from library: ShaderLibrary, pixelFormat: MTLPixelFormat) throws {
        guard let advect = library.makeFunction("advectParticles"),
              let vertex = library.makeFunction("particlePointVertex"),
              let fragment = library.makeFunction("particlePointFragment") else {
            throw ShaderLibrary.CompileError(file: "Particles.metal", message: "particle functions missing")
        }
        let compute = try device.makeComputePipelineState(function: advect)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        guard let attachment = descriptor.colorAttachments[0] else {
            throw ShaderLibrary.CompileError(file: "Particles.metal", message: "no colour attachment")
        }
        attachment.pixelFormat = pixelFormat
        // Additive, premultiplied.
        attachment.isBlendingEnabled = true
        attachment.rgbBlendOperation = .add
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .zero
        attachment.destinationAlphaBlendFactor = .one
        let points = try device.makeRenderPipelineState(descriptor: descriptor)
        (advectPipeline, pointPipeline) = (compute, points)
    }

    /// Steps the simulation unless another display already did in this frame. `framesPerSecond` is the
    /// caller's frame rate; calls closer together than half a frame belong to the same frame.
    func stepIfNeeded(in commandBuffer: MTLCommandBuffer, now: Double, framesPerSecond: Int) {
        if let lastStep, now - lastStep < 0.5 / Double(max(framesPerSecond, 1)) { return }
        guard let advectPipeline, let wind0 = field.textures.wind0, let wind1 = field.textures.wind1,
              let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        let dt = lastStep.map { ParticleMath.clampedFrameTime(now - $0) } ?? 0
        lastStep = now
        frameIndex &+= 1
        var frame = field.frameUniforms(time: now, frameIndex: frameIndex)
        frame.dt = dt
        frame.particleCount = UInt32(count)
        uniforms = frame

        encoder.setComputePipelineState(advectPipeline)
        encoder.setBuffer(buffers[current], offset: 0, index: 0)
        encoder.setBuffer(buffers[1 - current], offset: 0, index: 1)
        encoder.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 2)
        encoder.setTexture(wind0, index: 0)
        encoder.setTexture(wind1, index: 1)
        let width = min(256, advectPipeline.maxTotalThreadsPerThreadgroup)
        encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1))
        encoder.endEncoding()
        current = 1 - current
    }

    /// Draws the current particles as points (until the trail pass, task 2.4).
    func encodePoints(into encoder: MTLRenderCommandEncoder) {
        guard let pointPipeline else { return }
        var frame = uniforms
        encoder.setRenderPipelineState(pointPipeline)
        encoder.setVertexBuffer(buffers[current], offset: 0, index: 0)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
    }
}
