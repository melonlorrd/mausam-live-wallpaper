import CoreGraphics
import Metal

/// What every display, the renderer and the wallpaper mirror share: one device, one command queue
/// (so work from all displays runs in order), the field, and the passes.
@MainActor
final class RenderContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let field: SyntheticFieldSource
    /// From the config at launch.
    let quality: QualityLevel
    let trails: TrailPass
    let composite: CompositePass
    let statics: StaticTextures
    let windDebug: WindDebugPass?
    let particles: ParticleSystem?
    /// Set while the Debug Panel is open.
    var gpuTimer: GPUTimer?
    /// The newest trail and glow of a display, for wallpaper stills; set by the display manager.
    var latestTargets: (CGDirectDisplayID) -> (trail: MTLTexture, glow: MTLTexture)? = { _ in nil }

    init(device: MTLDevice, queue: MTLCommandQueue, field: SyntheticFieldSource, quality: QualityLevel, trails: TrailPass,
         composite: CompositePass, statics: StaticTextures, windDebug: WindDebugPass?, particles: ParticleSystem?) {
        self.device = device
        self.queue = queue
        self.field = field
        self.quality = quality
        self.trails = trails
        self.composite = composite
        self.statics = statics
        self.windDebug = windDebug
        self.particles = particles
    }

    /// All shared pipelines are compiled.
    var isReady: Bool { trails.isReady && composite.isReady && particles?.isReady == true }

    /// The composite, or the `--dev` wind view instead. `includeDebug: false` for wallpaper stills,
    /// which must never show the developer view.
    func encodeScene(into encoder: MTLRenderCommandEncoder, frame: FrameUniforms, display: DisplayUniforms,
                     trail: MTLTexture, glow: MTLTexture, includeDebug: Bool = true) {
        if includeDebug, windDebug?.encode(into: encoder, frameIndex: frame.frameIndex) == true { return }
        composite.encode(into: encoder, frame: frame, display: display, trail: trail, glow: glow, statics: statics)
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
