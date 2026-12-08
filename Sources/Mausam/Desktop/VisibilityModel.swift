/// Pure combination of all the reasons rendering may have to stop (docs/desktop-integration.md, Visibility).
struct VisibilityModel: Equatable {
    var userPaused = false
    var allWindowsOccluded = false
    var displayAsleep = false
    var screenLocked = false
    var systemSleep = false
    var thermalCritical = false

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

    /// Frame rate and quality are fixed until task 6.1 (power adaptation).
    func renderState(framesPerSecond: Int = 30, quality: QualityLevel = .balanced) -> RenderState {
        if let reason = activeReasons.first { return .paused(reason) }
        return .running(framesPerSecond: framesPerSecond, quality: quality)
    }
}
