import CoreGraphics
import Metal

/// What every display, the renderer and the wallpaper mirror share: one device, one command queue
/// (so work from all displays runs in order), the field, and the passes. Passes that need compiled
/// shaders or data are optional until they exist.
@MainActor
final class RenderContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let field: SyntheticFieldSource
    let gradient: GradientPass
    let trails: TrailPass
    let windDebug: WindDebugPass?
    let particles: ParticleSystem?
    /// The newest trail texture of a display, for wallpaper stills; set by the display manager.
    var latestTrail: (CGDirectDisplayID) -> MTLTexture? = { _ in nil }

    init(device: MTLDevice, queue: MTLCommandQueue, field: SyntheticFieldSource, gradient: GradientPass,
         trails: TrailPass, windDebug: WindDebugPass?, particles: ParticleSystem?) {
        self.device = device
        self.queue = queue
        self.field = field
        self.gradient = gradient
        self.trails = trails
        self.windDebug = windDebug
        self.particles = particles
    }

    /// Background (or the `--dev` wind view), then the trails. `includeDebug: false` for wallpaper
    /// stills, which must never show the developer view.
    func encodeScene(into encoder: MTLRenderCommandEncoder, trail: MTLTexture?, frameIndex: UInt32, includeDebug: Bool = true) {
        if !includeDebug || windDebug?.encode(into: encoder, frameIndex: frameIndex) != true {
            gradient.encode(into: encoder)
        }
        if let trail { trails.encodeOverlay(trail, into: encoder) }
    }

    /// Per-display uniforms for a drawable and trail texture of the given pixel sizes.
    func displayUniforms(drawable: CGSize, trail: CGSize) -> DisplayUniforms {
        let grid = field.grid
        let aspect = drawable.height > 0 ? Double(drawable.width / drawable.height) : 1
        return DisplayUniforms(
            regionUVScale: ParticleMath.regionUVScale(displayAspect: aspect, regionAspect: grid.width / grid.height),
            drawableSize: SIMD2(Float(drawable.width), Float(drawable.height)),
            trailSize: SIMD2(Float(trail.width), Float(trail.height)))
    }
}
