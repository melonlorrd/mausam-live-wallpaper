import Metal

/// What every display, the renderer and the wallpaper mirror share: one device, one command queue
/// (so work from all displays runs in order), and the passes. Passes that need compiled shaders or
/// data are optional until they exist.
@MainActor
final class RenderContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let gradient: GradientPass
    let windDebug: WindDebugPass?
    let particles: ParticleSystem?

    init(device: MTLDevice, queue: MTLCommandQueue, gradient: GradientPass, windDebug: WindDebugPass?, particles: ParticleSystem?) {
        self.device = device
        self.queue = queue
        self.gradient = gradient
        self.windDebug = windDebug
        self.particles = particles
    }

    /// The scene for one frame: background (or the `--dev` wind view), then particles.
    /// `includeDebug: false` for wallpaper stills, which must never show the developer view.
    func encodeScene(into encoder: MTLRenderCommandEncoder, frameIndex: UInt32, includeDebug: Bool = true) {
        if !includeDebug || windDebug?.encode(into: encoder, frameIndex: frameIndex) != true {
            gradient.encode(into: encoder)
        }
        particles?.encodePoints(into: encoder)
    }
}
