import Metal
import os

/// GPU-owned particles (rule 4): two private buffers advected A -> B by `advectParticles`, once per
/// frame however many displays draw (docs/rendering.md, Per-frame order). All displays share one
/// command queue, so a display drawing later in the frame sees the step already encoded.
@MainActor
final class ParticleSystem {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "particles")
    private let device: MTLDevice
    private let field: FieldSource
    private(set) var count: Int
    private var buffers: [MTLBuffer]
    private var current = 0
    /// The buffer holding the latest positions, read by the trail pass.
    var currentBuffer: MTLBuffer { buffers[current] }
    private var advectPipeline: MTLComputePipelineState?
    private var lastStep: Double?
    private let queue: MTLCommandQueue
    /// `sceneFade` over time: hidden until the shaders are ready, then the launch fade-in, then region changes.
    var fade = SceneFade(from: 0, to: 0, start: 0, duration: 0)
    private var hasStarted = false
    /// Debug Panel "Freeze simulation": steps with dt = 0, so particles and trails hold still.
    var isFrozen = false
    private var frameIndex: UInt32 = 0
    /// Uniforms of the latest step, reused by every display's draw in the same frame.
    private(set) var uniforms: FrameUniforms

    init?(device: MTLDevice, queue: MTLCommandQueue, field: FieldSource, quality: QualityLevel) {
        let count = ParticleMath.particleCount(for: quality)
        let length = count * MemoryLayout<Particle>.stride
        guard let a = device.makeBuffer(length: length, options: .storageModePrivate),
              let b = device.makeBuffer(length: length, options: .storageModePrivate) else { return nil }
        self.device = device
        self.queue = queue
        self.field = field
        self.count = count
        buffers = [a, b]
        uniforms = field.frameUniforms(time: AppClock.now, frameIndex: 0)
        uniforms.particleCount = UInt32(count)
        guard seed(base: UInt32(truncatingIfNeeded: Int(AppClock.start * 1000))) else { return nil }
        logger.info("\(count) particles")
    }

    /// Writes a fresh initial state into both buffers. The only CPU-to-GPU particle transfers are this
    /// initial state at launch and a re-seed on a region change (rule 4), never per frame.
    @discardableResult
    func seed(base: UInt32) -> Bool {
        let length = count * MemoryLayout<Particle>.stride
        let initial = ParticleMath.initialParticles(count: count, base: base)
        guard let staging = initial.withUnsafeBytes({ bytes in
                  bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: length, options: .storageModeShared) }
              }),
              let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder() else { return false }
        for buffer in buffers {
            blit.copy(from: staging, sourceOffset: 0, to: buffer, destinationOffset: 0, size: length)
        }
        blit.endEncoding()
        commands.commit()
        lastStep = nil  // the next step starts with dt = 0
        return true
    }

    /// Quality change (docs/performance.md): new buffers for the new count and a fresh seed. Called outside the
    /// render loop, behind a scene fade.
    @discardableResult
    func reallocate(for quality: QualityLevel) -> Bool {
        let newCount = ParticleMath.particleCount(for: quality)
        guard newCount != count else { return true }
        let length = newCount * MemoryLayout<Particle>.stride
        guard let a = device.makeBuffer(length: length, options: .storageModePrivate),
              let b = device.makeBuffer(length: length, options: .storageModePrivate) else { return false }
        buffers = [a, b]
        current = 0
        count = newCount
        uniforms.particleCount = UInt32(newCount)
        logger.info("\(newCount) particles")
        return seed(base: UInt32.random(in: 0...UInt32.max))
    }

    func rebuild(from library: ShaderLibrary) throws {
        guard let advect = library.makeFunction("advectParticles") else {
            throw ShaderLibrary.CompileError(file: "Particles.metal", message: "advectParticles missing")
        }
        advectPipeline = try device.makeComputePipelineState(function: advect)
        if !hasStarted {
            hasStarted = true
            fade = SceneFade(from: 0, to: 1, start: AppClock.now, duration: SceneFade.launchSeconds)
        }
    }

    var isReady: Bool { advectPipeline != nil }

    /// Steps the simulation unless another display already did in this frame. `framesPerSecond` is the
    /// caller's frame rate; calls closer together than half a frame belong to the same frame.
    func stepIfNeeded(in commandBuffer: MTLCommandBuffer, now: Double, framesPerSecond: Int) {
        if let lastStep, now - lastStep < 0.5 / Double(max(framesPerSecond, 1)) { return }
        guard let advectPipeline, let wind0 = field.textures.wind0, let wind1 = field.textures.wind1,
              let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        let dt = isFrozen ? 0 : lastStep.map { ParticleMath.clampedFrameTime(now - $0) } ?? 0
        lastStep = now
        frameIndex &+= 1
        var frame = field.frameUniforms(time: now, frameIndex: frameIndex)
        frame.dt = dt
        frame.particleCount = UInt32(count)
        frame.trailFade = ParticleMath.trailFade(dt: dt)
        frame.particleAlpha = ParticleMath.particleAlpha
        frame.sceneFade = fade.value(at: now)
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
}
