import Foundation
import os

/// Feeds `FieldTextures` from `SyntheticField`: hour `k` into `wind0/cloud0`, hour `k + 1` into
/// `wind1/cloud1`, advanced by a timer at each hour boundary (never from the render loop).
@MainActor
final class SyntheticFieldSource {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "field")
    let textures: FieldTextures
    private(set) var grid: SyntheticField.Grid
    private(set) var mood: SyntheticField.Mood = SyntheticField.defaultMood
    private var uploadedHour: TimeInterval = -1
    private var timer: Task<Void, Never>?

    init(textures: FieldTextures, grid: SyntheticField.Grid) {
        self.textures = textures
        self.grid = grid
    }

    func start() {
        refresh(force: true)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                let wait = SyntheticField.step - SyntheticField.hour(at: AppClock.now).blend.asInterval * SyntheticField.step
                try? await Task.sleep(for: .seconds(max(wait, 0.05)))
                self?.refresh(force: false)
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func setGrid(_ newGrid: SyntheticField.Grid) {
        guard newGrid != grid else { return }
        grid = newGrid
        refresh(force: true)
    }

    func setMood(_ newMood: SyntheticField.Mood) {
        guard newMood != mood else { return }
        mood = newMood
        refresh(force: true)
    }

    private func refresh(force: Bool) {
        let hour = SyntheticField.hour(at: AppClock.now).start
        guard force || hour != uploadedHour else { return }
        uploadedHour = hour
        let cloud = SyntheticField.cloudGrid(grid, mood: mood)
        textures.upload(
            columns: grid.columns, rows: grid.rows,
            wind0: SyntheticField.windGrid(grid, time: hour, mood: mood),
            wind1: SyntheticField.windGrid(grid, time: hour + SyntheticField.step, mood: mood),
            cloud0: cloud, cloud1: cloud)
        logger.debug("Synthetic field hour \(hour) uploaded (\(self.mood.rawValue, privacy: .public))")
    }

    /// No sun position before SolarPosition (task 3.2): the Night palette column (below -12 degrees).
    static let nightElevation: Float = -90

    /// Sun elevation passed to shaders; the Debug Panel overrides it (task 2.6).
    var sunElevation: Float = SyntheticFieldSource.nightElevation
    var sunAzimuth: Float = 0

    /// Coastline opacity fades between 0 and 1 over `fadeSeconds` when `showCoastlines` changes (rule 12).
    static let fadeSeconds = 1.5
    private var coastlineFrom: Float = 1
    private var coastlineTo: Float = 1
    private var coastlineChange: Double = -.infinity

    func setCoastlinesVisible(_ visible: Bool, at time: Double) {
        let target: Float = visible ? 1 : 0
        guard target != coastlineTo else { return }
        coastlineFrom = coastlineOpacity(at: time)
        coastlineTo = target
        coastlineChange = time
    }

    /// At launch: the configured state without a fade.
    func setCoastlinesVisibleImmediately(_ visible: Bool) {
        (coastlineFrom, coastlineTo) = visible ? (1, 1) : (0, 0)
        coastlineChange = -.infinity
    }

    func coastlineOpacity(at time: Double) -> Float {
        let t = Float(min(max((time - coastlineChange) / Self.fadeSeconds, 0), 1))
        return coastlineFrom + (coastlineTo - coastlineFrom) * t
    }
    /// Centre of the current region (lat0, lon0); zero until a location is resolved.
    var regionCenter: SIMD2<Float> = .zero

    /// Uniforms for the moment `time`; cheap and allocation-free, safe to call every frame.
    /// Particle and lighting fields are filled by later passes.
    func frameUniforms(time: Double, frameIndex: UInt32) -> FrameUniforms {
        let hour = SyntheticField.hour(at: time)
        // The uploaded pair may lag the clock by a moment at a boundary; hold the end of it.
        let blend: Float = hour.start == uploadedHour ? hour.blend : 1
        return FrameUniforms(
            time: Float(time), dt: 0, fieldBlend: blend, sceneFade: 1,
            velocityScale: ParticleMath.velocityScale(regionWidth: grid.width, regionHeight: grid.height),
            regionSize: SIMD2(Float(grid.width), Float(grid.height)),
            regionCenter: regionCenter,
            gridSize: SIMD2(Float(grid.columns), Float(grid.rows)),
            gridSpacing: Float(grid.spacing),
            trailFade: 1, particleAlpha: 0, lineWidthPixels: 0,
            sunElevation: sunElevation, sunAzimuth: sunAzimuth, cloudOpacity: 0,
            coastlineOpacity: coastlineOpacity(at: time),
            particleCount: 0, frameIndex: frameIndex)
    }
}

private extension Float {
    var asInterval: TimeInterval { TimeInterval(self) }
}
