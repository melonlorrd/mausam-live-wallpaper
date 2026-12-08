import Foundation

/// Pure particle rules from docs/rendering.md (Constants, Advection), shared by Swift and tests.
enum ParticleMath {
    static let metersPerDegree = 111_320.0
    static let referenceSpeed = 10.0     // m/s
    static let crossingSeconds = 30.0    // a referenceSpeed wind crosses the region width in this time
    static let lifetimeRange: ClosedRange<Float> = 4...10
    static let maxFrameTime: Float = 0.1 // seconds; a stall never makes particles jump
    static let trailHalfLife = 1.2       // seconds
    static let particleAlpha: Float = 0.30
    static let lineWidthPoints = 1.0
    static let startupFadeSeconds = 3.0

    static func particleCount(for quality: QualityLevel) -> Int {
        switch quality {
        case .low: 2_400
        case .balanced: 6_000
        case .high: 12_000
        }
    }

    /// `sceneFade` while the scene first appears: 0 to 1 linearly over `startupFadeSeconds`.
    static func startupFade(elapsed: Double) -> Float {
        Float(min(max(elapsed / startupFadeSeconds, 0), 1))
    }

    /// Trail textures are this fraction of the drawable size.
    static func trailScale(for quality: QualityLevel) -> Double {
        switch quality {
        case .low: 0.33
        case .balanced: 0.5
        case .high: 0.75
        }
    }

    /// Frame-rate independent: `pow(0.5, dt / trailHalfLife)`.
    static func trailFade(dt: Float) -> Float {
        Float(pow(0.5, Double(dt) / trailHalfLife))
    }

    /// Line width in trail pixels: lineWidthPoints x backing scale x trail scale.
    static func lineWidthPixels(backingScale: Double, trailScale: Double) -> Float {
        Float(lineWidthPoints * backingScale * trailScale)
    }

    /// Aspect-fill scale from display UV to region UV (docs/data-model.md, Display UV): the region
    /// fills the display and the excess is cropped around the centre.
    static func regionUVScale(displayAspect: Double, regionAspect: Double) -> SIMD2<Float> {
        displayAspect >= regionAspect
            ? SIMD2(1, Float(regionAspect / displayAspect))
            : SIMD2(Float(displayAspect / regionAspect), 1)
    }

    /// `visualTimeScale = W · m / (referenceSpeed · crossingSeconds)`.
    static func visualTimeScale(regionWidth: Double) -> Double {
        regionWidth * metersPerDegree / (referenceSpeed * crossingSeconds)
    }

    /// Region UV per second per m/s: `(1/(m·W), -1/(m·H)) · visualTimeScale`. Negative y because UV y
    /// grows southwards while v is northwards.
    static func velocityScale(regionWidth: Double, regionHeight: Double) -> SIMD2<Float> {
        let scale = visualTimeScale(regionWidth: regionWidth)
        return SIMD2(Float(scale / (metersPerDegree * regionWidth)), Float(-scale / (metersPerDegree * regionHeight)))
    }

    static func clampedFrameTime(_ dt: Double) -> Float {
        min(max(Float(dt), 0), maxFrameTime)
    }

    /// The standard 32-bit PCG hash, identical to `pcgHash` in Common.h.
    static func pcgHash(_ value: UInt32) -> UInt32 {
        let state = value &* 747_796_405 &+ 2_891_336_453
        let word = ((state >> ((state >> 28) &+ 4)) ^ state) &* 277_803_737
        return (word >> 22) ^ word
    }

    static func rand01(_ value: UInt32) -> Float {
        Float(Double(value) / 4_294_967_295.0)
    }

    /// Initial state: random positions, `previous = position`, random age in [0, lifetime) so respawns
    /// are staggered from the first frame. Deterministic for a given `base` seed.
    static func initialParticles(count: Int, base: UInt32) -> [Particle] {
        (0..<count).map { index in
            let seed = pcgHash(UInt32(truncatingIfNeeded: index) &+ base)
            let position = SIMD2(rand01(seed), rand01(pcgHash(seed ^ 0x9E37_79B9)))
            let lifetime = lifetimeRange.lowerBound
                + (lifetimeRange.upperBound - lifetimeRange.lowerBound) * rand01(pcgHash(seed &+ 1))
            // rand01 can return exactly 1, so keep age strictly below the lifetime.
            let age = min(rand01(pcgHash(seed &+ 2)) * lifetime, lifetime.nextDown)
            return Particle(position: position, previous: position, age: age, lifetime: lifetime, seed: seed)
        }
    }
}
