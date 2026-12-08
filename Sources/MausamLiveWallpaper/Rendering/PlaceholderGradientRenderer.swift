import MetalKit
import QuartzCore
import os

/// Pipeline for the Milestone 1 placeholder gradient (`Resources/Shaders/Gradient.metal`), shared by
/// every display. Replaced by the composite pass in task 2.5.
@MainActor
final class GradientPass {
    private let device: MTLDevice
    private let pixelFormat: MTLPixelFormat
    /// Nil until shaders are compiled; views clear to the background colour meanwhile.
    private(set) var pipeline: MTLRenderPipelineState?

    init(device: MTLDevice, pixelFormat: MTLPixelFormat) {
        self.device = device
        self.pixelFormat = pixelFormat
    }

    /// On failure the previous pipeline stays in use.
    func rebuild(from library: ShaderLibrary) throws {
        guard let vertex = library.makeFunction("gradientVertex"),
              let fragment = library.makeFunction("gradientFragment") else {
            throw ShaderLibrary.CompileError(file: "Gradient.metal", message: "gradientVertex or gradientFragment missing")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Draws the gradient for the current moment; does nothing until the pipeline exists.
    func encode(into encoder: MTLRenderCommandEncoder) {
        guard let pipeline else { return }
        var time = Float(AppClock.now)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&time, length: MemoryLayout<Float>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

/// Per-display delegate: steps the shared simulation if no other display has this frame, updates this
/// display's trails, then draws the scene (only the clear colour before shaders are ready).
@MainActor
final class PlaceholderGradientRenderer: NSObject, MTKViewDelegate {
    private let context: RenderContext
    private var targets: TrailTargets?
    private var lineWidthPixels: Float = 0
    /// Config default quality until ConfigStore (task 3.3).
    private let quality = QualityLevel.balanced

    /// Frames drawn so far; read by the `--dev` frame log to verify that pausing stops rendering.
    private(set) var frameCount = 0

    /// The trail texture shown by the latest frame.
    var latestTrail: MTLTexture? { targets?.previous }

    init(context: RenderContext) {
        self.context = context
        super.init()
    }

    /// The only place trail textures are (re)allocated.
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let trailScale = ParticleMath.trailScale(for: quality)
        let width = Int((size.width * trailScale).rounded())
        let height = Int((size.height * trailScale).rounded())
        if targets?.width != width || targets?.height != height {
            targets = TrailTargets(device: context.device, width: width, height: height)
        }
        let backingScale = view.bounds.width > 0 ? Double(size.width / view.bounds.width) : 1
        lineWidthPixels = ParticleMath.lineWidthPixels(backingScale: backingScale, trailScale: trailScale)
    }

    func draw(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = context.queue.makeCommandBuffer() else { return }
        var trail: MTLTexture?
        if let particles = context.particles, let targets, context.trails.isReady {
            particles.stepIfNeeded(in: buffer, now: AppClock.now, framesPerSecond: view.preferredFramesPerSecond)
            if targets.needsClear { context.trails.encodeClear(targets, into: buffer) }
            var frame = particles.uniforms
            frame.lineWidthPixels = lineWidthPixels
            let display = context.displayUniforms(
                drawable: view.drawableSize, trail: CGSize(width: targets.width, height: targets.height))
            context.trails.encode(targets, into: buffer, frame: frame, display: display,
                                  particles: particles, field: context.field.textures)
            trail = targets.next
        }
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            buffer.commit()  // keep the simulation step even if this display skips drawing
            return
        }
        context.encodeScene(into: encoder, trail: trail, frameIndex: UInt32(truncatingIfNeeded: frameCount))
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        if trail != nil { targets?.swap() }
        frameCount += 1
    }
}
