/// Swift mirrors of the structs in `Resources/Shaders/Common.h` (docs/rendering.md, Shared structs).
/// Field order and types must match exactly; `ShaderTypesLayoutTests` checks sizes and offsets
/// against the Metal compiler. `SIMD2<Float>` has the size and alignment of Metal's `float2`.

struct Particle: Sendable {
    var position: SIMD2<Float>      // region UV
    var previous: SIMD2<Float>      // region UV, last frame
    var age: Float                  // seconds
    var lifetime: Float             // seconds
    var seed: UInt32
    var _pad: Float = 0
}

struct FrameUniforms: Sendable {
    var time: Float                 // seconds since app start
    var dt: Float                   // seconds
    var fieldBlend: Float           // FieldFrame.blend
    var sceneFade: Float            // 0...1, region-change and startup fade
    var velocityScale: SIMD2<Float> // (1/(m·W), -1/(m·H)) · visualTimeScale; m = metersPerDegree
    var regionSize: SIMD2<Float>    // (W, H) map degrees
    var regionCenter: SIMD2<Float>  // (lat0, lon0) degrees
    var gridSize: SIMD2<Float>      // (columns, rows)
    var gridSpacing: Float          // s
    var trailFade: Float            // per-frame multiplier
    var particleAlpha: Float
    var lineWidthPixels: Float      // in trail texture pixels
    var sunElevation: Float         // degrees
    var sunAzimuth: Float           // degrees
    var cloudOpacity: Float         // 0 when clouds are off
    var coastlineOpacity: Float     // 0 when coastlines are off
    var particleCount: UInt32
    var frameIndex: UInt32
}

struct DisplayUniforms: Sendable {
    var regionUVScale: SIMD2<Float> // aspect-fill scale, data-model.md
    var drawableSize: SIMD2<Float>  // pixels
    var trailSize: SIMD2<Float>     // pixels
}
