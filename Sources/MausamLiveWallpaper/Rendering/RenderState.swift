/// Types from docs/data-model.md.
enum QualityLevel: String, Codable, Sendable { case low, balanced, high }

enum PauseReason: Sendable, Equatable {
    case userPaused, occluded, displayAsleep, screenLocked, systemSleep, thermalCritical
}

enum RenderState: Sendable, Equatable {
    case running(framesPerSecond: Int, quality: QualityLevel)
    case paused(PauseReason)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}
