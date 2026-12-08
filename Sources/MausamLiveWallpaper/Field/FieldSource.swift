import Foundation
import os

/// Feeds `FieldTextures` (task 4.5, FieldBuilder in docs/weather-data.md): the real forecast when there is one,
/// otherwise the synthetic field (also used for Debug Panel moods). Hour `index0` goes into `wind0/cloud0` and
/// `index1` into `wind1/cloud1`; a timer advances them at each hour boundary (never the render loop), and
/// `fieldBlend` is computed per frame from the wall clock.
@MainActor
final class FieldSource {
    private let logger = Logger(subsystem: AppInfo.loggerSubsystem, category: "field")
    let textures: FieldTextures
    private(set) var grid: SyntheticField.Grid
    private(set) var mood: SyntheticField.Mood = SyntheticField.defaultMood
    private var uploadedHour: TimeInterval = -1
    private var timer: Task<Void, Never>?

    // Real forecast state.
    private(set) var forecast: FieldForecast?
    /// Debug Panel mood: show the synthetic field even when a forecast exists.
    private(set) var moodOverride = false
    /// `--dev` only: shifts the wall clock used for forecast hours, to test hour boundaries.
    var clockOffset: TimeInterval = 0 { didSet { refreshForecast(force: true); scheduleBoundary() } }
    private var uploadedIndex = -1
    private var hour0: Double = 0       // Unix seconds of the uploaded pair
    private var hour1: Double = 0
    private var boundaryTimer: Task<Void, Never>?

    var showsForecast: Bool { forecast != nil && !moodOverride }
    func wallClock() -> Double { Date().timeIntervalSince1970 + clockOffset }

    /// Region size in use: the forecast's when shown, else the synthetic grid's.
    var activeSize: (width: Double, height: Double) {
        if showsForecast, let region = forecast?.grid.region { return (region.width, region.height) }
        return (grid.width, grid.height)
    }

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
        boundaryTimer?.cancel()
        boundaryTimer = nil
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

    /// Debug Panel: a synthetic mood (`override` true) or the live forecast.
    func setMoodOverride(_ override: Bool) {
        guard override != moodOverride else { return }
        moodOverride = override
        if showsForecast { refreshForecast(force: true) } else { refresh(force: true) }
    }

    /// A forecast for the current region, or nil to go back to the synthetic field.
    func setForecast(_ newForecast: FieldForecast?) {
        forecast = newForecast
        if showsForecast {
            refreshForecast(force: true)
            scheduleBoundary()
        } else {
            boundaryTimer?.cancel()
            refresh(force: true)
        }
    }

    private func refreshForecast(force: Bool) {
        guard showsForecast, let forecast,
              let frame = FieldTiming.frame(for: Date(timeIntervalSince1970: wallClock()), times: forecast.times) else { return }
        guard force || frame.index0 != uploadedIndex else { return }
        let first = FieldBuilder.hour(frame.index0, of: forecast)
        let second = FieldBuilder.hour(frame.index1, of: forecast)
        textures.upload(columns: forecast.grid.columns, rows: forecast.grid.rows,
                        wind0: first.wind, wind1: second.wind, cloud0: first.cloud, cloud1: second.cloud)
        uploadedIndex = frame.index0
        hour0 = forecast.times[frame.index0].timeIntervalSince1970
        hour1 = forecast.times[frame.index1].timeIntervalSince1970
        logger.info("Forecast hours \(frame.index0)-\(frame.index1) uploaded\(frame.isStale ? " (stale)" : "")")
        DevConsole.write("field: forecast hours \(frame.index0)-\(frame.index1) uploaded\(frame.isStale ? " (stale)" : "")")
    }

    /// Wakes at the next forecast hour to upload the next pair; once stale, checks every minute.
    private func scheduleBoundary() {
        boundaryTimer?.cancel()
        guard showsForecast else { return }
        boundaryTimer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wait = self.hour1 > self.hour0 ? self.hour1 - self.wallClock() : 60
                try? await Task.sleep(for: .seconds(max(wait, 0.05)))
                guard !Task.isCancelled else { return }
                self.refreshForecast(force: false)
            }
        }
    }

    private func refresh(force: Bool) {
        // The synthetic timeline never overwrites a shown forecast.
        guard !showsForecast else { return }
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
    var sunElevation: Float = FieldSource.nightElevation
    var sunAzimuth: Float = 0

    /// Coastlines and clouds fade over 1.5 s when `showCoastlines` or `showClouds` changes (rule 12).
    var coastlines = OpacityFade(visible: true)
    var clouds = OpacityFade(visible: true)
    /// Centre of the current region (lat0, lon0); zero until a location is resolved.
    var regionCenter: SIMD2<Float> = .zero

    /// Uniforms for the moment `time`; cheap and allocation-free, safe to call every frame.
    /// Particle and lighting fields are filled by later passes.
    func frameUniforms(time: Double, frameIndex: UInt32) -> FrameUniforms {
        let blend: Float
        let size: (width: Double, height: Double, columns: Int, rows: Int, spacing: Double)
        if showsForecast, let region = forecast?.grid.region, let columns = forecast?.grid.columns, let rows = forecast?.grid.rows {
            // Linear in time between the two uploaded hours; held at the end until the timer uploads the next pair.
            blend = hour1 > hour0 ? Float(min(max((wallClock() - hour0) / (hour1 - hour0), 0), 1)) : 0
            size = (region.width, region.height, columns, rows, region.spacing)
        } else {
            let hour = SyntheticField.hour(at: time)
            // The uploaded pair may lag the clock by a moment at a boundary; hold the end of it.
            blend = hour.start == uploadedHour ? hour.blend : 1
            size = (grid.width, grid.height, grid.columns, grid.rows, grid.spacing)
        }
        return FrameUniforms(
            time: Float(time), dt: 0, fieldBlend: blend, sceneFade: 1,
            velocityScale: ParticleMath.velocityScale(regionWidth: size.width, regionHeight: size.height),
            regionSize: SIMD2(Float(size.width), Float(size.height)),
            regionCenter: regionCenter,
            gridSize: SIMD2(Float(size.columns), Float(size.rows)),
            gridSpacing: Float(size.spacing),
            trailFade: 1, particleAlpha: 0, lineWidthPixels: 0,
            sunElevation: sunElevation, sunAzimuth: sunAzimuth, cloudOpacity: clouds.value(at: time),
            coastlineOpacity: coastlines.value(at: time),
            particleCount: 0, frameIndex: frameIndex)
    }
}

private extension Float {
    var asInterval: TimeInterval { TimeInterval(self) }
}

/// An opacity that fades between 0 and 1 over `seconds` when switched (rule 12). Evaluated from the clock.
struct OpacityFade: Equatable, Sendable {
    static let seconds = 1.5
    private var from: Float
    private var to: Float
    private var change: Double = -.infinity

    /// The configured state at launch, without a fade.
    init(visible: Bool) {
        from = visible ? 1 : 0
        to = from
    }

    mutating func set(visible: Bool, at time: Double) {
        let target: Float = visible ? 1 : 0
        guard target != to else { return }
        from = value(at: time)
        to = target
        change = time
    }

    func value(at time: Double) -> Float {
        let t = Float(min(max((time - change) / Self.seconds, 0), 1))
        return from + (to - from) * t
    }
}
