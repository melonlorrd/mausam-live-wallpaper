import Foundation

/// Pure combination of all the reasons rendering may have to stop (docs/desktop-integration.md, Visibility)
/// and of the power inputs that set frame rate and quality (docs/performance.md, Adaptive behaviour).
struct VisibilityModel: Equatable {
    var userPaused = false
    var allWindowsOccluded = false
    var displayAsleep = false
    var screenLocked = false
    var systemSleep = false
    var thermalState: ProcessInfo.ThermalState = .nominal
    var onBattery = false
    var lowPowerMode = false
    /// From the config.
    var configuredQuality: QualityLevel = .balanced
    /// `"batterySaver": false` disables the battery and Low Power Mode rows.
    var batterySaver = true

    var thermalCritical: Bool { thermalState == .critical }

    /// Shown when several reasons hold at once: the most fundamental one first.
    private var activeReasons: [PauseReason] {
        var reasons: [PauseReason] = []
        if systemSleep { reasons.append(.systemSleep) }
        if displayAsleep { reasons.append(.displayAsleep) }
        if screenLocked { reasons.append(.screenLocked) }
        if thermalCritical { reasons.append(.thermalCritical) }
        if userPaused { reasons.append(.userPaused) }
        if allWindowsOccluded { reasons.append(.occluded) }
        return reasons
    }

    /// The table in docs/performance.md: the most restrictive applicable row wins.
    func renderState() -> RenderState {
        if let reason = activeReasons.first { return .paused(reason) }
        return running
    }

    /// The state when nothing pauses.
    var running: RenderState {
        if thermalState == .serious || (batterySaver && lowPowerMode) {
            return .running(framesPerSecond: 15, quality: .low)
        }
        if batterySaver && onBattery {
            return .running(framesPerSecond: 20, quality: configuredQuality)
        }
        return .running(framesPerSecond: 30, quality: configuredQuality)
    }
}
