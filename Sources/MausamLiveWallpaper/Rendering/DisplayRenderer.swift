import MetalKit

/// Per-display `MTKView` delegate (docs/rendering.md, Per-frame order): steps the shared simulation if
/// no other display has this frame, updates this display's trails and glow, then composites into the
/// drawable. Before shaders are ready it shows only the clear colour.
@MainActor
final class DisplayRenderer: NSObject, MTKViewDelegate {
    private let context: RenderContext
    private var targets: DisplayTargets?
    private var lineWidthPixels: Float = 0

    /// Frames drawn so far; read by the `--dev` frame log to verify that pausing stops rendering.
    private(set) var frameCount = 0

    /// Newest trail and glow, for wallpaper stills.
    var latestTargets: (trail: MTLTexture, glow: MTLTexture, cloud: MTLTexture)? {
        targets.map { ($0.previous, $0.glowA, $0.cloud) }
    }

    /// Region change: start the next frame from empty trails.
    func clearTrails() { targets?.needsClear = true }

    init(context: RenderContext) {
        self.context = context
        super.init()
    }

    /// Quality change: textures sized for the new trail scale, starting empty.
    func reallocateTargets(for view: MTKView) {
        mtkView(view, drawableSizeWillChange: view.drawableSize)
        targets?.needsClear = true
    }

    /// The only place per-display textures are (re)allocated.
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let trailScale = ParticleMath.trailScale(for: context.quality)
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        let expected = CGSize(width: (Double(width) * trailScale).rounded(), height: (Double(height) * trailScale).rounded())
        if targets?.trailSize != expected {
            targets = DisplayTargets(device: context.device, drawableWidth: width, drawableHeight: height, trailScale: trailScale)
        }
        let backingScale = view.bounds.width > 0 ? Double(size.width / view.bounds.width) : 1
        lineWidthPixels = ParticleMath.lineWidthPixels(backingScale: backingScale, trailScale: trailScale)
    }

    func draw(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = context.queue.makeCommandBuffer() else { return }
        var frame: FrameUniforms?
        var trailUpdated = false
        let display = targets.map { context.displayUniforms(drawable: view.drawableSize, trail: $0.trailSize) }
        if let particles = context.particles, let targets, context.isReady, particles.isFrozen, !targets.needsClear {
            // Frozen: particles stand still, so adding their segments again would only brighten the
            // trails. Keep showing the last trail and glow unchanged.
            frame = particles.uniforms
        } else if let particles = context.particles, let targets, let display, context.isReady {
            particles.stepIfNeeded(in: buffer, now: AppClock.now, framesPerSecond: view.preferredFramesPerSecond)
            if targets.needsClear { context.trails.encodeClear(targets, into: buffer) }
            var uniforms = particles.uniforms
            uniforms.lineWidthPixels = lineWidthPixels
            context.trails.encode(targets, into: buffer, frame: uniforms, display: display,
                                  particles: particles, field: context.field.textures)
            context.composite.encodeGlow(from: targets.next, into: targets, commandBuffer: buffer)
            // Skipped while clouds are switched off and fully faded out.
            if uniforms.cloudOpacity > 0 {
                context.clouds.encode(targets, into: buffer, frame: uniforms, display: display, field: context.field.textures)
            }
            frame = uniforms
            trailUpdated = true
        }
        context.gpuTimer?.attach(to: buffer)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            buffer.commit()  // keep the simulation step even if this display skips drawing
            return
        }
        if let frame, let targets, let display {
            let trail = trailUpdated ? targets.next : targets.previous
            context.encodeScene(into: encoder, frame: frame, display: display, trail: trail, glow: targets.glowA,
                                 cloud: targets.cloud)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        if trailUpdated { targets?.swap() }
        frameCount += 1
    }
}
