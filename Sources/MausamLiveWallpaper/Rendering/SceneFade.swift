/// A linear fade of `sceneFade` from one value to another (docs/rendering.md, Constants: 3 s fade-in on
/// launch; 1.5 s out and 1.5 s in on a region change). Pure, evaluated from the clock each frame.
struct SceneFade: Equatable, Sendable {
    static let launchSeconds = 3.0
    static let regionChangeSeconds = 1.5

    var from: Float
    var to: Float
    var start: Double
    var duration: Double

    /// Fully visible, no fade in progress.
    static let visible = SceneFade(from: 1, to: 1, start: 0, duration: 0)

    func value(at time: Double) -> Float {
        guard duration > 0 else { return to }
        let t = Float(min(max((time - start) / duration, 0), 1))
        return from + (to - from) * t
    }

    func isFinished(at time: Double) -> Bool { time >= start + duration }

    /// A fade from wherever this one is at `time` towards `target`, so an interrupted fade never jumps.
    func retargeted(to target: Float, at time: Double, duration: Double) -> SceneFade {
        SceneFade(from: value(at: time), to: target, start: time, duration: duration)
    }
}
